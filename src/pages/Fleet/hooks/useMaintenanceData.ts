import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { useServerPagination } from '../../../hooks/useServerPagination';
import toast from 'react-hot-toast';
import {
  STATUS_OS_ATIVOS,
  STATUS_OS_ENCERRADOS,
  statusOS,
  tipoOS,
  type StatusOS,
} from '../../../utils/manutencaoFrota';

export type MaintenanceStatus = StatusOS;

/** Mensagem do servidor sem o prefixo técnico; as regras da OS já vêm em português. */
const mensagemErro = (err: any) => String(err?.message || 'erro desconhecido');

/** A coluna valor_medidor chega com a migration 20261211120000; sem ela, grava o resto. */
const semColunaMedidor = (err: any) =>
  !!err && /valor_medidor/.test(`${err.message || ''} ${err.details || ''}`) &&
  (err.code === 'PGRST204' || err.code === '42703');

export const useMaintenanceData = (filterValues: any, activeTab: string, searchTerm: string) => {
  const { activeFarmId, activeTenantId, isGlobalMode, applyFarmFilter, insertPayload } =
    useFarmFilter();
  const { page, pageSize, totalCount, setTotalCount, setPage, getRange } = useServerPagination(20);
  const queryClient = useQueryClient();
  const range = getRange();

  const { data: orders = [], isLoading: loading } = useQuery({
    queryKey: [
      'maintenance_orders',
      activeFarmId,
      activeTenantId,
      isGlobalMode,
      range.from,
      range.to,
      filterValues,
      activeTab,
      searchTerm,
    ],
    queryFn: async () => {
      let query = supabase
        .from('manutencao_frota')
        .select(
          '*, maquinas:maquina_id (nome, tipo_medidor, horimetro_atual, quilometragem_atual)',
          { count: 'exact' }
        )
        .eq('tenant_id', activeTenantId)
        .order('data_inicio', { ascending: false });

      query = applyFarmFilter(query);

      if (searchTerm) {
        // vírgula e parênteses quebram o filtro "or" do PostgREST
        const termo = searchTerm.replace(/[,()]/g, ' ').trim();
        if (termo) {
          query = query.or(`descricao.ilike.%${termo}%,responsavel.ilike.%${termo}%`);
        }
      }

      if (filterValues.types && filterValues.types.length > 0) {
        query = query.in(
          'tipo',
          filterValues.types.map((t: string) => tipoOS(t))
        );
      }

      // Aba: OS que pedem ação x histórico (concluídas e canceladas)
      const daAba: StatusOS[] = activeTab === 'HISTORY' ? STATUS_OS_ENCERRADOS : STATUS_OS_ATIVOS;
      let statusFiltro: StatusOS[] = daAba;
      if (filterValues.status && filterValues.status !== 'all') {
        const pedido: StatusOS[] =
          filterValues.status === 'in_progress'
            ? ['in_progress', 'waiting_parts']
            : [statusOS(filterValues.status)];
        statusFiltro = daAba.filter((s) => pedido.includes(s));
      }
      if (statusFiltro.length === 0) {
        setTotalCount(0);
        return [];
      }
      query = query.in('status', statusFiltro);

      if (filterValues.maxCost && filterValues.maxCost < 1000000) {
        query = query.lte('custo', filterValues.maxCost);
      }
      if (filterValues.dateStart) {
        query = query.gte('data_inicio', filterValues.dateStart);
      }
      if (filterValues.dateEnd) {
        query = query.lte('data_inicio', filterValues.dateEnd);
      }

      const { data, count, error } = await query.range(range.from, range.to);

      if (error) {
        throw error;
      }
      if (count !== null && count !== totalCount) {
        setTotalCount(count);
      }

      return (data || []) as any[];
    },
    enabled: isGlobalMode ? !!activeTenantId : !!activeFarmId,
  });

  const invalidar = () => {
    queryClient.invalidateQueries({ queryKey: ['maintenance_orders'] });
    queryClient.invalidateQueries({ queryKey: ['maintenance_board'] });
    queryClient.invalidateQueries({ queryKey: ['fleet_dashboard'] });
    // o servidor muda a situação e o medidor da máquina conforme a OS
    queryClient.invalidateQueries({ queryKey: ['machines'] });
  };

  const saveMutation = useMutation({
    mutationFn: async (data: any) => {
      // Só entram no comando os campos informados: fechar uma OS manda meia dúzia de campos e
      // não pode apagar descrição, trocar o tipo ou mover a OS de fazenda.
      const campos: Record<string, unknown> = {};
      const leva = (chave: string, valor: unknown) => {
        if (valor !== undefined) {
          campos[chave] = valor;
        }
      };
      leva('maquina_id', data.maquina_id || undefined);
      leva('descricao', data.descricao);
      leva('data_inicio', data.data_inicio || undefined);
      leva('responsavel', data.responsavel);
      if (data.tipo !== undefined) {
        campos.tipo = tipoOS(data.tipo);
        campos.tipo_manutencao = campos.tipo;
      }
      if (data.status !== undefined) {
        campos.status = statusOS(data.status);
      }
      if (data.custo !== undefined) {
        campos.custo = Number(data.custo) || 0;
      }
      if (data.data_fim !== undefined) {
        campos.data_fim = data.data_fim || null;
      }
      if (data.valor_medidor !== undefined) {
        const leitura = data.valor_medidor === '' ? null : Number(data.valor_medidor);
        campos.valor_medidor = leitura !== null && Number.isFinite(leitura) ? leitura : null;
      }

      const grava = async (c: Record<string, unknown>) => {
        if (data.id) {
          return supabase
            .from('manutencao_frota')
            .update(c)
            .eq('id', data.id)
            .eq('tenant_id', activeTenantId);
        }
        return supabase.from('manutencao_frota').insert([{ ...c, ...insertPayload }]);
      };

      let { error } = await grava(campos);
      if (semColunaMedidor(error)) {
        const { valor_medidor: _semMedidor, ...resto } = campos;
        ({ error } = await grava(resto));
      }
      if (error) {
        throw error;
      }
    },
    onSuccess: (_d, data: any) => {
      invalidar();
      toast.success(
        statusOS(data?.status) === 'completed' && data?.id
          ? 'Ordem de serviço concluída. A máquina foi liberada.'
          : data?.id
            ? 'Ordem de serviço atualizada.'
            : 'Ordem de serviço aberta.'
      );
    },
    onError: (err: any) => {
      toast.error(`Não foi possível salvar a ordem de serviço: ${mensagemErro(err)}`);
    },
  });

  const statusMutation = useMutation({
    mutationFn: async ({ orderId, status }: { orderId: string; status: MaintenanceStatus }) => {
      const { error } = await supabase
        .from('manutencao_frota')
        .update({ status: statusOS(status) })
        .eq('id', orderId)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      invalidar();
      toast.success('Status da ordem de serviço atualizado.');
    },
    onError: (err: any) => {
      toast.error(`Não foi possível mudar o status: ${mensagemErro(err)}`);
    },
  });

  const deleteMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('manutencao_frota')
        .delete()
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      invalidar();
      toast.success('Ordem de serviço excluída.');
    },
    onError: (err: any) => {
      toast.error(`Não foi possível excluir a ordem de serviço: ${mensagemErro(err)}`);
    },
  });

  return {
    orders,
    loading,
    page,
    pageSize,
    totalCount,
    setPage,
    saveOrder: saveMutation.mutate,
    isSaving: saveMutation.isPending,
    updateStatus: statusMutation.mutate,
    isUpdatingStatus: statusMutation.isPending,
    deleteOrder: deleteMutation.mutate,
  };
};
