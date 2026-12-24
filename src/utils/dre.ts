/**
 * DRE gerencial (PCT-16). As somas vêm do servidor (`financeiro_dre`), uma linha por grupo, categoria e mês;
 * aqui só se monta o demonstrativo: subtotais, percentual da receita e colunas por mês.
 *
 * Competência: gado e insumo comprados são estoque/ativo e só viram custo na venda (ou morte) e no consumo.
 * Caixa: tudo que passou no extrato; o total é entradas menos saídas, igual ao Livro caixa.
 */

export type RegimeDre = 'COMPETENCIA' | 'CAIXA';

export interface LinhaServidorDre {
  grupo: string;
  linha: string;
  /** primeiro dia do mês, yyyy-mm-dd */
  mes: string;
  valor: number | string | null;
  qtd?: number | string | null;
  sem_categoria?: boolean | null;
}

export interface LinhaDre {
  id: string;
  linha: string;
  nivel: 'secao' | 'item' | 'total' | 'info';
  /** valor do período inteiro */
  valor: number;
  /** valor por mês, na ordem de `meses` */
  porMes: number[];
  /** % da receita líquida (competência) ou das entradas (caixa) */
  pct: number | null;
  semCategoria?: boolean;
}

interface Dre {
  meses: string[];
  linhas: LinhaDre[];
  receitaBruta: number;
  receitaLiquida: number;
  custos: number;
  despesas: number;
  resultado: number;
  /** resultado menos as compras de animais do período (INT-09: "resultado após reposição"); só competência, quando há compra */
  resultadoAposReposicao: number | null;
  /** resultado da primeira fase menos a depreciação e mais a variação do rebanho (só competência, quando há dados) */
  resultadoEconomico: number | null;
  margemPct: number | null;
  /** lançamentos sem categoria no período (para o aviso) */
  qtdSemCategoria: number;
}

const r2 = (n: number) => Math.round((n + Number.EPSILON) * 100) / 100;

/** Meses (yyyy-mm-01) entre duas datas, inclusive. */
export function mesesDoPeriodo(inicio: string, fim: string): string[] {
  const [ai, mi] = inicio.split('-').map(Number);
  const [af, mf] = fim.split('-').map(Number);
  const lista: string[] = [];
  for (let k = ai * 12 + mi - 1; k <= af * 12 + mf - 1; k++) {
    lista.push(`${Math.floor(k / 12)}-${String((k % 12) + 1).padStart(2, '0')}-01`);
  }
  return lista;
}

interface Secao {
  titulo: string;
  grupos: string[];
  /** +1 soma no resultado, −1 subtrai */
  sinal: 1 | -1;
}

const SECOES_COMPETENCIA: (Secao | { total: string; chave: 'liquida' | 'bruto' | 'final' })[] = [
  { titulo: 'Receita bruta', grupos: ['RECEITA'], sinal: 1 },
  { titulo: '(−) Deduções da receita', grupos: ['DEDUCAO'], sinal: -1 },
  { total: '(=) Receita líquida', chave: 'liquida' },
  {
    titulo: '(−) Custo do que foi vendido',
    grupos: ['CUSTO_ANIMAIS', 'CUSTO_PRODUTOS'],
    sinal: -1,
  },
  { total: '(=) Margem das vendas', chave: 'bruto' },
  { titulo: '(−) Insumos consumidos', grupos: ['INSUMO'], sinal: -1 },
  { titulo: '(−) Despesas', grupos: ['DESPESA'], sinal: -1 },
  { titulo: '(−) Perdas', grupos: ['PERDA'], sinal: -1 },
  { titulo: '(−) Despesas financeiras', grupos: ['FIN_DESPESA'], sinal: -1 },
  { titulo: '(+) Receitas financeiras', grupos: ['FIN_RECEITA'], sinal: 1 },
  { total: '(=) Resultado do período', chave: 'final' },
];

const SECOES_CAIXA: typeof SECOES_COMPETENCIA = [
  { titulo: 'Entradas', grupos: ['RECEITA'], sinal: 1 },
  { titulo: '(−) Saídas', grupos: ['DESPESA'], sinal: -1 },
  { titulo: '(−) Parcelas de financiamento', grupos: ['FINANCIAMENTO'], sinal: -1 },
  { titulo: '(+/−) Outros movimentos das contas', grupos: ['OUTROS'], sinal: 1 },
  { total: '(=) Variação do caixa', chave: 'final' },
];

export function montarDre(
  linhasServidor: LinhaServidorDre[],
  inicio: string,
  fim: string,
  regime: RegimeDre = 'COMPETENCIA',
  /** linhas de `financeiro_dre_economico` (depreciação de máquinas e variação do valor do rebanho) */
  extras: LinhaServidorDre[] = []
): Dre {
  const meses = mesesDoPeriodo(inicio, fim);
  const idx = new Map(meses.map((m, i) => [m, i]));
  const zeros = () => meses.map(() => 0);
  const dados = linhasServidor
    .map((l) => ({ ...l, v: Number(l.valor) || 0, i: idx.get(String(l.mes).slice(0, 10)) }))
    .filter((l): l is typeof l & { i: number } => l.i !== undefined);
  const somaGrupos = (grupos: string[]) =>
    dados.filter((l) => grupos.includes(l.grupo)).reduce((a, l) => a + l.v, 0);

  const receitaBruta = r2(somaGrupos(['RECEITA']));
  const receitaLiquida = r2(receitaBruta - somaGrupos(['DEDUCAO']));
  const base = regime === 'COMPETENCIA' ? receitaLiquida : receitaBruta;
  const pct = (v: number) => (base > 0 ? Math.round((v / base) * 1000) / 10 : null);

  const linhas: LinhaDre[] = [];
  const acumulado = zeros();
  const add = (l: Omit<LinhaDre, 'id' | 'pct'>) =>
    linhas.push({
      ...l,
      id: `dre-${linhas.length}`,
      pct: l.nivel === 'info' ? null : pct(l.valor),
    });

  const itens = (grupos: string[]) => {
    const mapa = new Map<string, { porMes: number[]; sem: boolean }>();
    dados
      .filter((l) => grupos.includes(l.grupo))
      .forEach((l) => {
        const it = mapa.get(l.linha) || { porMes: zeros(), sem: false };
        it.porMes[l.i] += l.v;
        it.sem = it.sem || !!l.sem_categoria;
        mapa.set(l.linha, it);
      });
    return [...mapa.entries()]
      .map(([linha, it]) => ({
        linha,
        porMes: it.porMes.map(r2),
        valor: r2(it.porMes.reduce((a, b) => a + b, 0)),
        semCategoria: it.sem,
      }))
      .sort((a, b) => b.valor - a.valor);
  };

  for (const s of regime === 'CAIXA' ? SECOES_CAIXA : SECOES_COMPETENCIA) {
    if ('total' in s) {
      add({
        linha: s.total,
        nivel: 'total',
        porMes: acumulado.map(r2),
        valor: r2(acumulado.reduce((a, b) => a + b, 0)),
      });
      continue;
    }
    const lista = itens(s.grupos);
    // seção vazia só aparece se for a da receita (o demonstrativo precisa de um começo)
    if (lista.length === 0 && s.grupos[0] !== 'RECEITA') {
      continue;
    }
    const porMes = zeros();
    lista.forEach((l) => l.porMes.forEach((v, i) => (porMes[i] += v)));
    porMes.forEach((v, i) => (acumulado[i] += s.sinal * v));
    add({
      linha: s.titulo,
      nivel: 'secao',
      porMes: porMes.map(r2),
      valor: r2(porMes.reduce((a, b) => a + b, 0)),
    });
    lista.forEach((l) => add({ ...l, nivel: 'item' }));
  }

  const resultado = r2(acumulado.reduce((a, b) => a + b, 0));
  const mesesComDado = dados.map((l) => l.i).filter((i) => typeof i === 'number');
  const primeiroMesComDado = mesesComDado.length > 0 ? Math.min(...mesesComDado) : null;

  // Segunda fase: linhas próprias abaixo do resultado, sem mexer nele.
  let resultadoEconomico: number | null = null;
  if (regime === 'COMPETENCIA') {
    const ext = extras
      .map((l) => ({ ...l, v: Number(l.valor) || 0, i: idx.get(String(l.mes).slice(0, 10)) }))
      .filter((l): l is typeof l & { i: number } => l.i !== undefined)
      // LIVE-32: a variação do rebanho não vale em meses anteriores ao primeiro lançamento real do tenant
      // (tenant criado hoje não pode mostrar variação de jan–set).
      .filter(
        (l) => l.grupo !== 'VAR_REBANHO' || primeiroMesComDado === null || l.i >= primeiroMesComDado
      );
    const secoes = [
      {
        grupo: 'DEPRECIACAO',
        titulo: '(−) Depreciação de máquinas (estimada pelo uso ou pelo tempo)',
        sinal: -1,
      },
      {
        grupo: 'VAR_REBANHO',
        titulo: '(+/−) Variação do valor do rebanho (a mercado, não realizada)',
        sinal: 1,
      },
    ];
    const acumuladoEco = acumulado.map((v) => v);
    let algum = false;
    for (const sec of secoes) {
      const doGrupo = ext.filter((l) => l.grupo === sec.grupo);
      if (doGrupo.length === 0) {
        continue;
      }
      algum = true;
      const porMes = zeros();
      doGrupo.forEach((l) => (porMes[l.i] += l.v));
      porMes.forEach((v, i) => (acumuladoEco[i] += sec.sinal * v));
      add({
        linha: sec.titulo,
        nivel: 'item',
        porMes: porMes.map(r2),
        valor: r2(porMes.reduce((a, b) => a + b, 0)),
      });
    }
    if (algum) {
      resultadoEconomico = r2(acumuladoEco.reduce((a, b) => a + b, 0));
      add({
        linha: '(=) Resultado com depreciação e rebanho',
        nivel: 'total',
        porMes: acumuladoEco.map(r2),
        valor: resultadoEconomico,
      });
    }
  }
  let resultadoAposReposicao: number | null = null;
  if (regime === 'COMPETENCIA') {
    const info = itens(['INFO']);
    info.forEach((l) => add({ ...l, nivel: 'info' }));
    // INT-09: quem repõe o rebanho vê também o resultado depois de pagar a reposição (o operacional segue acima)
    const compra = info.find((l) => /^Compras de animais/i.test(l.linha));
    if (compra && compra.valor !== 0) {
      resultadoAposReposicao = r2(resultado - compra.valor);
      add({
        linha: '(=) Resultado após a reposição de animais',
        nivel: 'total',
        porMes: acumulado.map((v, i) => r2(v - compra.porMes[i])),
        valor: resultadoAposReposicao,
      });
    }
  }

  return {
    meses,
    linhas,
    receitaBruta,
    receitaLiquida,
    custos: r2(somaGrupos(['CUSTO_ANIMAIS', 'CUSTO_PRODUTOS', 'INSUMO', 'PERDA'])),
    despesas: r2(
      somaGrupos(regime === 'CAIXA' ? ['DESPESA', 'FINANCIAMENTO'] : ['DESPESA', 'FIN_DESPESA'])
    ),
    resultado,
    resultadoAposReposicao,
    resultadoEconomico,
    margemPct: pct(resultado),
    qtdSemCategoria: dados
      .filter((l) => l.sem_categoria)
      .reduce((a, l) => a + (Number(l.qtd) || 0), 0),
  };
}

export type PeriodoDre = 'mes' | 'trimestre' | 'ano' | 'safra' | 'personalizado';

const iso = (a: number, m0: number, d: number) => {
  const dt = new Date(a, m0, d);
  return `${dt.getFullYear()}-${String(dt.getMonth() + 1).padStart(2, '0')}-${String(dt.getDate()).padStart(2, '0')}`;
};

/** Início e fim do período que contém a data de hoje (yyyy-mm-dd local). Safra: julho a junho. */
export function intervaloDre(
  periodo: Exclude<PeriodoDre, 'personalizado'>,
  hoje: string
): { inicio: string; fim: string } {
  const [a, m] = hoje.split('-').map(Number);
  const m0 = m - 1;
  switch (periodo) {
    case 'mes':
      return { inicio: iso(a, m0, 1), fim: iso(a, m0 + 1, 0) };
    case 'trimestre': {
      const t = Math.floor(m0 / 3) * 3;
      return { inicio: iso(a, t, 1), fim: iso(a, t + 3, 0) };
    }
    case 'safra': {
      const ini = m0 >= 6 ? a : a - 1;
      return { inicio: iso(ini, 6, 1), fim: iso(ini + 1, 6, 0) };
    }
    default:
      return { inicio: iso(a, 0, 1), fim: iso(a, 12, 0) };
  }
}
