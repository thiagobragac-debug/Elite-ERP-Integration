/**
 * Catálogo ÚNICO dos indicadores da Home. Cada indicador declara de que módulo depende (para o plano
 * contratado), se mostra dinheiro (só com leitura de Financeiro), para onde o clique leva e como se
 * calcula a partir dos dados já carregados. Regra: sem dado → "---" com o motivo; nunca valor inventado.
 *
 * Os ids são os que ficam gravados na preferência de cada usuário e no padrão da empresa.
 * PNL-03: cada indicador declara as `fontes` de que depende; se uma não carregou, o cartão diz isso (`montarKpi`).
 */
import { concordar } from '../../lib/concordar';
import {
  Activity,
  Beef,
  DollarSign,
  Package,
  PieChart,
  Skull,
  Target,
  TrendingUp,
  Wallet,
  type LucideIcon,
} from 'lucide-react';
import { dataBR, formatarCotacao, sufixoCotacaoVelha } from '../../lib/marketIndicators';
import { fmtMoeda, fmtNum } from './homeCalc';
import { pressaoDePastejo } from '../../utils/pastagem';
import type { FonteHome, HomeData } from './hooks/useExecutiveData';

export interface KpiView {
  value: string;
  subtitle?: string;
  change: string;
  trend: 'up' | 'down' | 'none' | 'neutral';
  progress: number;
  color: string;
  sparkline: { value: number; label?: string }[];
  /** true = sem dado: o cartão fica cinza */
  vazio?: boolean;
}

interface KpiCtx {
  d: HomeData;
  /** meta de GMD (kg/dia); null = ninguém definiu */
  gmdMeta: number | null;
  /** a meta dos lotes não carregou: não pedir para definir o que pode já estar definido */
  metaFalhou?: boolean;
}

export interface KpiDef {
  id: string;
  label: string;
  icon: LucideIcon;
  periodLabel: string;
  /** módulos do plano que liberam o indicador (qualquer um basta) */
  modulos: string[];
  financeiro: boolean;
  /** módulo do perfil que lê o dado; sem essa leitura o cartão não aparece (o servidor também recusa) */
  permissao?: 'bovinocultura' | 'frota';
  href: string;
  hint: string;
  /** o que o indicador mostra, em uma linha, para quem está escolhendo */
  descricao: string;
  fontes: FonteHome[];
  build: (c: KpiCtx) => KpiView;
}

const SEM_DADO = (change: string, color: string, subtitle?: string): KpiView => ({
  value: '---',
  subtitle,
  change,
  trend: 'none',
  progress: 0,
  color,
  sparkline: [],
  vazio: true,
});

export const DEFINA_A_META = 'Defina a meta no lote ou nas Configurações';

const virg = (n: number, casas: number) => fmtNum(n, casas);

export const KPI_CATALOGO: KpiDef[] = [
  {
    id: 'rebanho',
    label: 'Rebanho',
    icon: Beef,
    periodLabel: 'Hoje',
    modulos: ['Bovinocultura'],
    financeiro: false,
    permissao: 'bovinocultura',
    href: '/rebanho/animal',
    hint: 'Abrir Animais',
    descricao: 'Cabeças na fazenda e @ em pé.',
    fontes: ['resumo'],
    build: ({ d }) => {
      const r = d.resumo;
      if (!r) {
        return SEM_DADO('Indisponível agora', '#f97316');
      }
      const n = Number(r.cabecas || 0);
      if (n === 0) {
        return SEM_DADO('Sem animais ativos', '#f97316', 'Cadastre ou importe o rebanho');
      }
      const arrobas = d.categorias.reduce((s, l) => s + l.arrobas, 0);
      const semPeso = d.categorias.reduce((s, l) => s + l.cabecas - l.comPeso, 0);
      return {
        value: `${fmtNum(n)} cab.`,
        subtitle:
          arrobas > 0
            ? `${fmtNum(arrobas)} @ em pé${semPeso > 0 ? ` (${fmtNum(semPeso)} sem peso)` : ''}`
            : 'Na fazenda agora',
        change:
          Number(r.quarentena) > 0
            ? `${fmtNum(Number(r.quarentena))} em quarentena`
            : 'Nenhum em quarentena',
        trend: 'neutral',
        progress: 100,
        color: '#f97316',
        sparkline: [],
      };
    },
  },
  {
    id: 'gmd',
    label: 'GMD do Rebanho',
    icon: Activity,
    periodLabel: 'Últimos 30 dias',
    modulos: ['Bovinocultura'],
    financeiro: false,
    permissao: 'bovinocultura',
    href: '/rebanho/pesagem',
    hint: 'Abrir Pesagens',
    descricao: 'Ganho médio diário dos últimos 30 dias contra a meta.',
    fontes: ['gmd'],
    build: ({ d, gmdMeta, metaFalhou }) => {
      const spark = d.serie
        .filter((p) => p.gmd !== null)
        .map((p) => ({
          value: p.gmd as number,
          label: `${p.label}: ${virg(p.gmd as number, 3)} kg/dia`,
        }));
      const g = d.gmd?.gmd;
      if (g === null || g === undefined) {
        return {
          ...SEM_DADO(
            d.ultimaPesagem ? 'Pesar para atualizar' : 'Sem pesagens registradas',
            '#10b981',
            d.ultimaPesagem
              ? `Sem pesagem válida em 30 dias · última em ${d.ultimaPesagem.slice(8, 10)}/${d.ultimaPesagem.slice(5, 7)}`
              : undefined
          ),
          sparkline: spark,
        };
      }
      if (gmdMeta === null) {
        return {
          value: `${virg(g, 3)} kg/dia`,
          subtitle: `${d.gmd?.animais ?? 0} ${d.gmd?.animais === 1 ? 'animal' : 'animais'}`,
          change: g < 0 ? 'Perdendo peso' : metaFalhou ? 'A meta não carregou' : DEFINA_A_META,
          trend: g < 0 ? 'down' : 'neutral',
          progress: 0,
          color: g < 0 ? '#ef4444' : '#10b981',
          sparkline: spark,
        };
      }
      return {
        value: `${virg(g, 3)} kg/dia`,
        subtitle: `Meta ${virg(gmdMeta, 2)} · ${d.gmd?.animais ?? 0} ${d.gmd?.animais === 1 ? 'animal' : 'animais'}`,
        change: g >= gmdMeta ? 'Dentro da meta' : g < 0 ? 'Perdendo peso' : 'Abaixo da meta',
        trend: g >= gmdMeta ? 'up' : 'down',
        progress: Math.max(0, Math.min(100, Math.round((g / gmdMeta) * 100))),
        color: g < 0 ? '#ef4444' : '#10b981',
        sparkline: spark,
      };
    },
  },
  {
    id: 'lotacao',
    label: 'Lotação das Pastagens',
    icon: PieChart,
    periodLabel: 'Hoje',
    modulos: ['Bovinocultura'],
    financeiro: false,
    permissao: 'bovinocultura',
    href: '/rebanho/pasto',
    hint: 'Abrir Pastos',
    descricao: 'UA por hectare e quanto da capacidade está em uso.',
    fontes: ['lotacao'],
    build: ({ d }) => {
      const l = d.lotacao;
      const cap = Number(l?.capacidade_total || 0);
      if (!l || cap <= 0) {
        return SEM_DADO('Cadastre pastos com área e capacidade', '#3b82f6');
      }
      const ua = Number(l.ua_total || 0);
      const { pct, faixa, cor, sobrelotado } = pressaoDePastejo(ua, cap);
      return {
        value: `${virg(Number(l.media_lotacao || 0), 2)} UA/ha`,
        subtitle: `${virg(ua, 1)} UA para ${virg(cap, 0)} UA de capacidade${l.seca ? ' na seca' : ''}`,
        change: `${virg(pct, 0)}% da capacidade · ${faixa}`,
        trend: sobrelotado ? 'down' : 'neutral',
        progress: Math.min(100, Math.round(pct)),
        color: cor,
        sparkline: [],
      };
    },
  },
  {
    id: 'prenhez',
    label: 'Taxa de Prenhez',
    icon: Activity,
    periodLabel: 'Último toque',
    modulos: ['Bovinocultura'],
    financeiro: false,
    permissao: 'bovinocultura',
    href: '/rebanho/reproducao',
    hint: 'Abrir Reprodução',
    descricao: 'Matrizes prenhas sobre as diagnosticadas.',
    fontes: ['prenhez'],
    build: ({ d }) => {
      const p = d.prenhez;
      if (!p || p.taxa === null) {
        return SEM_DADO('Sem diagnóstico de gestação', '#db2777');
      }
      return {
        value: `${virg(p.taxa, 1)}%`,
        subtitle: `${p.prenhas} de ${p.diagnosticadas} matrizes diagnosticadas`,
        change: p.taxa >= 80 ? 'Dentro do esperado (≥ 80%)' : 'Abaixo de 80%',
        trend: p.taxa >= 80 ? 'up' : 'down',
        progress: Math.round(p.taxa),
        color: '#db2777',
        sparkline: [],
      };
    },
  },
  {
    id: 'ecc',
    label: 'Condição Corporal (ECC)',
    icon: Activity,
    periodLabel: 'Último escore',
    modulos: ['Bovinocultura'],
    financeiro: false,
    permissao: 'bovinocultura',
    href: '/rebanho/reproducao',
    hint: 'Abrir Reprodução',
    descricao: 'Animais com escore corporal abaixo de 3.',
    fontes: ['ecc'],
    build: ({ d }) => {
      const e = d.ecc;
      if (!e || e.avaliados === 0) {
        return SEM_DADO('Sem escore de condição corporal lançado', '#0ea5e9');
      }
      const pct = (e.baixo / e.avaliados) * 100;
      return {
        value: `${virg(pct, 0)}% abaixo de 3`,
        subtitle: `${e.baixo} de ${e.avaliados} animais avaliados (escala 1–5)`,
        change:
          pct <= 10
            ? 'Rebanho em boa condição'
            : pct <= 25
              ? 'Atenção à nutrição'
              : 'Muitos animais magros',
        trend: pct <= 10 ? 'up' : pct <= 25 ? 'neutral' : 'down',
        progress: Math.min(100, Math.round(pct)),
        color: pct <= 10 ? '#10b981' : pct <= 25 ? '#f59e0b' : '#ef4444',
        sparkline: [],
      };
    },
  },
  {
    id: 'mortalidade',
    label: 'Mortalidade (12 meses)',
    icon: Skull,
    periodLabel: '12 meses',
    modulos: ['Bovinocultura'],
    financeiro: false,
    permissao: 'bovinocultura',
    href: '/rebanho/animal',
    hint: 'Abrir Animais',
    descricao: 'Mortes em 12 meses sobre o rebanho médio.',
    fontes: ['mortalidade'],
    build: ({ d }) => {
      const m = d.mortalidade;
      if (!m || m.pct === null) {
        return SEM_DADO('Sem rebanho para calcular', '#ef4444');
      }
      return {
        value: `${virg(m.pct, 1)}%`,
        subtitle: `${m.mortes} ${m.mortes === 1 ? 'morte' : 'mortes'} sobre o rebanho médio`,
        change: m.pct <= 2 ? 'Baixa (≤ 2%)' : m.pct <= 4 ? 'Atenção' : 'Alta: investigar',
        trend: m.pct <= 2 ? 'up' : m.pct <= 4 ? 'neutral' : 'down',
        progress: Math.min(100, Math.round(m.pct * 10)),
        color: m.pct <= 2 ? '#10b981' : m.pct <= 4 ? '#f59e0b' : '#ef4444',
        sparkline: [],
      };
    },
  },
  {
    id: 'caixa',
    label: 'Saldo em Caixa',
    icon: Wallet,
    periodLabel: 'Hoje',
    modulos: ['Financeiro & Banco'],
    financeiro: true,
    href: '/financeiro/contas',
    hint: 'Abrir Contas Bancárias',
    descricao: 'Saldo das contas, a pagar e a receber em 7 dias.',
    fontes: ['financeiro'],
    build: ({ d }) => {
      const c = d.caixa;
      if (!c) {
        return SEM_DADO('Indisponível agora', '#f59e0b');
      }
      const venc = d.titulos?.pagarVencidas;
      const pagar = d.titulos?.pagarSemana.valor ?? 0;
      const receber = d.titulos?.receberSemana.valor ?? 0;
      return {
        value: fmtMoeda(c.saldo),
        subtitle:
          pagar > 0 || receber > 0
            ? `Em 7 dias: pagar ${fmtMoeda(pagar)} · receber ${fmtMoeda(receber)}`
            : 'Nada a pagar ou receber em 7 dias',
        change:
          venc && venc.qtd > 0
            ? `${venc.qtd} ${venc.qtd === 1 ? 'conta vencida' : 'contas vencidas'} (${fmtMoeda(venc.valor)})`
            : 'Nenhuma conta vencida',
        trend: c.saldo < 0 || (venc && venc.qtd > 0) ? 'down' : 'neutral',
        progress: 0,
        color: c.saldo < 0 ? '#ef4444' : '#f59e0b',
        sparkline: c.spark,
      };
    },
  },
  {
    id: 'ebitda',
    label: 'Resultado do Mês',
    icon: TrendingUp,
    periodLabel: 'Competência do mês',
    modulos: ['Financeiro & Banco'],
    financeiro: true,
    href: '/financeiro/dre',
    hint: 'Abrir o resultado (DRE)',
    descricao: 'Receitas menos custos e despesas do mês.',
    fontes: ['financeiro'],
    build: ({ d }) => {
      const r = d.resultadoMes;
      if (!r || (r.receita === 0 && r.despesas === 0)) {
        return SEM_DADO('Sem lançamentos no mês', '#8b5cf6');
      }
      return {
        value: fmtMoeda(r.resultado),
        subtitle: `Receitas ${fmtMoeda(r.receita)} − custos e despesas ${fmtMoeda(r.despesas)}`,
        change: r.margem === null ? 'Sem receita no mês' : `Margem ${virg(r.margem, 1)}%`,
        trend: r.resultado >= 0 ? 'up' : 'down',
        progress: r.margem === null ? 0 : Math.max(0, Math.min(100, Math.round(r.margem))),
        color: r.resultado < 0 ? '#ef4444' : '#8b5cf6',
        sparkline: [],
      };
    },
  },
  {
    id: 'estoque',
    label: 'Valor de Estoque',
    icon: Package,
    periodLabel: 'Hoje',
    modulos: ['Estoque', 'Compra & Cotação'],
    financeiro: true,
    href: '/estoque/dashboard',
    hint: 'Abrir Estoque',
    descricao: 'Valor dos insumos guardados e itens abaixo do mínimo.',
    fontes: ['estoque'],
    build: ({ d }) => {
      const e = d.estoque;
      if (!e || e.valor === null) {
        return SEM_DADO('Sem produtos em estoque', '#6366f1');
      }
      return {
        value: fmtMoeda(e.valor),
        subtitle: 'Saldo × custo médio',
        change:
          e.abaixoMinimo > 0
            ? `${e.abaixoMinimo} ${e.abaixoMinimo === 1 ? 'item abaixo' : 'itens abaixo'} do mínimo`
            : 'Nenhum item abaixo do mínimo',
        trend: e.abaixoMinimo > 0 ? 'down' : 'neutral',
        progress: 0,
        color: '#6366f1',
        sparkline: [],
      };
    },
  },
  {
    id: 'diesel',
    label: 'Diesel (30 dias)',
    icon: Activity,
    periodLabel: 'Últimos 30 dias',
    modulos: ['Máquina & Frota'],
    financeiro: false,
    permissao: 'frota',
    href: '/frota/abastecimento',
    hint: 'Abrir Abastecimentos',
    descricao: 'Litros e gasto com abastecimento em 30 dias.',
    fontes: ['diesel'],
    build: ({ d }) => {
      const x = d.diesel;
      if (!x || x.abastecimentos === 0) {
        return SEM_DADO('Sem abastecimentos no período', '#ef4444');
      }
      return {
        value: `${fmtNum(x.litros)} L`,
        subtitle: `${x.abastecimentos} abastecimentos${x.valor !== null ? ` · ${fmtMoeda(x.valor)}` : ''}`,
        change:
          x.valor !== null && x.litros > 0
            ? `${fmtMoeda(x.valor / x.litros)} por litro`
            : 'Consumo no período',
        trend: 'neutral',
        progress: 0,
        color: '#ef4444',
        sparkline: [],
      };
    },
  },
  {
    id: 'arroba_custo',
    label: 'Custo por @ Produzida',
    icon: DollarSign,
    periodLabel: 'Custo registrado',
    modulos: ['Bovinocultura', 'Financeiro & Banco'],
    financeiro: true,
    href: '/rebanho/dashboard',
    hint: 'Abrir o painel',
    descricao: 'Nutrição, sanidade e maquinário por @ ganha.',
    fontes: ['custeio'],
    build: ({ d }) => {
      const c = d.custeio;
      if (!c || c.sem_permissao) {
        return SEM_DADO('Sem custo registrado', '#16a34a', 'Nutrição + sanidade + maquinário');
      }
      const emEstoque =
        c.custo_arroba === null
          ? undefined
          : `Com a compra do animal: ${fmtMoeda(c.custo_arroba)} por @ em estoque`;
      const produzida = c.custo_arroba_produzida ?? null;
      if (produzida === null) {
        return SEM_DADO('Sem @ produzida ainda: pesar os lotes', '#16a34a', emEstoque);
      }
      const cot = d.precoPraca?.valor ?? d.cotacao?.value ?? null;
      return {
        value: fmtMoeda(produzida),
        subtitle: emEstoque ?? 'Custo sem a compra do animal ÷ @ ganhas',
        change:
          cot !== null
            ? `@ cotação ${fmtMoeda(cot)} · só custo operacional: não é lucro (falta o custo do animal)`
            : 'Sem cotação para comparar',
        trend: 'neutral',
        progress: 0,
        color: '#16a34a',
        sparkline: [],
      };
    },
  },
  {
    id: 'valor_rebanho',
    label: 'Valor do Rebanho a Mercado',
    icon: Target,
    periodLabel: 'Hoje',
    modulos: ['Bovinocultura', 'Mercado'],
    financeiro: true,
    href: '/mercado/indicadores',
    hint: 'Abrir Mercado',
    descricao: 'Quanto vale hoje o gado de venda.',
    fontes: ['valorRebanho'],
    build: ({ d }) => {
      const v = d.valorRebanho;
      if (!v || (v.arrobas <= 0 && !v.bezerros)) {
        return SEM_DADO('Sem peso dos animais para estimar', '#0891b2');
      }
      if (v.valor === null) {
        return SEM_DADO(
          'Sem cotação de mercado',
          '#0891b2',
          `${fmtNum(v.arrobas)} @ de carcaça em pé`
        );
      }
      return {
        value: fmtMoeda(v.valor),
        subtitle: `${fmtNum(v.arrobas)} @ de carcaça × ${fmtMoeda(d.precoPraca?.valor ?? d.cotacao?.value ?? 0)}${
          d.precoPraca
            ? d.precoPraca.semBase
              ? ' (CEPEA SP, sem base cadastrada)'
              : ' (preço da praça)'
            : ''
        }`,
        change:
          v.semPeso > 0
            ? `Faltam ${v.semPeso} ${v.semPeso === 1 ? 'animal' : 'animais'} sem peso`
            : [
                v.vacas ? `vaca gorda −12%` : '',
                v.bezerros ? concordar(`${v.bezerros} bezerro(s) por cabeça`) : '',
                v.matrizes || v.touros
                  ? concordar(`fora: ${v.matrizes} matriz(es) e ${v.touros} touro(s)`)
                  : '',
              ]
                .filter(Boolean)
                .join(' · ') || `Rendimento ${d.rendimentoPct}% · estimativa`,
        trend: 'neutral',
        progress: 0,
        color: '#0891b2',
        sparkline: [],
      };
    },
  },
  {
    id: 'preco_arroba',
    label: 'Boi Gordo (cotação)',
    icon: TrendingUp,
    periodLabel: 'Mercado',
    modulos: ['Mercado'],
    financeiro: false,
    href: '/mercado/indicadores',
    hint: 'Abrir Mercado',
    descricao: 'Preço de mercado do boi gordo.',
    fontes: ['cotacao'],
    build: ({ d }) => {
      const c = d.cotacao;
      if (!c) {
        return SEM_DADO('Sem cotação', '#8b5cf6');
      }
      const var_ =
        c.anterior && c.anterior > 0 ? ((c.value - c.anterior) / c.anterior) * 100 : null;
      return {
        value: formatarCotacao(c.value),
        subtitle: dataBR(c.date),
        change:
          (var_ === null ? 'R$/@' : `${var_ >= 0 ? '+' : ''}${virg(var_, 1)}% vs. anterior`) +
          sufixoCotacaoVelha(c.date),
        trend: var_ === null ? 'none' : var_ >= 0 ? 'up' : 'down',
        progress: 0,
        color: '#8b5cf6',
        sparkline: [...c.serie].reverse().map((x) => ({ value: x.value, label: dataBR(x.date) })),
      };
    },
  },
];

/** Todo painel mostra 4 indicadores (docs/padrao-indicadores.md). */
export const INDICADORES_POR_TELA = 4;

/** PNL-04: na ordem em que o dono pergunta: dinheiro, o gado, o desempenho. */
export const KPI_PADRAO = ['caixa', 'ebitda', 'rebanho', 'gmd'];

/** Quem entra quando faltam indicadores: escolha antiga, perfil sem Financeiro, plano sem o módulo. */
const RESERVA = ['valor_rebanho', 'preco_arroba', 'lotacao', 'mortalidade'];

/**
 * Os 4 indicadores do painel: os escolhidos, na ordem, e o que faltar vem do padrão e da reserva.
 * Escolha gravada com mais de 4 (antes não havia limite) fica com os 4 primeiros.
 */
export const quatroIndicadores = <T extends { id: string }>(ids: string[], liberados: T[]): T[] => {
  const ordem = new Set([...ids, ...KPI_PADRAO, ...RESERVA, ...liberados.map((k) => k.id)]);
  return [...ordem]
    .map((id) => liberados.find((k) => k.id === id))
    .filter((k): k is T => !!k)
    .slice(0, INDICADORES_POR_TELA);
};

/** Conjuntos prontos por tipo de fazenda. */
export const MODELOS_DE_PAINEL: { nome: string; ids: string[] }[] = [
  { nome: 'Ciclo completo', ids: KPI_PADRAO },
  {
    nome: 'Cria',
    ids: ['caixa', 'rebanho', 'prenhez', 'mortalidade'],
  },
  {
    nome: 'Recria e engorda',
    ids: ['caixa', 'valor_rebanho', 'gmd', 'arroba_custo'],
  },
  {
    nome: 'Confinamento',
    ids: ['caixa', 'gmd', 'arroba_custo', 'preco_arroba'],
  },
];

/** PNL-03: número que não veio. Nunca zero, nunca "sem cadastro". */
export const NAO_CARREGOU: KpiView = {
  ...SEM_DADO('Use “Atualizar” para tentar de novo', '#94a3b8', 'Não foi possível carregar'),
};

/** O cartão pronto; null enquanto carrega. */
export function montarKpi(
  def: KpiDef,
  ctx: KpiCtx,
  estado: {
    falhou: ReadonlySet<FonteHome>;
    carregandoFonte: ReadonlySet<FonteHome>;
    dreFalhou: boolean;
  }
): KpiView | null {
  if (def.fontes.some((f) => estado.falhou.has(f)) || (def.id === 'ebitda' && estado.dreFalhou)) {
    return NAO_CARREGOU;
  }
  return def.fontes.some((f) => estado.carregandoFonte.has(f)) ? null : def.build(ctx);
}
