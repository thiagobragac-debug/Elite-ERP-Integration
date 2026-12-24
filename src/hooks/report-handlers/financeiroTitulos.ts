import { concordar } from '../../lib/concordar';
import { supabase } from '../../lib/supabase';
import type { ReportHandler } from '../../types/reports';
import { comFalhas } from './base';
import { withTimeout, buildSparkline, fmtBRL as fmt } from '../../utils/report-utils';
import { formatDateBR } from '../../utils/date';

/**
 * Financeiro: lista de contas a pagar / a receber.
 *
 * - "Atrasado" não é um status gravado: é título em aberto com vencimento anterior a hoje.
 * - Os indicadores vêm do servidor (`financeiro_resumo_titulos`), sobre TODOS os títulos — não só
 *   sobre a página que está na tela.
 */

type TipoLista = 'PAGAR' | 'RECEBER';

const hojeBR = (): string =>
  new Date().toLocaleDateString('en-CA', { timeZone: 'America/Sao_Paulo' });

/** Tira o que quebra a sintaxe do filtro .or() do PostgREST. */
const limparBusca = (s: string) =>
  s
    .replace(/[%,()*\\]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();

interface FiltrosTitulos {
  status?: string;
  search?: string;
  dateStart?: string;
  dateEnd?: string;
  minAmount?: number;
  maxAmount?: number;
}

/** Aplica ao query as mesmas regras de filtro nas duas telas e na exportação. */
async function aplicarFiltros(
  query: any,
  tipo: TipoLista,
  tenantId: string,
  filtros: FiltrosTitulos
) {
  const pago = tipo === 'PAGAR' ? 'PAGO' : 'RECEBIDO';
  const status =
    filtros.status && filtros.status !== 'all' && filtros.status !== 'TODAS'
      ? filtros.status
      : null;

  if (status === 'ATRASADO') {
    query = query.eq('status', 'PENDENTE').lt('data_vencimento', hojeBR());
  } else if (status === 'PAGO' || status === 'RECEBIDO') {
    query = query.eq('status', pago);
  } else if (status) {
    query = query.eq('status', status);
  }

  if (filtros.dateStart) {
    query = query.gte('data_vencimento', filtros.dateStart);
  }
  if (filtros.dateEnd) {
    query = query.lte('data_vencimento', filtros.dateEnd);
  }
  if (filtros.minAmount && filtros.minAmount > 0) {
    query = query.gte('valor_total', filtros.minAmount);
  }
  if (filtros.maxAmount && filtros.maxAmount > 0 && filtros.maxAmount < 1_000_000) {
    query = query.lte('valor_total', filtros.maxAmount);
  }

  const termo = limparBusca(String(filtros.search || ''));
  if (termo) {
    // descrição, documento ou nome do parceiro
    const colParceiro = tipo === 'PAGAR' ? 'fornecedor_id' : 'cliente_id';
    const { data: parc, error: erroParceiros } = await supabase
      .from('parceiros')
      .select('id')
      .eq('tenant_id', tenantId)
      .ilike('nome', `%${termo}%`)
      .limit(200);
    if (erroParceiros) {
      throw erroParceiros;
    }
    const ids = (parc || []).map((p: any) => p.id);
    const partes = [`descricao.ilike.%${termo}%`, `documento.ilike.%${termo}%`];
    if (ids.length) {
      partes.push(`${colParceiro}.in.(${ids.join(',')})`);
    }
    query = query.or(partes.join(','));
  }
  return query;
}

const SELECT_TITULO = '*, parceiros(nome), categorias_sistema(nome)';

/** Dá às linhas os nomes que as telas esperam (categoria como texto). */
const normalizar = (rows: any[]) =>
  (rows || []).map((r) => ({ ...r, categoria: r.categorias_sistema?.nome || null }));

/** Busca todos os títulos que batem com os filtros (para exportar), em blocos de 1000. */
export async function listarTitulosParaExportar(
  tipo: TipoLista,
  tenantId: string,
  fazendaId: string | undefined,
  filtros: FiltrosTitulos,
  limite = 10_000
) {
  const tabela = tipo === 'PAGAR' ? 'contas_pagar' : 'contas_receber';
  const scope = fazendaId ? { fazenda_id: fazendaId } : { tenant_id: tenantId };
  const saida: any[] = [];
  for (let from = 0; from < limite; from += 1000) {
    let q = supabase
      .from(tabela)
      .select(SELECT_TITULO)
      .match(scope)
      .order('data_vencimento', { ascending: true })
      .order('id')
      .range(from, from + 999);
    q = await aplicarFiltros(q, tipo, tenantId, filtros);
    const { data, error } = await q;
    if (error) {
      throw error;
    }
    saida.push(...normalizar(data as any[]));
    if (!data || data.length < 1000) {
      break;
    }
  }
  return saida;
}

const criarHandler = (tipo: TipoLista): ReportHandler => {
  const pagar = tipo === 'PAGAR';
  const tabela = pagar ? 'contas_pagar' : 'contas_receber';
  const colParceiro = pagar ? 'Fornecedor' : 'Cliente';
  const colunas = [
    { header: 'Descrição', accessor: 'descricao' },
    { header: colParceiro, accessor: (row: any) => row.parceiros?.nome || '---' },
    {
      header: 'Valor Total',
      accessor: (row: any) => (row.valor_total ? fmt(Number(row.valor_total)) : 'R$ 0,00'),
      align: 'right' as const,
      soma: {
        de: (row: any) => (row.status === 'CANCELADO' ? 0 : Number(row.valor_total || 0)),
        como: fmt,
      },
    },
    {
      header: 'Vencimento',
      accessor: (row: any) => (row.data_vencimento ? formatDateBR(row.data_vencimento) : '---'),
    },
    {
      header: 'Status',
      accessor: (row: any) =>
        ['PAGO', 'RECEBIDO'].includes(row.status)
          ? pagar
            ? 'Pago'
            : 'Recebido'
          : row.status === 'CANCELADO'
            ? 'Cancelado'
            : 'Em aberto',
    },
  ];

  return async (tenantId, fazendaId, page = 1, pageSize = 25, filters: any = {}) => {
    try {
      const scope = fazendaId ? { fazenda_id: fazendaId } : { tenant_id: tenantId };
      const from = (page - 1) * pageSize;
      const to = from + pageSize - 1;
      const abertos = filters?.status === 'PENDENTE';

      let query = supabase
        .from(tabela)
        .select(SELECT_TITULO, { count: 'exact' })
        .match(scope)
        // em aberto: o mais urgente primeiro; histórico (pagos / todos): o mais recente primeiro
        .order('data_vencimento', { ascending: abertos })
        .order('id')
        .range(from, to);
      query = await aplicarFiltros(query, tipo, tenantId, filters || {});

      const [billsRes, resumoRes] = await Promise.all([
        withTimeout(query as unknown as Promise<any>),
        withTimeout(
          supabase.rpc('financeiro_resumo_titulos', {
            p_tipo: tipo,
            p_fazenda_id: fazendaId || null,
          }) as unknown as Promise<any>
        ),
      ]);
      if (billsRes.error) {
        throw billsRes.error;
      }

      const bills = normalizar(billsRes.data || []);
      const r = resumoRes.data || {};
      const emAberto = Number(r.em_aberto_valor || 0);
      const vencido = Number(r.vencido_valor || 0);
      const aVencer30 = Number(r.a_vencer_30_valor || 0);
      const baixadoMes = Number(r.baixado_mes_valor || 0);
      const sp = buildSparkline(bills, 'data_vencimento', 'valor_total');

      const stats = [
        {
          label: pagar ? 'A pagar (em aberto)' : 'A receber (em aberto)',
          subtitle: r.proximo_vencimento
            ? `Próximo vencimento: ${formatDateBR(r.proximo_vencimento)}`
            : 'Sem vencimentos futuros',
          sparkline: sp,
          value: emAberto > 0 ? fmt(emAberto) : '---',
          color: pagar ? '#6366f1' : '#10b981',
          progress: emAberto > 0 ? 100 : 0,
          change: concordar(`${r.em_aberto_qtd || 0} título(s)`),
          periodLabel: 'Total em aberto',
          trend: 'neutral' as const,
        },
        {
          label: pagar ? 'Vencido' : 'Em atraso',
          subtitle: pagar ? 'Já passou da data de pagar' : 'Clientes que já deveriam ter pago',
          sparkline: sp,
          value: vencido > 0 ? fmt(vencido) : '---',
          color: '#ef4444',
          progress: emAberto > 0 ? Math.min(100, (vencido / emAberto) * 100) : 0,
          change:
            r.vencido_qtd > 0 ? concordar(`${r.vencido_qtd} título(s) vencido(s)`) : 'Nada vencido',
          periodLabel: 'Até hoje',
          trend: r.vencido_qtd > 0 ? ('down' as const) : ('neutral' as const),
        },
        {
          label: 'A vencer em 30 dias',
          subtitle: pagar ? 'Reserve o caixa para estes' : 'Entradas previstas',
          sparkline: sp,
          value: aVencer30 > 0 ? fmt(aVencer30) : '---',
          color: '#f59e0b',
          progress: emAberto > 0 ? Math.min(100, (aVencer30 / emAberto) * 100) : 0,
          change: 'Próximos 30 dias',
          periodLabel: 'Próximos 30 dias',
          trend: 'neutral' as const,
        },
        {
          label: pagar ? 'Pago no mês' : 'Recebido no mês',
          subtitle: r.ultima_baixa
            ? `Última baixa: ${formatDateBR(r.ultima_baixa)}`
            : 'Sem baixas registradas',
          sparkline: sp,
          value: baixadoMes > 0 ? fmt(baixadoMes) : '---',
          color: '#3b82f6',
          progress: baixadoMes > 0 ? 100 : 0,
          change: concordar(`${r.baixado_mes_qtd || 0} baixa(s) no mês`),
          periodLabel: 'Mês atual',
          trend: baixadoMes > 0 ? ('up' as const) : ('neutral' as const),
        },
      ];

      return comFalhas({ data: bills, columns: colunas, stats, totalCount: billsRes.count || 0 }, [
        {
          falhou: resumoRes.error,
          oQue: 'os totais em aberto, vencidos e do mês',
          cartoes: stats.map((s) => s.label),
        },
      ]);
    } catch (error: any) {
      console.error(`[Financeiro] Erro ao listar ${tabela}:`, error);
      return {
        data: [],
        stats: [],
        columns: colunas,
        totalCount: 0,
        error: 'Não foi possível carregar os dados. Tente de novo.',
      };
    }
  };
};

export const contasPagar: ReportHandler = criarHandler('PAGAR');
export const contasReceber: ReportHandler = criarHandler('RECEBER');
