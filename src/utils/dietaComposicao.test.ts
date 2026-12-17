import { describe, expect, it } from 'vitest';
import { composicaoDieta, kgMnDia, unidadeConsumo } from './dietaComposicao';

describe('composicaoDieta (NUT-04)', () => {
  it('70% silagem (32% MS) + 30% milho (88% MS) na MN = 48,8% de MS', () => {
    const c = composicaoDieta([
      { quantidade: 70, ms_pct: 32, pb_pct_ms: 8, ndt_pct_ms: 60 },
      { quantidade: 30, ms_pct: 88, pb_pct_ms: 9, ndt_pct_ms: 85 },
    ]);
    expect(c.msCompleta).toBe(true);
    expect(c.ms).toBeCloseTo(48.8, 6);
    // PB ponderada pela MS: (70·32·8 + 30·88·9) / (70·32 + 30·88)
    expect(c.pb).toBeCloseTo((70 * 32 * 8 + 30 * 88 * 9) / (70 * 32 + 30 * 88), 6);
    expect(c.inclusaoMsPct[0]! + c.inclusaoMsPct[1]!).toBeCloseTo(100, 6);
  });
  it('sem MS em algum ingrediente não calcula nada', () => {
    const c = composicaoDieta([{ quantidade: 50, ms_pct: 30 }, { quantidade: 50 }]);
    expect(c.msCompleta).toBe(false);
    expect(c.ms).toBeNull();
    expect(c.semMs).toBe(1);
  });
  it('PB só sai se todos os ingredientes têm PB', () => {
    const c = composicaoDieta([
      { quantidade: 50, ms_pct: 30, pb_pct_ms: 8 },
      { quantidade: 50, ms_pct: 90 },
    ]);
    expect(c.ms).toBeCloseTo(60, 6);
    expect(c.pb).toBeNull();
  });
});

describe('kgMnDia / unidadeConsumo (NUT-04)', () => {
  it('proteinado a 1 g/kg PV, 100 cab de 300 kg = 30 kg/dia', () => {
    expect(kgMnDia('G_KG_PV', 1, 100, 300, 88)).toBeCloseTo(30, 9);
  });
  it('sal mineral 120 g/cab para 100 cab = 12 kg/dia', () => {
    expect(kgMnDia('G_CAB_DIA', 120, 100, 0, 99)).toBeCloseTo(12, 9);
  });
  it('% PV converte de MS para MN', () => {
    // 2,5% de 400 kg = 10 kg de MS por cab; 50% de MS => 20 kg MN; 10 cab => 200 kg
    expect(kgMnDia('PCT_PV', 2.5, 10, 400, 50)).toBeCloseTo(200, 9);
  });
  it('sem peso não estima (exceto g/cab)', () => {
    expect(kgMnDia('G_KG_PV', 1, 10, 0, 88)).toBeNull();
  });
  it('unidade: coluna nova manda; sal mineral antigo segue em g/cab/dia', () => {
    expect(unidadeConsumo({ tipo: 'Total Mix', consumo_unidade: 'G_KG_PV' })).toBe('G_KG_PV');
    expect(unidadeConsumo({ tipo: 'Sal Mineral' })).toBe('G_CAB_DIA');
    expect(unidadeConsumo({ tipo: 'Sal Mineral', consumo_unidade: 'PCT_PV' })).toBe('G_CAB_DIA');
    expect(unidadeConsumo({ tipo: 'Volumoso' })).toBe('PCT_PV');
  });
});
