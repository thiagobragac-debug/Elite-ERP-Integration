/**
 * Catálogo de indicadores de mercado (tabela `market_indicadores`, MER-08). A tela lê do banco pelo hook
 * `useMarketIndicadores`, que alimenta este registro para as buscas síncronas (`indicadorPorId`).
 */
export type OrigemIndicador = 'COLETA' | 'MANUAL' | 'INTERNO';

export interface MarketIndicator {
  id: string;
  /** Nome curto, para listas e notificações. */
  nome: string;
  /** Nome com a unidade, para seletores. */
  rotulo: string;
  /** Unidade de cotação (R$/@, R$/cabeça, R$/saca). */
  unidade: string;
  /** De onde vem o número (texto para mostrar ao usuário). */
  fonte: string;
  ativo: boolean;
  /** COLETA = série coletada/importada; MANUAL = o cliente digita; INTERNO = calculado dos dados do cliente. */
  origem: OrigemIndicador;
  ordem: number;
}

/** Só até o catálogo do banco chegar (ou se a leitura falhar): os quatro de coleta que existem desde a origem. */
const CATALOGO_INICIAL: MarketIndicator[] = [
  ['boi_gordo_cepea', 'Boi gordo', 'Boi Gordo (CEPEA) - R$/@', 'R$/@'],
  ['bezerro_ms_cepea', 'Bezerro MS', 'Bezerro MS (CEPEA) - R$/cabeça', 'R$/cab.'],
  ['bezerro_sp_cepea', 'Bezerro SP', 'Bezerro SP (CEPEA) - R$/cabeça', 'R$/cab.'],
  ['milho_cepea', 'Milho', 'Milho (CEPEA) - R$/saca 60kg', 'R$/saca'],
].map(([id, nome, rotulo, unidade], i) => ({
  id,
  nome,
  rotulo,
  unidade,
  fonte: 'CEPEA/ESALQ',
  ativo: true,
  origem: 'COLETA' as const,
  ordem: (i + 1) * 10,
}));

let catalogo: MarketIndicator[] = CATALOGO_INICIAL;

export const definirCatalogoIndicadores = (lista: MarketIndicator[]): void => {
  catalogo = lista.length ? [...lista].sort((a, b) => a.ordem - b.ordem) : CATALOGO_INICIAL;
};

export const catalogoIndicadores = (): MarketIndicator[] => catalogo;

export const indicadorPorId = (id: string): MarketIndicator | undefined =>
  catalogo.find((i) => i.id === id);

/** Indicadores com série de preços ao longo do tempo (coletada, importada ou digitada) e em uso. */
export const comSerie = (lista: MarketIndicator[]): MarketIndicator[] =>
  lista.filter((i) => i.ativo && (i.origem === 'COLETA' || i.origem === 'MANUAL'));

/** Os que aceitam alerta de preço e cotação do cliente. */
export const deColeta = (lista: MarketIndicator[]): MarketIndicator[] =>
  lista.filter((i) => i.ativo && i.origem === 'COLETA');

/** Rótulo dos seletores; com a coleta desligada a série é do cliente e não leva o nome do CEPEA. */
export const rotuloIndicador = (i: MarketIndicator, coletaAtiva: boolean): string =>
  coletaAtiva ? i.rotulo : i.rotulo.replace(' (CEPEA)', '');

/** "R$ 1.234,50" — padrão brasileiro, sempre com duas casas. */
export const formatarCotacao = (valor: number | null | undefined): string =>
  valor === null || valor === undefined || Number.isNaN(Number(valor))
    ? '---'
    : Number(valor).toLocaleString('pt-BR', {
        style: 'currency',
        currency: 'BRL',
        minimumFractionDigits: 2,
        maximumFractionDigits: 2,
      });

/** "2026-12-04" -> "04/12/2026" (sem passar por Date, para não deslocar por fuso). */
export const dataBR = (iso: string | null | undefined): string => {
  if (!iso) {
    return '';
  }
  const [a, m, d] = iso.split('T')[0].split('-');
  return `${d}/${m}/${a}`;
};

const MS_DIA = 86_400_000;
const diaUTC = (iso: string) => Date.parse(`${iso.split('T')[0]}T00:00:00Z`);

export const dataLocalISO = (d: Date): string => {
  const mm = String(d.getMonth() + 1).padStart(2, '0');
  const dd = String(d.getDate()).padStart(2, '0');
  return `${d.getFullYear()}-${mm}-${dd}`;
};

export const hojeISO = (): string => dataLocalISO(new Date());

export interface LacunaCotacao {
  de: string; // primeiro dia SEM cotação
  ate: string; // último dia sem cotação
  dias: number;
}

/**
 * Procura buracos na série de cotações. Fim de semana e feriado prolongado cabem em até
 * 6 dias; acima disso é falha de coleta. Também considera o começo do período pedido
 * (`inicio`) e o dia de hoje (`fim`), para avisar quando a série está desatualizada.
 */
export function acharLacunas(
  datas: string[],
  opts: { inicio?: string; fim?: string; toleranciaDias?: number } = {}
): LacunaCotacao[] {
  const tol = opts.toleranciaDias ?? 6;
  if (datas.length === 0) {
    return [];
  }
  const ordenadas = [...datas].map((d) => d.split('T')[0]).sort();
  const pontos: string[] = [...ordenadas];
  if (opts.inicio && opts.inicio < ordenadas[0]) {
    pontos.unshift(opts.inicio);
  }
  const fim = opts.fim ?? hojeISO();
  if (fim > ordenadas[ordenadas.length - 1]) {
    pontos.push(fim);
  }

  const out: LacunaCotacao[] = [];
  for (let i = 1; i < pontos.length; i++) {
    const dias = Math.round((diaUTC(pontos[i]) - diaUTC(pontos[i - 1])) / MS_DIA);
    if (dias > tol) {
      const de = new Date(diaUTC(pontos[i - 1]) + MS_DIA).toISOString().split('T')[0];
      const ate = new Date(diaUTC(pontos[i]) - MS_DIA).toISOString().split('T')[0];
      out.push({
        de: i === 1 && opts.inicio && pontos[0] === opts.inicio ? opts.inicio : de,
        ate,
        dias,
      });
    }
  }
  return out;
}

/**
 * Lê número digitado em padrão brasileiro: "1.234,50", "397,5", "1.000" (mil) e também "397.50".
 * Ponto só é milhar quando separa grupos de exatamente 3 dígitos. Ilegível/vazio -> NaN.
 */
export const lerNumeroBR = (txt: string): number => {
  const t = txt.trim().replace(/\s/g, '');
  if (!t) {
    return NaN;
  }
  if (/^\d{1,3}(\.\d{3})+(,\d+)?$/.test(t)) {
    return Number(t.replace(/\./g, '').replace(',', '.'));
  }
  if (t.includes(',')) {
    return Number(t.replace(/\./g, '').replace(',', '.'));
  }
  return Number(t);
};

/** Dias corridos entre uma data ISO (YYYY-MM-DD) e hoje. */
export const diasDesde = (iso: string | null | undefined): number | null => {
  if (!iso) {
    return null;
  }
  const hoje = Date.parse(`${hojeISO()}T00:00:00Z`);
  const d = Date.parse(`${iso.split('T')[0]}T00:00:00Z`);
  return Number.isNaN(d) ? null : Math.round((hoje - d) / 86_400_000);
};

/** Cotação com mais de 5 dias já não representa o mercado de hoje. */
export const LIMITE_COTACAO_VELHA_DIAS = 5;

/** " · de 04/12/2026 (há 12 d)" quando a cotação está velha; "" quando está em dia. */
export const sufixoCotacaoVelha = (iso: string | null | undefined): string => {
  const d = diasDesde(iso);
  return d !== null && d > LIMITE_COTACAO_VELHA_DIAS ? ` · de ${dataBR(iso)} (há ${d} d)` : '';
};

export interface PontoRelacao {
  date: string;
  /** numerador ÷ denominador na mesma data */
  value: number;
}

/** Divide duas séries de cotação nas datas em que as duas existem (e o denominador > 0). */
export function serieRelacao(
  numerador: { date: string; value: number | string }[],
  denominador: { date: string; value: number | string }[]
): PontoRelacao[] {
  const den = new Map(denominador.map((d) => [d.date.split('T')[0], Number(d.value)]));
  const out: PontoRelacao[] = [];
  for (const n of numerador) {
    const data = n.date.split('T')[0];
    const d = den.get(data);
    if (d && d > 0) {
      out.push({ date: data, value: Number(n.value) / d });
    }
  }
  return out.sort((a, b) => a.date.localeCompare(b.date));
}

export interface ResumoRelacao {
  atual: number;
  data: string;
  media: number;
  minimo: number;
  maximo: number;
  /** variação do valor atual sobre a média do período, em % */
  desvioMediaPct: number;
  /** posição do valor atual entre mínimo (0) e máximo (100) do período */
  posicaoPct: number;
  pontos: number;
}

export function resumoRelacao(serie: PontoRelacao[]): ResumoRelacao | null {
  if (serie.length === 0) {
    return null;
  }
  const valores = serie.map((p) => p.value);
  const media = valores.reduce((a, b) => a + b, 0) / valores.length;
  const minimo = Math.min(...valores);
  const maximo = Math.max(...valores);
  const ultimo = serie[serie.length - 1];
  return {
    atual: ultimo.value,
    data: ultimo.date,
    media,
    minimo,
    maximo,
    desvioMediaPct: media > 0 ? (ultimo.value / media - 1) * 100 : 0,
    posicaoPct: maximo > minimo ? ((ultimo.value - minimo) / (maximo - minimo)) * 100 : 50,
    pontos: serie.length,
  };
}

/**
 * Converte o preço da @ VIVA (30 kg de peso vivo) para o equivalente em @ de CARCAÇA (15 kg), que é
 * a unidade do indicador CEPEA: R$/@ viva ÷ 30 kg × 15 kg de carcaça ÷ rendimento.
 */
export const arrobaVivaParaCarcaca = (precoArrobaViva: number, rendimentoPct: number): number =>
  rendimentoPct > 0 ? (precoArrobaViva * 0.5) / (rendimentoPct / 100) : NaN;

export interface ComparacaoCepea {
  /** preço negociado já na unidade do indicador (R$/@ de carcaça) */
  precoCarcaca: number;
  /** diferença para o indicador, R$/@ (positivo = pagou/vendeu acima da CEPEA) */
  diferenca: number;
  /** diferença em % sobre o indicador */
  diferencaPct: number;
}

/** Compara um preço negociado com o indicador CEPEA do boi gordo. */
export function compararComCepea(
  preco: number,
  base: 'carcaca' | 'viva',
  cepea: number,
  rendimentoPct = 52
): ComparacaoCepea | null {
  if (!(preco > 0) || !(cepea > 0)) {
    return null;
  }
  const precoCarcaca = base === 'viva' ? arrobaVivaParaCarcaca(preco, rendimentoPct) : preco;
  if (!Number.isFinite(precoCarcaca)) {
    return null;
  }
  return {
    precoCarcaca,
    diferenca: precoCarcaca - cepea,
    diferencaPct: (precoCarcaca / cepea - 1) * 100,
  };
}

export interface ValorAMercado {
  valor: number;
  precoArroba: number;
}

/**
 * Contrato de venda sem preço fixado, em arrobas, de boi: quantidade × cotação do boi gordo (R$/@ de
 * carcaça) somada ao diferencial de base combinado (R$/@, com sinal). Sem quantidade, sem cotação ou em outra unidade/produto, não há o que marcar a mercado.
 */
export function valorAMercado(
  quantidade: number | null | undefined,
  unidade: string | null | undefined,
  produto: string | null | undefined,
  precoArroba: number | null | undefined,
  diferencial = 0
): ValorAMercado | null {
  const q = Number(quantidade);
  const cotacao = Number(precoArroba);
  const p = cotacao + diferencial;
  if (!(q > 0) || !(cotacao > 0) || !(p > 0) || unidade !== '@') {
    return null;
  }
  if (produto && !/boi|gordo|bovin|novilh|vaca/i.test(produto)) {
    return null;
  }
  return { valor: q * p, precoArroba: p };
}

export interface AbastecimentoPreco {
  litros: number | null;
  valor_total: number | null;
  tipo_combustivel?: string | null;
  /** FRO-10: só os itens de combustível (sem Arla/lubrificante). Ausente em lançamentos antigos. */
  valor_combustivel?: number | null;
  litros_combustivel?: number | null;
}

/**
 * Preço médio do diesel pago pelo cliente (R$/L): soma do valor ÷ soma dos litros dos abastecimentos de
 * diesel com valor informado. Sem litros ou sem valor, não há preço (null).
 */
export function precoMedioDiesel(linhas: AbastecimentoPreco[]): number | null {
  let valor = 0;
  let litros = 0;
  for (const l of linhas) {
    const lt = Number(l.litros_combustivel ?? l.litros);
    const v = Number(l.valor_combustivel ?? l.valor_total);
    if (!(lt > 0) || !(v > 0)) {
      continue;
    }
    if (l.tipo_combustivel && !/diesel/i.test(l.tipo_combustivel)) {
      continue;
    }
    valor += v;
    litros += lt;
  }
  return litros > 0 ? valor / litros : null;
}

/**
 * Ágio do bezerro sobre o boi gordo: R$/kg vivo do bezerro ÷ R$/kg vivo do boi (arroba de carcaça de 15 kg
 * com rendimento de 52%, convenção do sistema). Retorna o R$/kg do bezerro e o ágio em %.
 */
export function agioBezerro(
  precoBezerro: number | null | undefined,
  pesoKg: number,
  precoArroba: number | null | undefined,
  rendimentoPct = 52
): { precoKg: number; agioPct: number } | null {
  const b = Number(precoBezerro);
  const a = Number(precoArroba);
  if (!(b > 0) || !(a > 0) || !(pesoKg > 0) || !(rendimentoPct > 0)) {
    return null;
  }
  const precoKg = b / pesoKg;
  const boiKgVivo = a / (15 / (rendimentoPct / 100));
  return { precoKg, agioPct: (precoKg / boiKgVivo - 1) * 100 };
}

/**
 * Margem do lote em R$/@ a partir do JSON de `mercado_ponto_equilibrio`: preço da praça líquido da despesa de venda
 * e do frete, menos o custo da @ (custos + perdas + confinamento ÷ @ de carcaça). Mesma conta do servidor
 * (`fn_mercado_margem_de_equilibrio`), usada no alerta MARGEM_LOTE. Null sem dados ou sem permissão.
 */
export function margemDeEquilibrio(e: Record<string, any> | null | undefined): number | null {
  if (!e || e.sem_permissao) {
    return null;
  }
  const arrobas = Number(e.arrobas_carcaca);
  const preco = Number(e.preco?.valor);
  const custo =
    Number(e.custo_total ?? 0) + Number(e.custo_perdas ?? 0) + Number(e.custo_confinamento ?? 0);
  if (!(arrobas > 0) || !(preco > 0) || !(custo > 0)) {
    return null;
  }
  const desp = e.despesa_venda_pct != null ? Number(e.despesa_venda_pct) : 1.5;
  const frete = e.frete_venda_arroba != null ? Number(e.frete_venda_arroba) : 0;
  return Math.round((preco * (1 - desp / 100) - frete - custo / arrobas) * 100) / 100;
}

export interface ItemEstoquePreco {
  nome: string | null;
  unidade_medida: string | null;
  custo_medio: number | null;
  estoque_atual: number | null;
  /** FRO-23: informada no cadastro do item; quando vazia, deduz pelo nome. */
  categoria_mercado?: string | null;
}

/** Itens que têm o nome parecido mas são outro produto. Só vale para item sem categoria informada. */
const NOME_ENGANOSO = /semente|silagem|bezerr/i;

/**
 * Custo médio ponderado pelo saldo (R$ por unidade de estoque) dos itens cujo nome casa com `padrao` (milho, ração).
 * Itens sem saldo ou sem custo ficam de fora. Se houver mais de uma unidade (saca e kg), vale a de maior saldo —
 * misturar unidades daria um número sem sentido.
 */
export function custoMedioEstoque(
  itens: ItemEstoquePreco[],
  padrao: RegExp,
  categoria?: 'MILHO_GRAO' | 'RACAO'
): { valor: number; unidade: string; itens: number } | null {
  const porUnidade = new Map<string, { custo: number; saldo: number; n: number }>();
  for (const it of itens) {
    const saldo = Number(it.estoque_atual);
    const custo = Number(it.custo_medio);
    const casa = it.categoria_mercado
      ? it.categoria_mercado === categoria
      : !!it.nome && padrao.test(it.nome) && !(categoria && NOME_ENGANOSO.test(it.nome));
    if (!casa || !(saldo > 0) || !(custo > 0)) {
      continue;
    }
    const un = (it.unidade_medida ?? '').trim() || 'un.';
    const acc = porUnidade.get(un) ?? { custo: 0, saldo: 0, n: 0 };
    acc.custo += custo * saldo;
    acc.saldo += saldo;
    acc.n += 1;
    porUnidade.set(un, acc);
  }
  let melhor: [string, { custo: number; saldo: number; n: number }] | null = null;
  for (const e of porUnidade) {
    if (!melhor || e[1].saldo > melhor[1].saldo) {
      melhor = e;
    }
  }
  return melhor
    ? { valor: melhor[1].custo / melhor[1].saldo, unidade: melhor[0], itens: melhor[1].n }
    : null;
}
