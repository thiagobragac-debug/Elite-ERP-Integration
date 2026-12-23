import { beforeEach, describe, expect, it, vi } from 'vitest';

const h = vi.hoisted(() => ({ rpc: vi.fn(), guardar: vi.fn() }));
vi.mock('./supabase', () => ({ supabase: { rpc: h.rpc } }));
vi.mock('./offlineJobHandlers', () => ({ guardarEventoReprodutivo: h.guardar }));

import { montarParto, registrarPartoCampo, type PartoCampo } from './partoCampo';

const parto: PartoCampo = {
  tenantId: 't1',
  fazendaId: 'f1',
  mae: { id: 'm1', brinco: '200' },
  data: '2026-12-23',
  crias: [{ vivo: true, sexo: 'Fêmea', brinco: '', peso: '32,5' }],
  comAjuda: false,
  chave: 'k1',
};

describe('Nasceu no Modo Campo registra o parto (REP-01)', () => {
  beforeEach(() => {
    h.rpc.mockReset().mockResolvedValue({ error: null, status: 200 });
    h.guardar.mockReset().mockResolvedValue(undefined);
    vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(true);
  });

  it('manda evento de parto na matriz, com a cria junto', async () => {
    expect(await registrarPartoCampo(parto)).toBe('sent');
    const [nome, args] = h.rpc.mock.calls[0];
    expect(nome).toBe('register_reproduction_event_idem');
    expect(args).toMatchObject({ p_chave: 'k1', p_animal_id: 'm1', p_resultado: 'Normal' });
    expect(args.p_repro_payload).toMatchObject({
      tipo_evento: 'Parto',
      cadastrar_crias: true,
      crias: [{ vivo: true, sexo: 'Fêmea', brinco: null, peso_nascimento: '32.5' }],
    });
  });

  it('classifica natimorto e parto com ajuda', () => {
    const morta = { ...parto.crias[0], vivo: false };
    expect(montarParto({ ...parto, crias: [morta] }).resultado).toBe('Natimorto');
    expect(montarParto({ ...parto, crias: [parto.crias[0], morta] }).resultado).toBe('Normal');
    expect(montarParto({ ...parto, comAjuda: true }).resultado).toBe('Distocia');
  });

  it('sem sinal guarda no aparelho com a mesma chave', async () => {
    vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false);
    expect(await registrarPartoCampo(parto)).toBe('queued');
    expect(h.rpc).not.toHaveBeenCalled();
    expect(h.guardar.mock.calls[0][0]).toMatchObject({ chave: 'k1', animalId: 'm1' });
    expect(h.guardar.mock.calls[0][1]).toMatchObject({ sentOnce: false });
  });

  it('regra recusada pelo servidor aparece para quem lançou, sem ir para a fila', async () => {
    h.rpc.mockResolvedValue({
      error: { code: 'P0001', message: 'Intervalo de 90 dias desde o último parto' },
      status: 400,
    });
    await expect(registrarPartoCampo(parto)).rejects.toThrow(/Intervalo de 90 dias/);
    expect(h.guardar).not.toHaveBeenCalled();
  });
});
