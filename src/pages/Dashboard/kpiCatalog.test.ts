import { describe, expect, it } from 'vitest';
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
    expect(v?.change).toContain('110');
  });
  it('sem @ produzida não mostra o custo em estoque no lugar', () => {
    const v = custo({ custo_arroba: 280, custo_arroba_produzida: null });
    expect(v?.value).toBe('---');
    expect(v?.vazio).toBe(true);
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
