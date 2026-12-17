import { describe, expect, it } from 'vitest';
import { intervaloDre, mesesDoPeriodo, montarDre, type LinhaServidorDre } from './dre';

const l = (
  grupo: string,
  linha: string,
  mes: string,
  valor: number,
  extra: Partial<LinhaServidorDre> = {}
): LinhaServidorDre => ({ grupo, linha, mes, valor, qtd: 1, sem_categoria: false, ...extra });

// Os mesmos números do cenário SQL (cenario_pct16_competencia.sql): janeiro a abril de 2025.
const SERVIDOR: LinhaServidorDre[] = [
  l('RECEITA', 'Venda de Animais', '2025-02-01', 100000),
  l('RECEITA', 'Receita Operacional', '2025-02-01', 300),
  l('DEDUCAO', 'Funrural sobre a venda de animais', '2025-02-01', 1500),
  l('CUSTO_ANIMAIS', 'Compra dos animais vendidos', '2025-02-01', 60000),
  l('CUSTO_PRODUTOS', 'Produtos vendidos (custo médio)', '2025-02-01', 200),
  l('INSUMO', 'Rações', '2025-03-01', 300),
  l('DESPESA', 'Energia', '2025-02-01', 500),
  l('DESPESA', 'Nutrição Animal', '2025-02-01', 200),
  l('DESPESA', 'Sem categoria', '2025-03-01', 70, { sem_categoria: true, qtd: 2 }),
  l('PERDA', 'Animais mortos', '2025-03-01', 2000),
  l('FIN_DESPESA', 'Juros de financiamentos', '2025-03-01', 2000),
  l('INFO', 'Compras de animais no período', '2025-02-01', 50000),
];

describe('montarDre — competência', () => {
  const dre = montarDre(SERVIDOR, '2025-01-01', '2025-04-30');
  const linha = (nome: string) => dre.linhas.find((x) => x.linha === nome);

  it('acerto de R$ 100.000 com Funrural de R$ 1.500: receita líquida sem a dedução', () => {
    expect(dre.receitaBruta).toBe(100300);
    expect(dre.receitaLiquida).toBe(98800);
    expect(linha('(=) Receita líquida')?.valor).toBe(98800);
  });

  it('margem das vendas desconta o custo do gado vendido, e o resultado desconta o resto', () => {
    expect(linha('(=) Margem das vendas')?.valor).toBe(38600);
    expect(dre.resultado).toBe(38600 - 300 - 770 - 2000 - 2000);
    expect(dre.margemPct).toBeCloseTo(34, 0);
  });

  it('compra de gado é só informativa: não entra no resultado nem tem percentual', () => {
    const info = linha('Compras de animais no período');
    expect(info?.nivel).toBe('info');
    expect(info?.pct).toBeNull();
    const semCompra = montarDre(
      SERVIDOR.filter((x) => x.grupo !== 'INFO'),
      '2025-01-01',
      '2025-04-30'
    );
    expect(semCompra.resultado).toBe(dre.resultado);
  });

  it('mostra o resultado após a reposição de animais (INT-09), sem mudar o operacional', () => {
    // resultado operacional 28.560; compra de gado de 50.000 em fevereiro → após reposição −21.440
    expect(dre.resultadoAposReposicao).toBe(dre.resultado - 50000);
    const apos = linha('(=) Resultado após a reposição de animais');
    expect(apos?.nivel).toBe('total');
    expect(apos?.porMes[1]).toBe((linha('(=) Resultado do período')?.porMes[1] ?? 0) - 50000);
    const semCompra = montarDre(
      SERVIDOR.filter((x) => x.grupo !== 'INFO'),
      '2025-01-01',
      '2025-04-30'
    );
    expect(semCompra.resultadoAposReposicao).toBeNull();
    expect(
      montarDre(SERVIDOR, '2025-01-01', '2025-04-30', 'CAIXA').resultadoAposReposicao
    ).toBeNull();
  });

  it('separa por mês e a soma dos meses fecha com o total', () => {
    expect(dre.meses).toEqual(['2025-01-01', '2025-02-01', '2025-03-01', '2025-04-01']);
    const total = linha('(=) Resultado do período');
    expect(total?.porMes).toEqual([0, 37900, -4370, 0]);
    expect(total?.porMes.reduce((a, b) => a + b, 0)).toBe(total?.valor);
  });

  it('conta os lançamentos sem categoria para o aviso', () => {
    expect(dre.qtdSemCategoria).toBe(2);
    expect(linha('Sem categoria')?.semCategoria).toBe(true);
  });

  it('sem receita não inventa percentual', () => {
    const d = montarDre([l('DESPESA', 'Energia', '2025-01-01', 10)], '2025-01-01', '2025-01-31');
    expect(d.resultado).toBe(-10);
    expect(d.margemPct).toBeNull();
    expect(d.linhas[0].linha).toBe('Receita bruta');
  });
});

describe('montarDre — caixa', () => {
  it('entradas menos saídas, com transferência e saldo inicial fora das categorias', () => {
    const d = montarDre(
      [
        l('RECEITA', 'Venda de Animais', '2026-12-01', 5000),
        l('DESPESA', 'Combustível', '2026-12-01', 600),
        l('FINANCIAMENTO', 'Parcelas de financiamento', '2026-12-01', 1000),
        l('OUTROS', 'Saldo inicial das contas', '2026-12-01', 10000),
        l('OUTROS', 'Adiantamentos', '2026-12-01', -200),
      ],
      '2026-12-01',
      '2026-12-31',
      'CAIXA'
    );
    expect(d.resultado).toBe(5000 - 600 - 1000 + 9800);
    expect(d.linhas[d.linhas.length - 1].linha).toBe('(=) Variação do caixa');
    expect(d.despesas).toBe(1600);
  });
});

describe('período do DRE', () => {
  it('mês, trimestre e ano', () => {
    expect(intervaloDre('mes', '2026-02-10')).toEqual({ inicio: '2026-02-01', fim: '2026-02-28' });
    expect(intervaloDre('trimestre', '2026-12-15')).toEqual({
      inicio: '2026-10-01',
      fim: '2026-12-31',
    });
    expect(intervaloDre('ano', '2026-12-15')).toEqual({ inicio: '2026-01-01', fim: '2026-12-31' });
  });

  it('safra vai de julho a junho', () => {
    expect(intervaloDre('safra', '2026-12-15')).toEqual({
      inicio: '2026-07-01',
      fim: '2027-06-30',
    });
    expect(intervaloDre('safra', '2026-06-30')).toEqual({
      inicio: '2025-07-01',
      fim: '2026-06-30',
    });
  });

  it('lista os meses atravessando o ano', () => {
    expect(mesesDoPeriodo('2025-11-20', '2026-02-01')).toEqual([
      '2025-11-01',
      '2025-12-01',
      '2026-01-01',
      '2026-02-01',
    ]);
  });
});

describe('montarDre — segunda fase (depreciação e rebanho)', () => {
  const EXTRAS: LinhaServidorDre[] = [
    l('DEPRECIACAO', 'Depreciação de máquinas (pelo uso)', '2025-02-01', 900),
    l('VAR_REBANHO', 'Variação do valor do rebanho', '2025-02-01', 616),
    l('VAR_REBANHO', 'Variação do valor do rebanho', '2025-03-01', -100),
  ];
  const base = montarDre(SERVIDOR, '2025-01-01', '2025-04-30');
  const dre = montarDre(SERVIDOR, '2025-01-01', '2025-04-30', 'COMPETENCIA', EXTRAS);

  it('não muda o resultado da primeira fase', () => {
    expect(dre.resultado).toBe(base.resultado);
    expect(base.resultadoEconomico).toBeNull();
  });

  it('desconta a depreciação e soma a variação do rebanho num total próprio', () => {
    expect(dre.resultadoEconomico).toBe(base.resultado - 900 + 616 - 100);
    const total = dre.linhas.find((x) => x.linha.startsWith('(=) Resultado com depreciação'));
    const fase1 = base.linhas.find((x) => x.linha === '(=) Resultado do período');
    expect(total?.valor).toBe(dre.resultadoEconomico);
    expect(total?.porMes[1]).toBeCloseTo(fase1!.porMes[1] - 900 + 616, 2);
    expect(total?.porMes[2]).toBeCloseTo(fase1!.porMes[2] - 100, 2);
  });

  it('mostra as duas linhas, e só as que têm dado', () => {
    const so = montarDre(SERVIDOR, '2025-01-01', '2025-04-30', 'COMPETENCIA', [EXTRAS[0]]);
    expect(so.linhas.some((x) => x.linha.includes('Depreciação de máquinas'))).toBe(true);
    expect(so.linhas.some((x) => x.linha.includes('Variação do valor do rebanho'))).toBe(false);
    expect(so.resultadoEconomico).toBe(base.resultado - 900);
  });

  it('no caixa as linhas não aparecem', () => {
    const cx = montarDre(SERVIDOR, '2025-01-01', '2025-04-30', 'CAIXA', EXTRAS);
    expect(cx.resultadoEconomico).toBeNull();
  });
});
