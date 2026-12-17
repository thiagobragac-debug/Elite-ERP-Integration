/**
 * REL-05: relatórios de fechamento do mês. Cada um chama uma função do servidor (somas no banco, sem teto de linhas
 * do navegador) com período obrigatório: o escolhido na tela de Relatórios ou, sem escolha, o mês atual.
 */
import { supabase } from '../../lib/supabase';
import type { ReportHandler } from '../../types/reports';
import { getTodayStr } from '../../utils/date';
import { fmtBRL, withTimeout } from '../../utils/report-utils';

// Sinal de menos tipográfico (U+2212): o hífen de "-R$ 10.000,00" é ponto de quebra de linha e, em cartão estreito,
// o sinal ficava sozinho numa linha acima do valor.
const fmt = (v: number): string => fmtBRL(v).replace('-', '\u2212');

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
}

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
}): ReportHandler {
  return async (_tenantId, fazendaId, page = 1, pageSize = 20, filters = {}) => {
    const { inicio, fim } = intervaloDoRelatorio(filters);
    const args: Record<string, unknown> = {
      ...(opts.comPeriodo ? { p_inicio: inicio, p_fim: fim } : {}),
      ...(opts.semFazenda ? {} : { p_fazenda: fazendaId || null }),
      ...(opts.extraArgs?.({ inicio, fim, filters }) || {}),
    };
    const { data, error } = await withTimeout(
      supabase.rpc(opts.fn, args) as unknown as Promise<any>
    );
    if (error) {
      throw error;
    }
    const linhas = (data || []) as Linha[];
    const from = (page - 1) * pageSize;
    return {
      data: linhas.slice(from, from + pageSize),
      columns: opts.colunas,
      totalCount: linhas.length,
      stats: (opts.stats?.(linhas) || []).map((s, i) => ({
        id: `s${i}`,
        label: s.label,
        subtitle: opts.comPeriodo ? `${dataBR(inicio)} a ${dataBR(fim)}` : 'Posição de hoje',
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
    { header: 'Crédito', accessor: (r) => brl(r.r_credito) },
    { header: 'Débito', accessor: (r) => brl(r.r_debito) },
    { header: 'Saldo', accessor: (r) => brl(r.r_saldo) },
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
    { header: 'Lançamentos', accessor: (r) => qtd(r.r_qtd, 0) },
    { header: 'Total', accessor: (r) => brl(r.r_total) },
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
    { header: 'Romaneios', accessor: (r) => qtd(r.r_romaneios, 0) },
    { header: 'Cabeças', accessor: (r) => qtd(r.r_cabecas, 0) },
    { header: 'Kg de carcaça', accessor: (r) => qtd(r.r_kg_carcaca, 1) },
    { header: '@ vendidas', accessor: (r) => qtd(r.r_arrobas) },
    { header: 'R$/@ médio', accessor: (r) => brl(r.r_preco_medio_arroba) },
    { header: 'Rendimento médio', accessor: (r) => pct(r.r_rendimento_medio) },
    { header: 'Valor bruto', accessor: (r) => brl(r.r_valor_bruto) },
    { header: 'Funrural retido', accessor: (r) => brl(r.r_funrural) },
    { header: 'Valor líquido', accessor: (r) => brl(r.r_valor_liquido) },
    { header: 'Prazo médio (dias)', accessor: (r) => qtd(r.r_prazo_medio_dias, 1) },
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
    { header: 'Valor bruto', accessor: (r) => brl(r.r_valor_bruto) },
    { header: 'Base do Funrural', accessor: (r) => brl(r.r_base) },
    { header: 'Alíquota', accessor: (r) => pct(r.r_aliquota) },
    { header: 'Funrural retido', accessor: (r) => brl(r.r_funrural) },
    { header: 'Valor líquido', accessor: (r) => brl(r.r_valor_liquido) },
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
    { header: 'A vencer', accessor: (r) => brl(r.r_a_vencer) },
    { header: '1 a 30 dias', accessor: (r) => brl(r.r_d1_30) },
    { header: '31 a 60 dias', accessor: (r) => brl(r.r_d31_60) },
    { header: '61 a 90 dias', accessor: (r) => brl(r.r_d61_90) },
    { header: 'Mais de 90 dias', accessor: (r) => brl(r.r_d90_mais) },
    { header: 'Total vencido', accessor: (r) => brl(r.r_vencido) },
    { header: 'Total em aberto', accessor: (r) => brl(r.r_total) },
    { header: 'Maior atraso (dias)', accessor: (r) => qtd(r.r_maior_atraso, 0) },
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
    { header: 'Entradas previstas', accessor: (r) => brl(r.r_prev_entradas) },
    { header: 'Saídas previstas', accessor: (r) => brl(r.r_prev_saidas) },
    { header: 'Entradas realizadas', accessor: (r) => brl(r.r_real_entradas) },
    { header: 'Saídas realizadas', accessor: (r) => brl(r.r_real_saidas) },
    { header: 'Saldo previsto', accessor: (r) => brl(r.r_saldo_previsto) },
    { header: 'Saldo realizado', accessor: (r) => brl(r.r_saldo_realizado) },
    { header: 'Acumulado previsto', accessor: (r) => brl(r.r_acum_previsto) },
    { header: 'Acumulado realizado', accessor: (r) => brl(r.r_acum_realizado) },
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
    { header: 'Cabeças vendidas', accessor: (r) => qtd(r.r_vendidas, 0) },
    { header: '@ vendidas', accessor: (r) => qtd(r.r_arrobas_vendidas) },
    { header: 'Receita', accessor: (r) => brl(r.r_receita) },
    { header: 'Custo dos vendidos', accessor: (r) => brl(r.r_custo_vendidos) },
    { header: 'Margem', accessor: (r) => brl(r.r_margem) },
    { header: 'Margem %', accessor: (r) => pct(r.r_margem_pct) },
    { header: 'Custo R$/@', accessor: (r) => brl(r.r_custo_arroba) },
    { header: 'Margem R$/@', accessor: (r) => brl(r.r_margem_arroba) },
  ],
  stats: (l) => [
    { label: 'Receita dos lotes vendidos', value: fmt(soma(l, 'r_receita')) },
    { label: 'Custo dos vendidos', value: fmt(soma(l, 'r_custo_vendidos')) },
    { label: 'Margem', value: fmt(soma(l, 'r_margem')) },
  ],
});

export const posicaoContratos: ReportHandler = criar({
  fn: 'relatorio_posicao_contratos',
  comPeriodo: false,
  colunas: [
    { header: 'Contrato', accessor: (r) => r.r_contrato },
    { header: 'Contraparte', accessor: (r) => r.r_contraparte },
    { header: 'Produto', accessor: (r) => r.r_produto || '' },
    { header: 'Unidade', accessor: (r) => r.r_unidade || '' },
    { header: 'Contratado', accessor: (r) => qtd(r.r_contratado) },
    { header: 'Entregue', accessor: (r) => qtd(r.r_entregue) },
    { header: 'A entregar', accessor: (r) => qtd(r.r_a_entregar) },
    { header: 'Fixado', accessor: (r) => qtd(r.r_fixado) },
    { header: 'A fixar', accessor: (r) => qtd(r.r_a_fixar) },
    { header: 'Valor fixado', accessor: (r) => brl(r.r_valor_fixado) },
    { header: 'Fim', accessor: (r) => dataBR(r.r_fim) },
  ],
  stats: (l) => [
    { label: 'Contratos vigentes', value: String(l.length) },
    { label: 'Valor já fixado', value: fmt(soma(l, 'r_valor_fixado')) },
  ],
});

export const posicaoFinanciamentos: ReportHandler = criar({
  fn: 'relatorio_posicao_financiamentos',
  comPeriodo: false,
  colunas: [
    { header: 'Financiamento', accessor: (r) => r.r_financiamento },
    { header: 'Instituição', accessor: (r) => r.r_instituicao || '' },
    { header: 'Cédula', accessor: (r) => r.r_cedula || '' },
    { header: 'Contratado', accessor: (r) => brl(r.r_valor_contratado) },
    {
      header: 'Parcelas pagas',
      accessor: (r) => `${qtd(r.r_parcelas_pagas, 0)}/${qtd(r.r_parcelas_total, 0)}`,
    },
    {
      header: 'Saldo devedor',
      accessor: (r) => brl(r.r_saldo_devedor) + (r.r_estimado ? ' (estimado)' : ''),
    },
    { header: 'Total em aberto', accessor: (r) => brl(r.r_total_em_aberto) },
    { header: 'Próxima parcela', accessor: (r) => dataBR(r.r_proxima_data) },
    { header: 'Valor da próxima', accessor: (r) => brl(r.r_proxima_valor) },
    { header: 'Juros no ano', accessor: (r) => brl(r.r_juros_ano) },
  ],
  stats: (l) => [
    { label: 'Saldo devedor', value: fmt(soma(l, 'r_saldo_devedor')) },
    { label: 'Total em aberto', value: fmt(soma(l, 'r_total_em_aberto')) },
    { label: 'Juros no ano', value: fmt(soma(l, 'r_juros_ano')) },
  ],
});
