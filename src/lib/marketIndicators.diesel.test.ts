import { describe, expect, it } from 'vitest';
import { agioBezerro, precoMedioDiesel } from './marketIndicators';

describe('preço médio do diesel do cliente', () => {
  it('média ponderada por litros, só diesel com valor', () => {
    expect(
      precoMedioDiesel([
        { litros: 100, valor_total: 600, tipo_combustivel: 'Diesel S10' },
        { litros: 300, valor_total: 1800, tipo_combustivel: 'Diesel' },
        { litros: 50, valor_total: 400, tipo_combustivel: 'Gasolina' },
        { litros: 80, valor_total: null, tipo_combustivel: 'Diesel' },
      ])
    ).toBeCloseTo(6, 5);
  });
  it('Arla e lubrificante no mesmo lançamento não inflam o litro (FRO-10)', () => {
    expect(
      precoMedioDiesel([
        {
          litros: 100,
          valor_total: 650,
          tipo_combustivel: 'Diesel',
          valor_combustivel: 600,
          litros_combustivel: 100,
        },
      ])
    ).toBeCloseTo(6, 5);
  });
  it('sem abastecimento com valor não há preço', () => {
    expect(precoMedioDiesel([])).toBeNull();
    expect(precoMedioDiesel([{ litros: 10, valor_total: 0 }])).toBeNull();
  });
  it('arroba a R$ 300 e diesel a R$ 6,00 compra 50 L', () => {
    expect(300 / (precoMedioDiesel([{ litros: 10, valor_total: 60 }]) as number)).toBe(50);
  });
});

describe('ágio do bezerro', () => {
  it('bezerro de 200 kg a R$ 3.600 contra boi a R$ 300/@ (52%)', () => {
    const r = agioBezerro(3600, 200, 300)!;
    expect(r.precoKg).toBe(18);
    // boi vivo: 300 / (15 / 0,52) = R$ 10,40/kg → ágio de 73,1%
    expect(r.agioPct).toBeCloseTo(73.08, 1);
  });
  it('sem preço ou peso não há ágio', () => {
    expect(agioBezerro(null, 200, 300)).toBeNull();
    expect(agioBezerro(3600, 0, 300)).toBeNull();
  });
});

describe('margem do lote (alerta)', () => {
  it('praça líquida da despesa menos o custo da @, como no painel', async () => {
    const { margemDeEquilibrio } = await import('./marketIndicators');
    // 1 animal de 450 kg: 15,6 @; custo R$ 3.600 → R$ 230,77/@; praça R$ 394,50 × 0,985 = 388,58
    expect(
      margemDeEquilibrio({
        arrobas_carcaca: 15.6,
        custo_total: 3600,
        preco: { valor: 394.5 },
        despesa_venda_pct: 1.5,
      })
    ).toBe(157.81);
  });
  it('sem permissão, sem custo ou sem preço não há margem', async () => {
    const { margemDeEquilibrio } = await import('./marketIndicators');
    expect(margemDeEquilibrio({ sem_permissao: true })).toBeNull();
    expect(
      margemDeEquilibrio({ arrobas_carcaca: 10, custo_total: 0, preco: { valor: 300 } })
    ).toBeNull();
    expect(margemDeEquilibrio(null)).toBeNull();
  });
});

describe('catálogo de indicadores (MER-08)', () => {
  it('sem o banco, o catálogo inicial tem os quatro de coleta', async () => {
    const m = await import('./marketIndicators');
    expect(m.catalogoIndicadores().map((i) => i.id)).toEqual([
      'boi_gordo_cepea',
      'bezerro_ms_cepea',
      'bezerro_sp_cepea',
      'milho_cepea',
    ]);
  });
  it('com o catálogo do banco: série só para coleta/manual ativos; alerta só para coleta', async () => {
    const m = await import('./marketIndicators');
    const base = { rotulo: '', unidade: '', fonte: '', ordem: 1 };
    const lista = [
      { ...base, id: 'boi', nome: 'Boi', ativo: true, origem: 'COLETA' as const },
      { ...base, id: 'velho', nome: 'Velho', ativo: false, origem: 'COLETA' as const },
      { ...base, id: 'dolar', nome: 'Dólar', ativo: true, origem: 'MANUAL' as const },
      { ...base, id: 'diesel', nome: 'Diesel', ativo: true, origem: 'INTERNO' as const },
    ];
    expect(m.comSerie(lista).map((i) => i.id)).toEqual(['boi', 'dolar']);
    expect(m.deColeta(lista).map((i) => i.id)).toEqual(['boi']);
    m.definirCatalogoIndicadores(lista);
    expect(m.indicadorPorId('dolar')?.origem).toBe('MANUAL');
    m.definirCatalogoIndicadores([]);
  });
});
