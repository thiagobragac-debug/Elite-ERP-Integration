/**
 * Hook for handling sales order mutations (create, update, delete, status changes)
 */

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

      const unico = itens.length === 1 ? itens[0] : null;
      const payload = {
        numero_pedido: numero,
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
        comissao_percentual: comissao > 0 ? comissao : null,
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

      if (selectedOrder) {
        const { data: atualizados, error } = await supabase
          .from('pedidos_venda')
          .update({ ...payload, updated_at: new Date().toISOString() })
          .eq('id', selectedOrder.id)
          .eq('tenant_id', activeTenantId)
          .select('id');
        if (error) throw error;
        if (!atualizados || atualizados.length === 0) {
          throw new Error(
            'O pedido não foi alterado: seu perfil não tem permissão de edição em Vendas.'
          );
        }
        // Itens: troca o conjunto inteiro (apaga e regrava).
        const { error: delErr } = await supabase
          .from('pedidos_venda_itens')
          .delete()
          .eq('pedido_id', selectedOrder.id)
          .eq('tenant_id', activeTenantId);
        if (delErr) throw delErr;
        const { error: insErr } = await supabase
          .from('pedidos_venda_itens')
          .insert(linhas(selectedOrder.id));
        if (insErr) {
          throw new Error(
            `Pedido atualizado, mas os itens não foram regravados (${insErr.message}). Abra o pedido e salve de novo.`
          );
        }
      } else {
        const { data: criado, error } = await supabase
          .from('pedidos_venda')
          .insert([{ ...payload, ...insertPayload }])
          .select('id')
          .single();
        if (error) throw error;
        const { error: insErr } = await supabase
          .from('pedidos_venda_itens')
          .insert(linhas(criado.id));
        if (insErr) {
          // Pedido sem itens não pode existir: desfaz o cabeçalho.
          await supabase
            .from('pedidos_venda')
            .delete()
            .eq('id', criado.id)
            .eq('tenant_id', activeTenantId);
          throw new Error(
            `Não foi possível gravar os itens (${insErr.message}). O pedido não foi criado.`
          );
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
      toast.error(`❌ Erro ao atualizar status: ${err.message}`);
    },
  });

  return {
    saveMutation,
    deleteMutation,
    updateStatusMutation,
  };
}
