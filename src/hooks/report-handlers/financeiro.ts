import { supabase } from '../../lib/supabase';
import type { ReportHandler } from '../../types/reports';
import {
  todayBR,
  monthYearBR,
  periodoBR,
  fmtDateBR,
  latestDate,
  earliestPending,
  latestPaid,
  withTimeout,
  buildSparkline,
  fmtBRL as fmt,
} from '../../utils/report-utils';
import { formatDateBR, hojeBrasilia, hojeMaisDiasBrasilia } from '../../utils/date';
import { somarDias } from '../../utils/fluxoCaixaProjecao';

/**
 * Financeiro: Fluxo de Caixa
 * Lista COMPLETA do período (RPC financeiro_fluxo_caixa): realizado pelo extrato + todos os títulos em aberto
 * até o fim do período, inclusive os vencidos. Período padrão: hoje − 30 a hoje + 90 (filters.inicio / fim).
 * O saldo projetado é calculado na tela sobre essa lista inteira (utils/fluxoCaixaProjecao.ts).
 */
export const fluxoCaixa: ReportHandler = async (
  tenantId,
  fazendaId,
  _page = 1,
  _pageSize = 50,
  filters
) => {
  const columns = [
    { header: 'Descrição', accessor: 'description' },
    { header: 'Categoria', accessor: 'category' },
    { header: 'Valor', accessor: (row: any) => (row.amount ? fmt(row.amount) : 'R$ 0,00') },
    {
      header: 'Vencimento / Data',
      accessor: (row: any) => (row.date ? formatDateBR(row.date) : 'N/A'),
    },
    { header: 'Tipo', accessor: (row: any) => (row.type === 'inflow' ? '🟢 Entrada' : '🔴 Saída') },
    {
      header: 'Status',
      accessor: (row: any) => (row.status === 'paid' ? '✅ Liquidado' : '⏳ Pendente'),
    },
  ];

  try {
    const today = hojeBrasilia();
    const inicio = (filters?.inicio as string) || somarDias(today, -30);
    const fim = (filters?.fim as string) || somarDias(today, 90);

    const [bankRes, linhasRes, flowStatsRes, cpvRes] = await Promise.all([
      withTimeout(
        supabase.rpc('get_banking_consolidated_balance', {
          p_tenant_id: tenantId,
          p_fazenda_id: fazendaId,
        }) as unknown as Promise<any>
      ),
      withTimeout(
        supabase.rpc('financeiro_fluxo_caixa', {
          p_inicio: inicio,
          p_fim: fim,
          p_fazenda: fazendaId || null,
        }) as unknown as Promise<any>
      ),
      withTimeout(
        supabase.rpc('calculate_cash_flow_summary', {
          p_tenant_id: tenantId,
          p_fazenda_id: fazendaId,
        }) as unknown as Promise<any>
      ),
      // CPV (competência) dos animais vendidos/abatidos: maquinário + frete + despesa de venda.
      // Falha silenciosa: a visão só existe depois da migration dos fretes da Frota.
      withTimeout(
        supabase
          .from('vw_frota_cpv_vendidos')
          .select('mes, animais_baixados, cpv_total')
          .eq('tenant_id', tenantId)
          .order('mes', { ascending: false })
          .limit(1) as unknown as Promise<any>
      ).catch(() => ({ data: null })),
    ]);

    if (linhasRes.error) {
      throw linhasRes.error;
    }
    const linhas: any[] = Array.isArray(linhasRes.data) ? linhasRes.data : [];
    const previstoPagar = linhas.filter((l) => l.status === 'pending' && l.type === 'outflow');
    const previstoReceber = linhas.filter((l) => l.status === 'pending' && l.type === 'inflow');

    const totalBalance = Number(bankRes.data?.total_balance || bankRes.data?.saldo_total || 0);
    const inMonth = Number(flowStatsRes.data?.inMonth || 0);
    const outMonth = Number(flowStatsRes.data?.outMonth || 0);
    const netMonth = inMonth - outMonth;

    // Runway: meses de fôlego com base no burn rate mensal
    // Considera também os títulos a pagar já vencidos ou que vencem nos próximos 30 dias: o saldo "livre"
    // é o que sobra depois deles (LIVE-35: antes ignorava o compromisso já assumido).
    const limite30 = new Date();
    limite30.setDate(limite30.getDate() + 30);
    const limite30Iso = limite30.toISOString().slice(0, 10);
    const comprometido30 = previstoPagar
      .filter((p) => p.atrasado || String(p.data_vencimento || '').slice(0, 10) <= limite30Iso)
      .reduce((s, p) => s + Number(p.valor_total || 0), 0);
    const saldoLivre = totalBalance - comprometido30;
    const runway = outMonth > 0 ? (Math.max(0, saldoLivre) / outMonth).toFixed(1) : '---';

    // Vencidos: títulos a pagar em aberto com vencimento anterior a hoje (lista completa, não só uma página)
    const vencidosPagar = previstoPagar.filter((p) => p.atrasado).length;

    const cpvMes = cpvRes?.data?.[0] || null;
    const spPagar = buildSparkline(previstoPagar, 'data_vencimento', 'valor_total');
    const spReceber = buildSparkline(previstoReceber, 'data_vencimento', 'valor_total');

    return {
      data: linhas,
      columns,
      stats: [
        {
          id: 'patrimonio',
          label: 'Saldo em contas',
          subtitle: `Saldo em ${todayBR()}`,
          sparkline: spReceber.length > 0 ? spReceber : spPagar,
          value: totalBalance !== 0 ? fmt(totalBalance) : '---',
          change:
            vencidosPagar > 0
              ? `${vencidosPagar} título(s) a pagar vencido(s)`
              : 'Contas bancárias e caixa',
          trend: 'neutral' as const,
          color: '#10b981',
          progress: 100,
        },
        {
          id: 'resultado',
          label: 'Resultado do mês (caixa)',
          subtitle: `Recebido − pago em ${periodoBR()}`,
          sparkline: spReceber,
          value: inMonth > 0 || outMonth > 0 ? fmt(netMonth) : '---',
          change: inMonth > 0 || outMonth > 0 ? 'Baixas do mês' : 'Sem baixas no mês',
          trend: netMonth >= 0 ? ('up' as const) : ('down' as const),
          color: '#3b82f6',
          progress: inMonth > 0 ? Math.min(100, Math.max(0, (inMonth / (outMonth || 1)) * 50)) : 0,
        },
        {
          id: 'runway',
          label: 'Fôlego de caixa',
          subtitle:
            comprometido30 > 0
              ? `(Saldo − ${fmt(comprometido30)} a pagar em 30 dias) ÷ gasto pago no mês`
              : 'Saldo ÷ gasto pago no mês',
          sparkline: spPagar,
          value: runway !== '---' ? `${runway} meses` : '---',
          change:
            runway !== '---'
              ? Number(runway) > 12
                ? 'Folgado'
                : 'Atenção'
              : 'Sem pagamentos no mês',
          trend: runway !== '---' && Number(runway) > 6 ? ('up' as const) : ('neutral' as const),
          color: '#8b5cf6',
          progress: runway !== '---' ? Math.min(100, (parseFloat(runway) / 24) * 100) : 0,
        },
        {
          id: 'cpv',
          label: 'CPV dos animais vendidos',
          subtitle: cpvMes
            ? `Competência ${String(cpvMes.mes).slice(5, 7)}/${String(cpvMes.mes).slice(0, 4)}`
            : 'Maquinário, frete e despesa de venda',
          sparkline: [],
          value: cpvMes ? fmt(Number(cpvMes.cpv_total || 0)) : '---',
          change: cpvMes
            ? `${cpvMes.animais_baixados} animal(is) baixado(s)`
            : 'Sem animais vendidos',
          trend: 'neutral' as const,
          color: '#f59e0b',
          progress: cpvMes ? 100 : 0,
        },
        {
          id: 'entradas',
          label: 'Entradas no mês',
          subtitle: `Referência: ${monthYearBR()}`,
          sparkline: spReceber,
          value: inMonth > 0 ? fmt(inMonth) : '---',
          change: inMonth > 0 ? 'Recebido' : 'Sem recebimentos no mês',
          trend: inMonth > 0 ? ('up' as const) : ('neutral' as const),
          color: '#10b981',
          progress: inMonth > 0 ? 100 : 0,
        },
      ],
      totalCount: linhas.length,
      meta: { saldoContas: totalBalance, inicio, fim },
    };
  } catch (error: any) {
    console.error('Error:', error);
    return {
      data: [],
      stats: [],
      columns,
      totalCount: 0,
      error: 'Não foi possível carregar os dados. Tente de novo.',
    };
  }
};

/**
 * Financeiro: Contas a Pagar / a Receber — ver financeiroTitulos.ts
 */
export { contasPagar, contasReceber } from './financeiroTitulos';

/**
 * Financeiro: Extrato Bancário
 */
export const extratoBancario: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20
) => {
  const columns = [
    { header: 'Banco', accessor: 'banco' },
    { header: 'Conta', accessor: 'conta' },
    { header: 'Tipo', accessor: 'tipo' },
    { header: 'Saldo Atual', accessor: 'saldo' },
  ];

  try {
    const from = (page - 1) * pageSize;
    const to = from + pageSize - 1;

    // Conta bancária costuma ser da empresa (sem fazenda): com uma fazenda ativa, filtrar só por
    // fazenda_id deixava a lista vazia. Mesma regra do saldo (get_banking_consolidated_balance).
    let contasQuery = supabase
      .from('contas_bancarias')
      .select('*', { count: 'exact' })
      .eq('tenant_id', tenantId);
    if (fazendaId) {
      const { data: faz } = await supabase
        .from('fazendas')
        .select('unidade_id')
        .eq('id', fazendaId)
        .maybeSingle();
      contasQuery = contasQuery.or(
        [
          `fazenda_id.eq.${fazendaId}`,
          'is_global.is.true',
          'and(fazenda_id.is.null,unidade_id.is.null)',
          ...(faz?.unidade_id ? [`unidade_id.eq.${faz.unidade_id}`] : []),
        ].join(',')
      );
    }

    const [contasRes, summaryRes] = await Promise.all([
      withTimeout(
        contasQuery.order('banco').order('id').range(from, to) as unknown as Promise<any>
      ),
      withTimeout(
        supabase.rpc('get_banking_consolidated_balance', {
          p_tenant_id: tenantId,
          p_fazenda_id: fazendaId,
        }) as unknown as Promise<any>
      ),
    ]);

    if (contasRes.error) {
      throw contasRes.error;
    }

    const contas = contasRes.data || [];
    const saldoTotal = Number(summaryRes.data?.saldo_total || summaryRes.data?.total_balance || 0);
    const contasAtivas = summaryRes.data?.contas_ativas || contasRes.count || 0;

    // Liquidez imediata = saldo de contas correntes (tipo = 'corrente')
    const liquidezImediata = contas
      .filter(
        (c: any) => c.tipo?.toLowerCase() === 'corrente' || c.tipo?.toLowerCase() === 'checking'
      )
      .reduce((acc: number, c: any) => acc + Number(c.saldo_atual || 0), 0);

    // Sparkline de saldo por conta (distribui saldos pelas contas como pontos)
    const spContas =
      contas.length > 0
        ? contas.map((c: any, i: number) => ({
            value: Number(c.saldo_atual || 0),
            label: `C${i + 1}`,
          }))
        : [];

    // Real date from bank accounts
    const _lastBankDate =
      contas.length > 0
        ? latestDate(contas, 'updated_at') || latestDate(contas, 'created_at')
        : null;

    return {
      data: contas.map((c: any) => ({
        id: c.id,
        banco: c.banco || c.nome_banco || '---',
        conta: c.conta || c.numero_conta || '---',
        saldo: c.saldo_atual !== undefined ? fmt(Number(c.saldo_atual)) : '---',
        tipo: c.tipo || '---',
      })),
      columns,
      stats: [
        {
          label: 'Saldo Consolidado',
          subtitle: _lastBankDate ? `Atualizado em ${_lastBankDate}` : `Posição em ${todayBR()}`,
          sparkline: spContas,
          value: saldoTotal !== 0 ? fmt(saldoTotal) : '---',
          change: saldoTotal > 0 ? 'Total auditado' : saldoTotal < 0 ? 'Negativo!' : 'Sem saldo',
          trend: saldoTotal > 0 ? ('up' as const) : ('neutral' as const),
        },
        {
          label: 'Contas Ativas',
          subtitle: _lastBankDate ? `Cadastro em ${_lastBankDate}` : `Inventário em ${todayBR()}`,
          sparkline: spContas,
          value: contasAtivas > 0 ? String(contasAtivas) : '---',
          change: contasAtivas > 0 ? 'Contas cadastradas' : 'Sem contas',
          trend: 'neutral' as const,
        },
        {
          label: 'Liquidez Imediata',
          subtitle: _lastBankDate ? `Disponível em ${_lastBankDate}` : `Disponível em ${todayBR()}`,
          sparkline: spContas,
          value:
            liquidezImediata > 0 ? fmt(liquidezImediata) : saldoTotal > 0 ? fmt(saldoTotal) : '---',
          change: liquidezImediata > 0 ? 'Contas correntes' : 'Ver saldo total',
          trend: 'neutral' as const,
        },
        {
          label: 'Contas cadastradas',
          subtitle: `Posição em ${todayBR()}`,
          sparkline: spContas,
          value: contasRes.count !== null && contasRes.count > 0 ? String(contasRes.count) : '---',
          change: contasRes.count > 0 ? 'Contas bancárias' : 'Nenhuma conta',
          trend: 'neutral' as const,
        },
      ],
      totalCount: contasRes.count || 0,
    };
  } catch (error: any) {
    console.error('Error:', error);
    return {
      data: [],
      stats: [],
      columns,
      totalCount: 0,
      error: 'Não foi possível carregar os dados. Tente de novo.',
    };
  }
};

/**
 * Financeiro: Intelligence Overview (KPIs + Insights)
 */
export const financeOverview: ReportHandler = async (tenantId, fazendaId) => {
  const columns = [
    { header: 'Insight / Oportunidade', accessor: 'title' },
    { header: 'Detalhes', accessor: 'desc' },
    { header: 'Impacto', accessor: (row: any) => row.impact || 'MÉDIO' },
  ];

  try {
    const scope = fazendaId ? { fazenda_id: fazendaId } : { tenant_id: tenantId };
    const today = hojeBrasilia();

    const [bankRes, payableRes, receivableRes, indRes] = await Promise.all([
      withTimeout(
        supabase.rpc('get_banking_consolidated_balance', {
          p_tenant_id: tenantId,
          p_fazenda_id: fazendaId,
        }) as unknown as Promise<any>
      ),
      withTimeout(
        supabase
          .from('contas_pagar')
          .select('valor_total, valor_baixado, status, data_vencimento, data_pagamento')
          .match(scope)
          .order('data_vencimento', { ascending: false })
          .limit(500) as unknown as Promise<any>
      ),
      withTimeout(
        supabase
          .from('contas_receber')
          .select('valor_total, valor_baixado, status, data_vencimento, data_recebimento')
          .match(scope)
          .order('data_vencimento', { ascending: false })
          .limit(500) as unknown as Promise<any>
      ),
      // FIN-17: totais somados no servidor (a lista acima só serve para o minigráfico, limitada a 500).
      withTimeout(
        supabase.rpc('financeiro_indicadores', {
          p_fazenda: fazendaId ?? null,
        }) as unknown as Promise<any>
      ),
    ]);
    const ind = indRes?.error ? null : (indRes?.data as Record<string, number> | null);

    const totalBalance = Number(bankRes.data?.saldo_total || bankRes.data?.total_balance || 0);

    const payables = payableRes.data || [];
    const receivables = receivableRes.data || [];

    // em aberto = PENDENTE (pagar) / PENDENTE (receber); cancelados e baixados ficam de fora
    const totalPayable = ind
      ? Number(ind.a_pagar_aberto || 0)
      : payables
          .filter((p: any) => p.status === 'PENDENTE')
          .reduce((acc: number, p: any) => acc + Number(p.valor_total || 0), 0);

    const totalReceivable = ind
      ? Number(ind.a_receber_aberto || 0)
      : receivables
          .filter((r: any) => r.status === 'PENDENTE')
          .reduce((acc: number, r: any) => acc + Number(r.valor_total || 0), 0);

    const overduePayable = ind
      ? Number(ind.a_pagar_vencidos || 0)
      : payables.filter(
          (p: any) => p.status === 'PENDENTE' && p.data_vencimento && p.data_vencimento < today
        ).length;

    const overdueReceivable = ind
      ? Number(ind.a_receber_vencidos || 0)
      : receivables.filter(
          (r: any) => r.status === 'PENDENTE' && r.data_vencimento && r.data_vencimento < today
        ).length;

    // Índice de Liquidez Corrente: (Caixa + A Receber) / A Pagar
    const currentRatio =
      totalPayable > 0
        ? (totalBalance + totalReceivable) / totalPayable
        : totalBalance > 0
          ? 9.9
          : 0;

    // Valores REALIZADOS nos últimos 90 dias (data de pagamento/recebimento efetiva).
    const desde90 = hojeMaisDiasBrasilia(-90);
    const pagos90Local = payables
      .filter(
        (p: any) =>
          p.status === 'PAGO' &&
          String(p.data_pagamento || p.data_vencimento || '').slice(0, 10) >= desde90
      )
      .reduce((acc: number, p: any) => acc + Number(p.valor_baixado ?? p.valor_total ?? 0), 0);
    const recebidos90Local = receivables
      .filter(
        (r: any) =>
          r.status === 'RECEBIDO' &&
          String(r.data_recebimento || r.data_vencimento || '').slice(0, 10) >= desde90
      )
      .reduce((acc: number, r: any) => acc + Number(r.valor_baixado ?? r.valor_total ?? 0), 0);

    const pagos90 = ind ? Number(ind.pago_90 || 0) : pagos90Local;
    const recebidos90 = ind ? Number(ind.recebido_90 || 0) : recebidos90Local;

    // Runway: saldo ÷ média mensal do que realmente foi pago nos últimos 90 dias.
    const monthlyBurn = pagos90 / 3;
    const runway = monthlyBurn > 0 ? (totalBalance / monthlyBurn).toFixed(1) : null;

    // Resultado de caixa (regime de caixa) dos últimos 90 dias — substitui o antigo
    // "EBITDA = 22% do A/R", que era uma margem fixa inventada, não um número da fazenda.
    const resultadoCaixa90 = recebidos90 - pagos90;
    const temMovimento90 = pagos90 > 0 || recebidos90 > 0;

    const hasData = totalBalance > 0 || totalPayable > 0 || totalReceivable > 0;

    const insights = hasData
      ? [
          totalReceivable > 0 && {
            id: 1,
            type: 'opportunity',
            title: 'Contas a receber em aberto',
            desc: `Você tem ${fmt(totalReceivable)} a receber${overdueReceivable > 0 ? `, sendo ${overdueReceivable} título(s) em atraso` : ''}.`,
            impact: overdueReceivable > 0 ? 'ALTO' : 'MÉDIO',
            color: '#10b981',
          },
          overduePayable > 0 && {
            id: 2,
            type: 'warning',
            title: 'Títulos Vencidos a Pagar',
            desc: `${overduePayable} título(s) de contas a pagar estão vencidos. Risco de multa e juros.`,
            impact: 'ALTO',
            color: '#ef4444',
          },
          overdueReceivable > 0 && {
            id: 3,
            type: 'warning',
            title: 'Inadimplência Detectada',
            desc: `${overdueReceivable} título(s) a receber em atraso. Acionar cobrança.`,
            impact: 'MÉDIO',
            color: '#f59e0b',
          },
          currentRatio > 0 &&
            currentRatio < 1.5 && {
              id: 4,
              type: 'warning',
              title: 'Pouca folga para pagar as contas',
              desc: `O saldo mais o que há a receber cobre ${currentRatio.toFixed(2).replace('.', ',')} vez(es) o que há a pagar. Vale reforçar o capital de giro.`,
              impact: 'ALTO',
              color: '#ef4444',
            },
        ].filter(Boolean)
      : [];

    const spPay = buildSparkline(payables, 'data_vencimento', 'valor_total');
    const spReceive = buildSparkline(receivables, 'data_vencimento', 'valor_total');

    return {
      data: insights,
      stats: [
        {
          id: 'patrimonio',
          label: 'Saldo em contas',
          subtitle: `Saldo em ${todayBR()}`,
          sparkline: spReceive.length > 0 ? spReceive : spPay,
          value: totalBalance !== 0 ? fmt(totalBalance) : '---',
          change: totalBalance !== 0 ? 'Contas bancárias e caixa' : 'Sem contas ou saldo zerado',
          trend: totalBalance > 0 ? ('up' as const) : ('neutral' as const),
          color: '#10b981',
          progress: totalBalance > 0 ? 100 : 0,
          periodLabel: 'Saldo total',
        },
        {
          id: 'ebitda',
          label: 'Resultado de Caixa (90 dias)',
          subtitle: 'Recebido − pago nos últimos 90 dias',
          sparkline: spReceive,
          value: temMovimento90 ? fmt(resultadoCaixa90) : '---',
          change: temMovimento90
            ? `Recebido ${fmt(recebidos90)} · Pago ${fmt(pagos90)}`
            : 'Sem movimento realizado',
          trend: temMovimento90
            ? resultadoCaixa90 >= 0
              ? ('up' as const)
              : ('down' as const)
            : ('neutral' as const),
          color: '#3b82f6',
          progress:
            recebidos90 > 0
              ? Math.max(0, Math.min(100, (resultadoCaixa90 / recebidos90) * 100))
              : 0,
          periodLabel: 'Regime de caixa',
        },
        {
          id: 'runway',
          label: 'Quanto tempo o caixa aguenta',
          subtitle: 'Saldo ÷ média mensal paga (90 dias)',
          sparkline: spPay,
          value: runway ? `${runway} meses` : '---',
          change: runway
            ? Number(runway) > 6
              ? 'Estável'
              : 'Atenção'
            : 'Sem pagamentos no período',
          trend: runway && Number(runway) > 6 ? ('up' as const) : ('neutral' as const),
          color: '#8b5cf6',
          progress: runway ? Math.min(100, (parseFloat(runway) / 24) * 100) : 0,
          periodLabel: 'Dá para pagar as contas por esse tempo',
        },
        {
          id: 'liquidez',
          label: 'Folga para pagar as contas',
          subtitle: `(A receber + saldo) ÷ a pagar, em ${todayBR()}`,
          sparkline: spReceive,
          value: currentRatio > 0 ? currentRatio.toFixed(2) : '---',
          change:
            currentRatio > 0 ? (currentRatio > 1.5 ? 'Saudável ✅' : 'Atenção ⚠️') : 'Sem dados',
          trend:
            currentRatio > 1.5
              ? ('up' as const)
              : currentRatio > 0
                ? ('down' as const)
                : ('neutral' as const),
          color: '#f59e0b',
          progress: currentRatio > 0 ? Math.min(100, (currentRatio / 3) * 100) : 0,
          periodLabel: 'Acima de 1 cobre tudo o que há a pagar',
        },
      ],
      columns,
      totalCount: insights.length,
      healthScore: currentRatio > 0 ? Math.min(100, Math.floor(currentRatio * 30)) : 0,
    };
  } catch (error) {
    console.error('[FinanceOverview] Critical Failure:', error);
    return {
      data: [],
      stats: [],
      columns,
      totalCount: 0,
      error: 'Não foi possível carregar os dados. Tente de novo.',
    };
  }
};
