/**
 * REL-05: relatórios de fechamento do mês. Cada um chama uma função do servidor (somas no banco, sem teto de linhas
 * do navegador) com período obrigatório: o escolhido na tela de Relatórios ou, sem escolha, o mês atual.
 */
import { valorNaMoeda } from '../../utils/contratoObjeto';
import { supabase } from '../../lib/supabase';
import type { ReportHandler } from '../../types/reports';
import { getTodayStr } from '../../utils/date';
import { fmtBRL, withTimeout } from '../../utils/report-utils';
import { lerTudo } from '../../utils/supabasePaging';

const fmt = fmtBRL;

const ISO = /^\d{4}-\d{2}-\d{2}$/;
const dataBR = (d: unknown) => (d ? String(d).slice(0, 10).split('-').reverse().join('/') : '');
const num = (v: unknown) => (v === null || v === undefined ? null : Number(v));
const brl = (v: unknown) => (num(v) === null ? '' : fmt(Number(v)));
const qtd = (v: unknown, casas = 2) =>
  num(v) === null
    ? ''
    : Number(v).toLocaleString('pt-BR', { minimumFractionDigits: 0, maximumFractionDigits: casas });
const pct = (v: unknown) => (num(v) === null ? '' : `${qtd(v)}%`);

export function intervaloDoRelatorio(filters: Record<string, unknown> = {}) {
  const hoje = getTodayStr();
  const fim = ISO.test(String(filters.dateEnd ?? '')) ? String(filters.dateEnd) : hoje;
  const inicio = ISO.test(String(filters.dateStart ?? ''))
    ? String(filters.dateStart)
    : `${hoje.slice(0, 8)}01`;
  return { inicio, fim };
}

type Linha = Record<string, any>;
interface Coluna {
  header: string;
  accessor: (r: Linha) => unknown;
  align?: 'right';
  soma?: { de: (r: Linha) => unknown; como: (n: number) => string };
}

const dinheiro = (header: string, campo: string, somar = true): Coluna => ({
  header,
  accessor: (r) => brl(r[campo]),
  align: 'right',
  ...(somar ? { soma: { de: (r: Linha) => r[campo], como: fmt } } : {}),
});
const quantidade = (header: string, campo: string, casas: number, somar: boolean): Coluna => ({
  header,
  accessor: (r) => qtd(r[campo], casas),
  align: 'right',
  ...(somar ? { soma: { de: (r: Linha) => r[campo], como: (n: number) => qtd(n, casas) } } : {}),
});

function criar(opts: {
  fn: string;
  comPeriodo: boolean;
  semFazenda?: boolean;
  colunas: Coluna[];
  extraArgs?: (ctx: {
    inicio: string;
    fim: string;
    filters: Record<string, unknown>;
  }) => Record<string, unknown>;
  stats?: (linhas: Linha[]) => { label: string; value: string }[];
  avisos?: (linhas: Linha[]) => string[];
}): ReportHandler {
  return async (_tenantId, fazendaId, page = 1, pageSize = 20, filters = {}) => {
    const { inicio, fim } = intervaloDoRelatorio(filters);
    const args: Record<string, unknown> = {
      ...(opts.comPeriodo ? { p_inicio: inicio, p_fim: fim } : {}),
      ...(opts.semFazenda ? {} : { p_fazenda: fazendaId || null }),
      ...(opts.extraArgs?.({ inicio, fim, filters }) || {}),
    };
    // a função devolve em ordem fixa; a API entrega mil linhas por vez
    const { data: linhas, error } = await withTimeout(
      lerTudo<Linha>(supabase.rpc(opts.fn as any, args) as any)
    );
    if (error) {
      throw error;
    }
    const texto = opts.comPeriodo ? `${dataBR(inicio)} a ${dataBR(fim)}` : 'Posição de hoje';
    const from = (page - 1) * pageSize;
    return {
      data: linhas.slice(from, from + pageSize),
      columns: opts.colunas,
      totalCount: linhas.length,
      meta: { periodo: texto, avisos: opts.avisos?.(linhas) ?? [] },
      stats: (opts.stats?.(linhas) || []).map((s, i) => ({
        id: `s${i}`,
        label: s.label,
        subtitle: texto,
        sparkline: [],
        value: s.value,
        change: '',
        trend: 'neutral' as const,
        color: '#10b981',
        progress: 0,
        periodLabel: '',
      })),
    };
  };
}

const soma = (l: Linha[], k: string) => l.reduce((a, r) => a + Number(r[k] || 0), 0);

export const extratoPorConta: ReportHandler = criar({
  fn: 'relatorio_extrato_conta',
  comPeriodo: true,
  semFazenda: true,
  extraArgs: ({ filters }) => ({ p_conta: filters.contaId || null }),
  colunas: [
    { header: 'Conta', accessor: (r) => r.r_conta },
    { header: 'Data', accessor: (r) => dataBR(r.r_data) },
    { header: 'Linha', accessor: (r) => r.r_linha },
    { header: 'Descrição', accessor: (r) => r.r_descricao || '' },
    { header: 'Origem', accessor: (r) => r.r_origem || '' },
    dinheiro('Crédito', 'r_credito', false),
    dinheiro('Débito', 'r_debito', false),
    dinheiro('Saldo', 'r_saldo', false),
  ],
  stats: (l) => {
    const finais = l.filter((r) => r.r_linha === 'SALDO FINAL');
    return [
      { label: 'Contas no relatório', value: String(finais.length) },
      { label: 'Saldo final somado', value: fmt(soma(finais, 'r_saldo')) },
      {
        label: 'Divergências com o cadastro',
        value: String(l.filter((r) => r.r_linha === 'CONFERÊNCIA').length),
      },
    ];
  },
});

export const razaoPorCategoria: ReportHandler = criar({
  fn: 'relatorio_razao_categoria',
  comPeriodo: true,
  colunas: [
    { header: 'Natureza', accessor: (r) => (r.r_natureza === 'RECEITA' ? 'Receita' : 'Despesa') },
    { header: 'Categoria', accessor: (r) => r.r_categoria },
    { header: 'Centro de custo', accessor: (r) => r.r_centro },
    quantidade('Lançamentos', 'r_qtd', 0, true),
    dinheiro('Total', 'r_total', false),
  ],
  stats: (l) => {
    const rec = soma(
      l.filter((r) => r.r_natureza === 'RECEITA'),
      'r_total'
    );
    const des = soma(
      l.filter((r) => r.r_natureza === 'DESPESA'),
      'r_total'
    );
    return [
      { label: 'Recebido', value: fmt(rec) },
      { label: 'Pago', value: fmt(des) },
      { label: 'Resultado de caixa', value: fmt(rec - des) },
    ];
  },
});

export const vendasPorComprador: ReportHandler = criar({
  fn: 'relatorio_vendas_por_comprador',
  comPeriodo: true,
  colunas: [
    { header: 'Comprador', accessor: (r) => r.r_comprador },
    quantidade('Romaneios', 'r_romaneios', 0, true),
    quantidade('Cabeças', 'r_cabecas', 0, true),
    quantidade('Kg de carcaça', 'r_kg_carcaca', 1, true),
    quantidade('@ vendidas', 'r_arrobas', 2, true),
    dinheiro('R$/@ médio', 'r_preco_medio_arroba', false),
    { header: 'Rendimento médio', accessor: (r) => pct(r.r_rendimento_medio), align: 'right' },
    dinheiro('Valor bruto', 'r_valor_bruto'),
    dinheiro('Funrural retido', 'r_funrural'),
    dinheiro('Valor líquido', 'r_valor_liquido'),
    quantidade('Prazo médio (dias)', 'r_prazo_medio_dias', 1, false),
  ],
  stats: (l) => [
    { label: 'Valor bruto vendido', value: fmt(soma(l, 'r_valor_bruto')) },
    { label: 'Arrobas vendidas', value: qtd(soma(l, 'r_arrobas')) },
    { label: 'Funrural retido', value: fmt(soma(l, 'r_funrural')) },
  ],
});

export const funruralPeriodo: ReportHandler = criar({
  fn: 'relatorio_funrural_periodo',
  comPeriodo: true,
  colunas: [
    { header: 'Acerto', accessor: (r) => dataBR(r.r_data) },
    { header: 'Romaneio', accessor: (r) => r.r_romaneio },
    { header: 'Comprador', accessor: (r) => r.r_comprador },
    { header: 'CNPJ/CPF', accessor: (r) => r.r_cnpj || '' },
    dinheiro('Valor bruto', 'r_valor_bruto'),
    dinheiro('Base do Funrural', 'r_base'),
    { header: 'Alíquota', accessor: (r) => pct(r.r_aliquota), align: 'right' },
    dinheiro('Funrural retido', 'r_funrural'),
    dinheiro('Valor líquido', 'r_valor_liquido'),
  ],
  stats: (l) => [
    { label: 'Base somada', value: fmt(soma(l, 'r_base')) },
    { label: 'Funrural retido', value: fmt(soma(l, 'r_funrural')) },
  ],
});

export const inadimplencia: ReportHandler = criar({
  fn: 'relatorio_inadimplencia',
  comPeriodo: false,
  colunas: [
    { header: 'Cliente', accessor: (r) => r.r_cliente },
    dinheiro('A vencer', 'r_a_vencer'),
    dinheiro('1 a 30 dias', 'r_d1_30'),
    dinheiro('31 a 60 dias', 'r_d31_60'),
    dinheiro('61 a 90 dias', 'r_d61_90'),
    dinheiro('Mais de 90 dias', 'r_d90_mais'),
    dinheiro('Total vencido', 'r_vencido'),
    dinheiro('Total em aberto', 'r_total'),
    quantidade('Maior atraso (dias)', 'r_maior_atraso', 0, false),
  ],
  stats: (l) => [
    { label: 'Total vencido', value: fmt(soma(l, 'r_vencido')) },
    { label: 'Total em aberto', value: fmt(soma(l, 'r_total')) },
    { label: 'Clientes em atraso', value: String(l.filter((r) => Number(r.r_vencido) > 0).length) },
  ],
});

export const fluxoPrevistoRealizado: ReportHandler = criar({
  fn: 'relatorio_fluxo_previsto_realizado',
  comPeriodo: true,
  colunas: [
    { header: 'Mês', accessor: (r) => String(r.r_mes).slice(0, 7).split('-').reverse().join('/') },
    dinheiro('Entradas previstas', 'r_prev_entradas'),
    dinheiro('Saídas previstas', 'r_prev_saidas'),
    dinheiro('Entradas realizadas', 'r_real_entradas'),
    dinheiro('Saídas realizadas', 'r_real_saidas'),
    dinheiro('Saldo previsto', 'r_saldo_previsto'),
    dinheiro('Saldo realizado', 'r_saldo_realizado'),
    dinheiro('Acumulado previsto', 'r_acum_previsto', false),
    dinheiro('Acumulado realizado', 'r_acum_realizado', false),
  ],
  stats: (l) => [
    { label: 'Saldo previsto', value: fmt(soma(l, 'r_saldo_previsto')) },
    { label: 'Saldo realizado', value: fmt(soma(l, 'r_saldo_realizado')) },
  ],
});

export const resultadoLoteVendido: ReportHandler = criar({
  fn: 'relatorio_resultado_lote_vendido',
  comPeriodo: false,
  colunas: [
    { header: 'Lote', accessor: (r) => r.r_lote },
    { header: 'Situação', accessor: (r) => r.r_situacao },
    quantidade('Cabeças vendidas', 'r_vendidas', 0, true),
    quantidade('@ vendidas', 'r_arrobas_vendidas', 2, true),
    dinheiro('Receita', 'r_receita'),
    dinheiro('Custo dos vendidos', 'r_custo_vendidos'),
    dinheiro('Margem', 'r_margem'),
    { header: 'Margem %', accessor: (r) => pct(r.r_margem_pct), align: 'right' },
    dinheiro('Custo R$/@', 'r_custo_arroba', false),
    dinheiro('Margem R$/@', 'r_margem_arroba', false),
  ],
  stats: (l) => [
    { label: 'Receita dos lotes vendidos', value: fmt(soma(l, 'r_receita')) },
    { label: 'Custo dos vendidos', value: fmt(soma(l, 'r_custo_vendidos')) },
    { label: 'Margem', value: fmt(soma(l, 'r_margem')) },
  ],
  avisos: (l) => {
    const sem = l.filter((r) => Number(r.r_receita) > 0 && !(Number(r.r_custo_vendidos) > 0));
    return sem.length > 0
      ? [
          `Sem nenhum custo lançado: ${sem.map((r) => r.r_lote).join(', ')}. A margem mostrada é a receita inteira.`,
        ]
      : [];
  },
});

export const posicaoContratos: ReportHandler = criar({
  fn: 'relatorio_posicao_contratos',
  comPeriodo: false,
  colunas: [
    { header: 'Contrato', accessor: (r) => r.r_contrato },
    { header: 'Contraparte', accessor: (r) => r.r_contraparte },
    { header: 'Produto', accessor: (r) => r.r_produto || '' },
    { header: 'Unidade', accessor: (r) => r.r_unidade || '' },
    quantidade('Contratado', 'r_contratado', 2, false),
    quantidade('Entregue', 'r_entregue', 2, false),
    quantidade('A entregar', 'r_a_entregar', 2, false),
    quantidade('Fixado', 'r_fixado', 2, false),
    quantidade('A fixar', 'r_a_fixar', 2, false),
    // a soma da coluna é só a dos contratos em real; os em dólar têm o próprio cartão
    {
      header: 'Valor fixado',
      accessor: (r) =>
        r.r_moeda === 'USD'
          ? valorNaMoeda(Number(r.r_valor_fixado || 0), 'USD')
          : brl(r.r_valor_fixado),
      align: 'right',
      soma: { de: (r) => (r.r_moeda === 'USD' ? 0 : r.r_valor_fixado), como: fmt },
    },
    { header: 'Fim', accessor: (r) => dataBR(r.r_fim) },
  ],
  stats: (l) => [
    { label: 'Contratos vigentes', value: String(l.length) },
    {
      label: 'Valor já fixado',
      value: fmt(
        soma(
          l.filter((r) => r.r_moeda !== 'USD'),
          'r_valor_fixado'
        )
      ),
    },
    ...(l.some((r) => r.r_moeda === 'USD')
      ? [
          {
            label: 'Valor já fixado em dólar',
            value: valorNaMoeda(
              soma(
                l.filter((r) => r.r_moeda === 'USD'),
                'r_valor_fixado'
              ),
              'USD'
            ),
          },
        ]
      : []),
  ],
});

export const posicaoFinanciamentos: ReportHandler = criar({
  fn: 'relatorio_posicao_financiamentos',
  comPeriodo: false,
  colunas: [
    { header: 'Financiamento', accessor: (r) => r.r_financiamento },
    { header: 'Instituição', accessor: (r) => r.r_instituicao || '' },
    { header: 'Cédula', accessor: (r) => r.r_cedula || '' },
    dinheiro('Contratado', 'r_valor_contratado'),
    {
      header: 'Parcelas pagas',
      accessor: (r) => `${qtd(r.r_parcelas_pagas, 0)}/${qtd(r.r_parcelas_total, 0)}`,
    },
    {
      header: 'Saldo devedor',
      accessor: (r) => brl(r.r_saldo_devedor) + (r.r_estimado ? ' (estimado)' : ''),
      align: 'right',
      soma: { de: (r) => r.r_saldo_devedor, como: fmt },
    },
    dinheiro('Total em aberto', 'r_total_em_aberto'),
    { header: 'Próxima parcela', accessor: (r) => dataBR(r.r_proxima_data) },
    dinheiro('Valor da próxima', 'r_proxima_valor'),
    dinheiro('Juros no ano', 'r_juros_ano'),
  ],
  stats: (l) => [
    { label: 'Saldo devedor', value: fmt(soma(l, 'r_saldo_devedor')) },
    { label: 'Total em aberto', value: fmt(soma(l, 'r_total_em_aberto')) },
    { label: 'Juros no ano', value: fmt(soma(l, 'r_juros_ano')) },
  ],
});
