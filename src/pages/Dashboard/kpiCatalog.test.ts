import { describe, expect, it } from 'vitest';
import { metaGmdDosLotes } from './homeCalc';
import { KPI_CATALOGO } from './kpiCatalog';
import type { HomeData } from './hooks/useExecutiveData';

const kpi = (id: string) => KPI_CATALOGO.find((k) => k.id === id);
const custo = (custeio: Partial<HomeData['custeio']> | null) =>
  kpi('arroba_custo')?.build({
    d: { custeio, cotacao: { value: 300 } } as unknown as HomeData,
    gmdMeta: 0.8,
  });

describe('indicadores do painel', () => {
  it('"Custo por @ Produzida" usa a @ produzida, não o custo da @ em estoque', () => {
    const v = custo({ custo_arroba: 280, custo_arroba_produzida: 190 });
    expect(v?.value).toContain('190');
    expect(v?.subtitle).toContain('280');
    // FRO-09: não apresenta "margem" (cotação − custo operacional) como se fosse lucro
    expect(v?.change).not.toContain('110');
    expect(v?.change).toContain('não é lucro');
  });
  it('sem @ produzida não mostra o custo em estoque no lugar', () => {
    const v = custo({ custo_arroba: 280, custo_arroba_produzida: null });
    expect(v?.value).toBe('---');
    expect(v?.vazio).toBe(true);
  });
  it('GMD sem meta definida pede a meta, não supõe 0,80', () => {
    const gmd = (gmdMeta: number | null) =>
      kpi('gmd')?.build({
        d: { serie: [], gmd: { gmd: 0.7, animais: 4 } } as unknown as HomeData,
        gmdMeta,
      });
    expect(gmd(null)?.change).toContain('Defina a meta');
    expect(gmd(null)?.subtitle).not.toContain('Meta');
    expect(gmd(0.9)?.change).toBe('Abaixo da meta');
    expect(gmd(0.6)?.change).toBe('Dentro da meta');
  });
  it('meta do rebanho é a dos lotes, pesada pelas cabeças', () => {
    expect(
      metaGmdDosLotes([
        { gmd_alvo: 1.2, cabecas: 30 },
        { gmd_alvo: 0.6, cabecas: 10 },
        { gmd_alvo: 5, cabecas: 0 },
        { gmd_alvo: null, cabecas: 100 },
      ])
    ).toBeCloseTo(1.05);
    expect(metaGmdDosLotes([{ gmd_alvo: 0, cabecas: 9 }])).toBeNull();
  });
  it('cartões do rebanho exigem leitura de Pecuária e o de diesel, de Frota', () => {
    expect(KPI_CATALOGO.filter((k) => k.permissao === 'bovinocultura').map((k) => k.id)).toEqual([
      'rebanho',
      'gmd',
      'lotacao',
      'prenhez',
      'ecc',
      'mortalidade',
    ]);
    expect(kpi('diesel')?.permissao).toBe('frota');
  });
});
