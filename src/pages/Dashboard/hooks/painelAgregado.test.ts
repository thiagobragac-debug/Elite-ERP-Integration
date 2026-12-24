import { beforeEach, describe, expect, it, vi } from 'vitest';
import { lerPainelAgregado, traduzirPainel } from './painelAgregado';

const rpc = vi.fn();
vi.mock('../../../lib/supabase', () => ({
  supabase: { rpc: (...a: unknown[]) => rpc(...a) },
}));

describe('lerPainelAgregado (PNL-05)', () => {
  beforeEach(() => rpc.mockReset());

  it('função que ainda não existe no banco = null (a tela soma por conta própria)', async () => {
    rpc.mockResolvedValue({ data: null, error: { code: 'PGRST202', message: 'x' } });
    expect(await lerPainelAgregado('t', null)).toBeNull();
  });
  it('qualquer outra falha é erro, nunca painel vazio', async () => {
    rpc.mockResolvedValue({ data: null, error: { code: '57014', message: 'demorou' } });
    await expect(lerPainelAgregado('t', ['f'])).rejects.toThrow('demorou');
  });
  it('traduz números e mantém semana sem pesagem como nula', () => {
    const r = traduzirPainel({
      rebanho: [{ categoria: 'Vaca', corte: true, cabecas: 2, com_peso: 1, peso_total: '450.5' }],
      serie: [{ fim: '2026-12-24', gmd: null, peso: '335.65', animais: 0 }],
      lotes: [],
      ecc: null,
    });
    expect(r.rebanho[0]).toMatchObject({ comPeso: 1, pesoTotal: 450.5 });
    expect(r.serie[0]).toMatchObject({ label: '24/12', gmd: null, peso: 335.7 });
    expect(r.ecc).toEqual({ avaliados: 0, baixo: 0 });
  });
});
