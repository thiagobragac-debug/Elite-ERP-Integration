/**
 * Hook for handling sales order mutations (create, update, delete, status changes)
 */

import { traduzErroVendas } from '../../../lib/vendasErros';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import toast from 'react-hot-toast';
import type {
  SalesOrder,
  SalesOrderFormData,
  SalesOrderItemInput,
  SalesOrderStatus,
} from './types';

interface UseSalesMutationsParams {
  selectedOrder: SalesOrder | null;
  onSaveSuccess: () => void;
}

const totalDoItem = (i: SalesOrderItemInput) =>
  Math.max(0, Number(i.quantidade) * Number(i.preco_unitario || 0) - Number(i.desconto || 0));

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
      const itens = data.items || [];
      if (itens.length === 0) {
        throw new Error('Adicione pelo menos um item ao pedido.');
      }
      const ruim = itens.findIndex((i) => !i.produto_id || !(Number(i.quantidade) > 0));
      if (ruim >= 0) {
        throw new Error(`Item ${ruim + 1}: escolha o produto e informe a quantidade.`);
      }
      const total = Math.round(itens.reduce((a, i) => a + totalDoItem(i), 0) * 100) / 100;
      if (!(total > 0)) {
        throw new Error('O valor total do pedido precisa ser maior que zero.');
      }
      const comissao = Number(data.comissao) || 0;
      if (comissao < 0 || comissao > 100) {
        throw new Error('A comissão deve estar entre 0% e 100%.');
      }

      // Número: vazio = o servidor gera o próximo (PV-0001...) de forma atômica. Na edição,
      // vazio mantém o número atual; número digitado não pode repetir na empresa.
      let numero = (data.orderNumber || '').trim();
      if (selectedOrder) {
        if (!numero) {
          numero = selectedOrder.numero_pedido || '';
        }
        const { data: repetidos } = await supabase
          .from('pedidos_venda')
          .select('id')
          .eq('tenant_id', activeTenantId)
          .eq('numero_pedido', numero);
        if ((repetidos || []).some((r) => r.id !== selectedOrder.id)) {
          throw new Error(`Já existe um pedido com o número ${numero}.`);
        }
      }

      const unico = itens.length === 1 ? itens[0] : null;
      const payload = {
        numero_pedido: numero || null,
        cliente_id: data.clientId,
        // Compatibilidade com telas antigas: produto/quantidade só quando há um único item.
        produto_id: unico ? unico.produto_id : null,
        quantidade: unico ? Number(unico.quantidade) : null,
        unidade: unico ? unico.unidade || null : null,
        valor_total: total,
        data_pedido: data.date,
        status: data.status,
        transportadora: data.transportadora?.trim() || null,
        placa_veiculo: data.placa_veiculo?.trim() || null,
        numero_gta: data.numero_gta?.trim() || null,
        forma_pagamento: data.forma_pagamento || null,
        contrato_id: data.contrato_id || null,
        comissao_percentual: comissao > 0 ? comissao : null,
        comissionado_id: comissao > 0 ? data.comissionado_id || null : null,
        comissao_base: data.comissao_base || 'LIQUIDO',
        comissao_modo: data.comissao_modo || 'PROPORCIONAL',
        data_entrega_prevista: data.data_entrega_prevista || null,
        observacoes: data.observacoes?.trim() || null,
      };
      const linhas = (pedidoId: string) =>
        itens.map((i) => ({
          tenant_id: activeTenantId,
          pedido_id: pedidoId,
          produto_id: i.produto_id,
          descricao: i.nome || null,
          quantidade: Number(i.quantidade),
          unidade: i.unidade || null,
          preco_unitario: Number(i.preco_unitario || 0),
          desconto: Number(i.desconto || 0),
          total: Math.round(totalDoItem(i) * 100) / 100,
        }));

      const itensRpc = linhas('00000000-0000-0000-0000-000000000000').map(
        ({ tenant_id: _t, pedido_id: _p, ...resto }) => resto
      );
      if (selectedOrder) {
        const { error } = await supabase.rpc('atualizar_pedido_venda', {
          p_id: selectedOrder.id,
          p_pedido: { ...payload, tenant_id: activeTenantId },
          p_itens: itensRpc,
        });
        if (error) {
          throw error;
        }
      } else {
        // Cabeçalho + itens numa transação só; o servidor confere número e limite de crédito.
        const { error } = await supabase.rpc('criar_pedido_venda', {
          p_pedido: { ...payload, ...insertPayload },
          p_itens: itensRpc,
        });
        if (error) {
          throw error;
        }
      }
    },
    onSuccess: () => {
      refresh();
      onSaveSuccess();
      toast.success('Pedido de venda salvo com sucesso!');
    },
    onError: (err: Error) => {
      console.error('[useSalesMutations] Erro ao salvar pedido:', err);
      toast.error(
        `❌ Erro ao salvar pedido de venda: ${err.message ? traduzErroVendas(err) : 'Erro desconhecido'}`
      );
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
      if (error) {
        throw error;
      }
      if (!apagados || apagados.length === 0) {
        throw new Error(
          'O pedido não foi excluído: seu perfil não tem permissão de exclusão em Vendas.'
        );
      }
    },
    onSuccess: () => {
      refresh();
      toast.success('Pedido excluído com sucesso!');
    },
    onError: (err: Error) => {
      console.error('[useSalesMutations] Erro ao excluir pedido:', err);
      toast.error(`❌ Erro ao excluir pedido: ${traduzErroVendas(err)}`);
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
      if (error) {
        throw error;
      }
      if (!atualizados || atualizados.length === 0) {
        throw new Error(
          'O status não foi alterado: seu perfil não tem permissão de edição em Vendas.'
        );
      }
    },
    onSuccess: () => {
      refresh();
      toast.success('Status do pedido atualizado com sucesso!');
    },
    onError: (err: Error) => {
      console.error('[useSalesMutations] Erro ao atualizar status:', err);
      toast.error(`❌ Erro ao atualizar status: ${traduzErroVendas(err)}`);
    },
  });

  return {
    saveMutation,
    deleteMutation,
    updateStatusMutation,
  };
}
