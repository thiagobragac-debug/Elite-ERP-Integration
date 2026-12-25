/**
 * Hook for fetching and managing sales orders data
 */

import { quantos } from '../../../lib/concordar';
import React from 'react';
import { useQuery } from '@tanstack/react-query';
import { useDebounce } from '../../../hooks/useDebounce';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { supabase } from '../../../lib/supabase';
import type { SalesOrder, SalesFilterValues, SalesTabType, SalesStats } from './types';
import { DollarSign, Clock, CheckCircle2, Target } from 'lucide-react';
import { historicoPorMes, media } from '../../../utils/historicoMensal';
import { lerTudo } from '../../../utils/supabasePaging';

interface UseSalesDataParams {
  activeTab: SalesTabType;
  searchTerm: string;
  filterValues: SalesFilterValues;
}

const brl = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

export function useSalesData({ activeTab, searchTerm, filterValues }: UseSalesDataParams) {
  const { activeFarmId, activeTenantId, isGlobalMode, applyFarmFilter } = useFarmFilter();
  const debouncedSearch = useDebounce(searchTerm, 500);

  const isReady = isGlobalMode ? !!activeTenantId : !!activeFarmId;

  const {
    data: rawOrders = [],
    isLoading: loading,
    error: queryError,
  } = useQuery({
    queryKey: [
      'pedidos-venda',
      activeTenantId,
      activeFarmId,
      isGlobalMode,
      filterValues,
      activeTab,
    ],
    queryFn: async () => {
      if (!isReady || !activeTenantId) {
        return [];
      }

      let query = supabase
        .from('pedidos_venda')
        .select('*')
        .eq('tenant_id', activeTenantId)
        .order('data_pedido', { ascending: false })
        .order('created_at', { ascending: false })
        .limit(1000);

      query = applyFarmFilter(query);

      if (activeTab === 'OPEN') {
        query = query.neq('status', 'delivered');
      } else {
        query = query.eq('status', 'delivered');
      }

      if (filterValues.status !== 'all') {
        query = query.eq('status', filterValues.status);
      }

      // Período pela DATA DO PEDIDO (antes filtrava pela data de criação do registro).
      if (filterValues.dateStart) {
        query = query.gte('data_pedido', filterValues.dateStart);
      }
      if (filterValues.dateEnd) {
        query = query.lte('data_pedido', filterValues.dateEnd);
      }

      const { data, error } = await query;
      if (error) {
        throw error;
      }
      if (!data || data.length === 0) {
        return [];
      }

      const clienteIds = [...new Set(data.map((d: SalesOrder) => d.cliente_id).filter(Boolean))];
      const produtoIds = [...new Set(data.map((d: SalesOrder) => d.produto_id).filter(Boolean))];
      const pedidoIds = data.map((d: SalesOrder) => d.id);
      const [parceirosRes, produtosRes, itensRes] = await Promise.all([
        clienteIds.length > 0
          ? supabase.from('parceiros').select('id, nome').in('id', clienteIds)
          : Promise.resolve({ data: [] as { id: string; nome: string }[] }),
        produtoIds.length > 0
          ? supabase
              .from('produtos')
              .select('id, nome')
              .in('id', produtoIds as string[])
          : Promise.resolve({ data: [] as { id: string; nome: string }[] }),
        supabase
          .from('pedidos_venda_itens')
          .select('pedido_id, descricao')
          .in('pedido_id', pedidoIds),
      ]);
      const itensPorPedido: Record<string, string[]> = {};
      (itensRes.data || []).forEach((i: { pedido_id: string; descricao: string | null }) => {
        (itensPorPedido[i.pedido_id] ||= []).push(i.descricao || '');
      });
      const parceirosMap: Record<string, string> = {};
      (parceirosRes.data || []).forEach((p: { id: string; nome: string }) => {
        parceirosMap[p.id] = p.nome;
      });
      const produtosMap: Record<string, string> = {};
      (produtosRes.data || []).forEach((p: { id: string; nome: string }) => {
        produtosMap[p.id] = p.nome;
      });

      return data.map((order: SalesOrder) => {
        const itens = itensPorPedido[order.id] || [];
        return {
          ...order,
          parceiros: { nome: parceirosMap[order.cliente_id] || 'Cliente não informado' },
          itens_count: itens.length,
          produto_nome:
            itens.length > 1
              ? quantos(itens.length, 'item', 'itens')
              : itens[0] || (order.produto_id ? produtosMap[order.produto_id] : undefined),
        };
      });
    },
    enabled: isReady && !!activeTenantId,
  });

  // Indicadores sobre TODOS os pedidos da unidade (independem da aba e dos filtros da lista).
  const { data: kpiOrders = [] } = useQuery({
    queryKey: ['pedidos-venda', 'kpi', activeTenantId, activeFarmId, isGlobalMode],
    queryFn: async () => {
      let query = supabase
        .from('pedidos_venda')
        .select('valor_total, status, data_pedido')
        .eq('tenant_id', activeTenantId)
        .order('id');
      query = applyFarmFilter(query);
      const { data, error } = await lerTudo<any>(query);
      if (error) {
        throw error;
      }
      return data || [];
    },
    enabled: isReady && !!activeTenantId,
  });

  if (queryError) {
    console.error('[useSalesData] Query error:', queryError);
  }

  const orders = React.useMemo(() => {
    if (!debouncedSearch) {
      return rawOrders;
    }
    const termo = debouncedSearch.toLowerCase();
    return rawOrders.filter(
      (o: SalesOrder) =>
        (o.numero_pedido || '').toLowerCase().includes(termo) ||
        (o.parceiros?.nome || '').toLowerCase().includes(termo) ||
        (o.produto_nome || '').toLowerCase().includes(termo)
    );
  }, [rawOrders, debouncedSearch]);

  const stats: SalesStats[] = React.useMemo(() => {
    const validos = kpiOrders.filter((o: any) => o.status !== 'canceled');
    const abertos = validos.filter((o: any) => o.status === 'pending');
    const entregues = validos.filter((o: any) => o.status === 'delivered');
    const soma = (l: any[]) => l.reduce((a, o) => a + Number(o.valor_total || 0), 0);
    const total = soma(validos);
    const porMes = (lista: any[], calcular: (doMes: any[]) => number | null = soma) =>
      historicoPorMes(lista, (o: any) => o.data_pedido, calcular);
    const vazio = validos.length === 0;

    return [
      {
        label: 'Carteira de Pedidos',
        value: vazio ? '---' : brl(total),
        icon: DollarSign,
        color: '#10b981',
        progress: vazio ? 0 : 100,
        change: vazio
          ? 'Sem pedidos'
          : `${quantos(validos.length, 'pedido', 'pedidos')} (sem cancelados)`,
        periodLabel: 'Mês a mês',
        sparkline: porMes(validos),
      },
      {
        label: 'Em Aberto',
        value: vazio ? '---' : brl(soma(abertos)),
        icon: Clock,
        color: '#f59e0b',
        progress: total > 0 ? (soma(abertos) / total) * 100 : 0,
        change: `${abertos.length} aguardando entrega`,
        periodLabel: 'Mês a mês',
        sparkline: porMes(abertos),
      },
      {
        label: 'Entregues',
        value: vazio ? '---' : brl(soma(entregues)),
        icon: CheckCircle2,
        color: '#3b82f6',
        progress: total > 0 ? (soma(entregues) / total) * 100 : 0,
        change: quantos(entregues.length, 'pedido entregue', 'pedidos entregues'),
        periodLabel: 'Mês a mês',
        sparkline: porMes(entregues),
        trend: 'neutral' as const,
      },
      {
        label: 'Ticket Médio',
        value: vazio ? '---' : brl(total / validos.length),
        icon: Target,
        color: '#8b5cf6',
        progress: 0,
        change: 'Valor médio por pedido',
        periodLabel: 'Mês a mês',
        sparkline: porMes(validos, (doMes) => media(doMes, (o) => o.valor_total)),
      },
    ];
  }, [kpiOrders]);

  return {
    orders,
    stats,
    loading,
    error: queryError,
  };
}
