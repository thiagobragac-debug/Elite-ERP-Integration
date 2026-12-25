import { beforeEach, describe, expect, it, vi } from 'vitest';

const rpc = vi.fn();
const perguntar = vi.fn();
vi.mock('../../../lib/supabase', () => ({ supabase: { rpc: (...a: unknown[]) => rpc(...a) } }));
vi.mock('../../../lib/dialogos', () => ({ perguntar: (...a: unknown[]) => perguntar(...a) }));

import { getTodayStr } from '../../../utils/date';
import { avisoLeituraSemSinal, conferirLeitura, motivoDaLeitura } from './leituraMedidor';

const trator = { tipo_medidor: 'Horímetro', horimetro_atual: 4650 };
const caminhao = { tipo_medidor: 'Odômetro', quilometragem_atual: 185_000 };
const base = { maquinaId: 'm1', data: '2026-12-24' };

describe('leitura do medidor (FRO-02)', () => {
  beforeEach(() => {
    rpc.mockReset().mockResolvedValue({ data: null, error: null });
    perguntar.mockReset();
  });

  it.each([
    ['dígito a mais no horímetro', { leitura: 46_580, maquina: trator }, true],
    ['um dia de trabalho', { leitura: 4_662, maquina: trator }, false],
    ['dígito a mais no hodômetro', { leitura: 1_850_400, maquina: caminhao }, true],
    ['viagem comum', { leitura: 185_900, maquina: caminhao }, false],
    ['máquina que nunca teve leitura', { leitura: 9_000, maquina: { horimetro_atual: 0 } }, false],
    ['4.500 km num dia, sem hodômetro', { uso: 4_500, maquina: caminhao }, true],
    ['450 km num dia, sem hodômetro', { uso: 450, maquina: caminhao }, false],
  ])('sem sinal, %s: avisa? %o', (_n, l, avisa) => {
    expect(!!avisoLeituraSemSinal({ ...base, ...l })).toBe(avisa);
  });

  it('sem sinal, leitura menor que a última é estranha hoje, mas não em dia passado', () => {
    const l = { ...base, maquina: trator, leitura: 465 };
    expect(avisoLeituraSemSinal({ ...l, data: getTodayStr() })).toMatch(/menor que a última/);
    expect(avisoLeituraSemSinal({ ...l, data: '2026-01-10' })).toBeNull();
  });

  it('com sinal vale a resposta do servidor', async () => {
    rpc.mockResolvedValue({ data: 'a leitura 46.580 h está acima', error: null });
    expect(await conferirLeitura({ ...base, leitura: 46_580 })).toContain('46.580');
    rpc.mockResolvedValue({ data: null, error: null });
    expect(await conferirLeitura({ ...base, leitura: 46_580, maquina: trator })).toBeNull();
  });

  it('servidor sem a conferência ou fora do ar: confere no aparelho', async () => {
    rpc.mockResolvedValue({ data: null, error: { code: 'PGRST202' } });
    expect(await conferirLeitura({ ...base, leitura: 46_580, maquina: trator })).toContain(
      'dígito'
    );
    rpc.mockRejectedValue(new TypeError('Failed to fetch'));
    expect(await conferirLeitura({ ...base, leitura: 46_580, maquina: trator })).toContain(
      'dígito'
    );
  });

  it('leitura normal não pergunta nada', async () => {
    expect(await motivoDaLeitura({ ...base, leitura: 4_660 })).toBeUndefined();
    expect(perguntar).not.toHaveBeenCalled();
  });

  it('leitura estranha só segue com o motivo; quem prefere corrigir não grava', async () => {
    rpc.mockResolvedValue({ data: 'a leitura está acima', error: null });
    perguntar.mockResolvedValueOnce('  ficou 3 meses na oficina ');
    expect(await motivoDaLeitura({ ...base, leitura: 46_580 })).toBe('ficou 3 meses na oficina');
    perguntar.mockResolvedValueOnce(null);
    await expect(motivoDaLeitura({ ...base, leitura: 46_580 })).rejects.toThrow(
      /confira a leitura/
    );
  });
});
