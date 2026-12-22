import { describe, it, expect, vi, beforeEach } from 'vitest';
import { analisarCiclo, matrizQueBarrou } from './reproducao';
import { temImplanteNoCorpo } from './implante';
import { desvioDoPrevisto } from './desvioTrato';
import { preverRebanho } from './previsaoRebanho';
import { salvarLoteReprodutivo } from '../lib/reproducaoLote';
import { supabase } from '../lib/supabase';

vi.mock('../lib/supabase', () => ({ supabase: { rpc: vi.fn() } }));
const rpc = supabase.rpc as unknown as ReturnType<typeof vi.fn>;

describe('BOV-B-05 · diagnóstico atrasado não some depois de 120 dias', () => {
  it('matriz com IATF há mais de 120 dias sem toque continua no alerta', () => {
    const { alertas } = analisarCiclo([
      {
        animal_id: 'a1',
        brinco: '10',
        tipo_evento: 'IATF',
        data_evento: '2025-07-01',
        status: 'completed',
      },
    ] as any);
    expect(alertas).toEqual(
      expect.arrayContaining([expect.objectContaining({ tipo: 'DIAGNOSTICO_PENDENTE' })])
    );
  });
});

describe('BOV-B-10 · implante no corpo', () => {
  const d0 = {
    nome_etapa: 'D0 implante P4',
    tipo_acao: 'farmaco',
    status: 'realizada',
    dia_relativo: 0,
  };
  const d8 = { nome_etapa: 'D8 retirada do implante', tipo_acao: 'farmaco', dia_relativo: 8 };
  it('D0 feito e retirada pendente', () => {
    expect(temImplanteNoCorpo([d0, { ...d8, status: 'pendente' }])).toBe(true);
  });
  it('retirada feita ou D0 ainda pendente', () => {
    expect(temImplanteNoCorpo([d0, { ...d8, status: 'realizada' }])).toBe(false);
    expect(temImplanteNoCorpo([{ ...d0, status: 'pendente' }])).toBe(false);
  });
});

describe('BOV-B-16 · desvio do trato', () => {
  it('10x o previsto é desvio; 20% a mais não', () => {
    expect(desvioDoPrevisto({ previsto_kg: 120, insumos: [{ quantidade: 1200 }] })).toBe(9);
    expect(desvioDoPrevisto({ previsto_kg: 100, insumos: [{ quantidade: 120 }] })).toBeNull();
    expect(desvioDoPrevisto({ previsto_kg: null, insumos: [{ quantidade: 5 }] })).toBeNull();
  });
});

describe('BOV-A-17 · previsão de abate e lotes sem pesagem', () => {
  it('conta só engorda que chega à meta no horizonte e aponta o lote parado', () => {
    const r = preverRebanho({
      hoje: '2026-12-01',
      rendimentoPct: 50,
      pesoBoiGordo: 500,
      lotes: [
        { id: 'e', nome: 'Engorda', finalidade: 'Engorda' },
        { id: 'c', nome: 'Cria', finalidade: 'Cria' },
      ],
      lotesConfinados: new Set(),
      gmdPorLote: new Map([
        ['e', 1],
        ['c', 1],
      ]),
      animais: [
        { sexo: 'M', peso_atual: 450, lote_id: 'e', data_ultima_pesagem: '2026-11-20' },
        { sexo: 'F', peso_atual: 480, lote_id: 'c', data_ultima_pesagem: '2026-09-01' },
      ],
    });
    expect(r.faixas.map((f) => f.cabecas)).toEqual([0, 1, 1]);
    expect(r.semPesagem).toEqual([{ loteId: 'c', nome: 'Cria', dias: 91, limite: 60 }]);
  });
});

describe('BOV-B-02 · lote reprodutivo', () => {
  const opcoes = (confirmar: boolean) => ({
    insertPayload: {},
    chaveDaTentativa: () => 'k',
    podeForcar: false,
    confirmar: vi.fn().mockResolvedValue(confirmar),
  });
  const eventos = [
    { animal_id: 'a', brinco: '1' },
    { animal_id: 'b', brinco: '2' },
  ];
  beforeEach(() => rpc.mockReset());

  it('lê o brinco da mensagem', () => {
    expect(matrizQueBarrou('Matriz BZ-01: não é fêmea')).toBe('BZ-01');
    expect(matrizQueBarrou('outro erro')).toBeNull();
  });

  it('retira a matriz que barrou e salva as demais, sem mandar o brinco', async () => {
    rpc
      .mockResolvedValueOnce({ error: { message: 'Matriz 2: está prenha' } })
      .mockResolvedValueOnce({ error: null });
    await expect(salvarLoteReprodutivo(eventos, opcoes(true))).resolves.toBe(1);
    expect(rpc.mock.calls[1][1].p_eventos).toEqual([{ animal_id: 'a' }]);
  });

  it('sem confirmação, nada é gravado e o erro sobe', async () => {
    rpc.mockResolvedValue({ error: { message: 'Matriz 2: está prenha' } });
    await expect(salvarLoteReprodutivo(eventos, opcoes(false))).rejects.toMatchObject({
      message: 'Matriz 2: está prenha',
    });
    expect(rpc).toHaveBeenCalledTimes(1);
  });

  it('banco sem a migration usa o lote simples', async () => {
    rpc
      .mockResolvedValueOnce({ error: { code: 'PGRST202' } })
      .mockResolvedValueOnce({ error: null });
    await expect(salvarLoteReprodutivo(eventos, opcoes(true))).resolves.toBe(2);
    expect(rpc.mock.calls[1][0]).toBe('register_reproduction_events_batch');
  });
});
