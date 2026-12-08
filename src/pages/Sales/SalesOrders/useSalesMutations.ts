/**
 * Hook for handling sales order mutations (create, update, delete, status changes)
 */

import { useMutation, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import toast from 'react-hot-toast';
import type { SalesOrder, SalesOrderFormData, SalesOrderStatus } from './types';

interface UseSalesMutationsParams {
  selectedOrder: SalesOrder | null;
  onSaveSuccess: () => void;
}

export function useSalesMutations({ selectedOrder, onSaveSuccess }: UseSalesMutationsParams) {
  const queryClient = useQueryClient();
  const { insertPayload, activeTenantId } = useFarmFilter();

  const refresh = () => {
    queryClient.invalidateQueries({ queryKey: ['pedidos-venda'] });
    queryClient.invalidateQueries({ queryKey: ['report'] });
    queryClient.invalidateQueries({ queryKey: ['sales_dashboard'] });
  };

  const saveMutation = useMutation({
    mutationFn: async (data: SalesOrderFormData) => {
      if (!activeTenantId) {
        throw new Error('Nenhuma empresa ativa.');
      }
      if (!data.clientId) {
        throw new Error('Selecione o cliente do pedido.');
      }
      if (!data.productId) {
        throw new Error('Selecione o produto do pedido.');
      }
      if (!(Number(data.quantity) > 0)) {
        throw new Error('Informe a quantidade vendida.');
      }
      if (!(Number(data.totalValue) > 0)) {
        throw new Error('O valor total do pedido precisa ser maior que zero.');
      }

      // Número: se vazio, sequencial PV-0001... por empresa (maior sufixo + 1).
      let numero = (data.orderNumber || '').trim();
      if (!numero) {
        const { data: recentes } = await supabase
          .from('pedidos_venda')
          .select('numero_pedido')
          .eq('tenant_id', activeTenantId)
          .ilike('numero_pedido', 'PV-%')
          .limit(2000);
        const maior = (recentes || []).reduce((acc, r) => {
          const m = /^PV-(\d{1,9})$/.exec(r.numero_pedido || '');
          return m ? Math.max(acc, Number(m[1])) : acc;
        }, 0);
        numero = `PV-${String(maior + 1).padStart(4, '0')}`;
      }

      // Número repetido na empresa: bloqueia (o banco não tem índice único).
      const { data: repetidos } = await supabase
        .from('pedidos_venda')
        .select('id')
        .eq('tenant_id', activeTenantId)
        .eq('numero_pedido', numero);
      if ((repetidos || []).some((r) => r.id !== selectedOrder?.id)) {
        throw new Error(`Já existe um pedido com o número ${numero}.`);
      }

      const payload = {
        numero_pedido: numero,
        cliente_id: data.clientId,
        produto_id: data.productId,
        quantidade: Number(data.quantity),
        unidade: data.unit || null,
        valor_total: Number(data.totalValue),
        data_pedido: data.date,
        status: data.status,
      };

      if (selectedOrder) {
        const { data: atualizados, error } = await supabase
          .from('pedidos_venda')
          .update(payload)
          .eq('id', selectedOrder.id)
          .eq('tenant_id', activeTenantId)
          .select('id');
        if (error) throw error;
        if (!atualizados || atualizados.length === 0) {
          throw new Error('O pedido não foi alterado: seu perfil não tem permissão de edição em Vendas.');
        }
      } else {
        const { error } = await supabase.from('pedidos_venda').insert([{ ...payload, ...insertPayload }]);
        if (error) throw error;
      }
    },
    onSuccess: () => {
      refresh();
      onSaveSuccess();
      toast.success('Pedido de venda salvo com sucesso!');
    },
    onError: (err: Error) => {
      console.error('[useSalesMutations] Erro ao salvar pedido:', err);
      toast.error(`❌ Erro ao salvar pedido de venda: ${err.message || 'Erro desconhecido'}`);
    },
  });

  const deleteMutation = useMutation({
    mutationFn: async (id: string) => {
      const { data: apagados, error } = await supabase
        .from('pedidos_venda')
        .delete()
        .eq('id', id)
        .eq('tenant_id', activeTenantId)
        .select('id');
      if (error) throw error;
      if (!apagados || apagados.length === 0) {
        throw new Error('O pedido não foi excluído: seu perfil não tem permissão de exclusão em Vendas.');
      }
    },
    onSuccess: () => {
      refresh();
      toast.success('Pedido excluído com sucesso!');
    },
    onError: (err: Error) => {
      console.error('[useSalesMutations] Erro ao excluir pedido:', err);
      toast.error(`❌ Erro ao excluir pedido: ${err.message}`);
    },
  });

  const updateStatusMutation = useMutation({
    mutationFn: async ({ id, newStatus }: { id: string; newStatus: SalesOrderStatus }) => {
      const { data: atualizados, error } = await supabase
        .from('pedidos_venda')
        .update({ status: newStatus })
        .eq('id', id)
        .eq('tenant_id', activeTenantId)
        .select('id');
      if (error) throw error;
      if (!atualizados || atualizados.length === 0) {
        throw new Error('O status não foi alterado: seu perfil não tem permissão de edição em Vendas.');
      }
    },
    onSuccess: () => {
      refresh();
      toast.success('Status do pedido atualizado com sucesso!');
    },
    onError: (err: Error) => {
      console.error('[useSalesMutations] Erro ao atualizar status:', err);
      toast.error(`❌ Erro ao atualizar status: ${err.message}`);
    },
  });

  return {
    saveMutation,
    deleteMutation,
    updateStatusMutation,
  };
}
