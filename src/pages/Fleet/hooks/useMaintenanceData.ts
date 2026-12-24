import { useEffect } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { useServerPagination } from '../../../hooks/useServerPagination';
import toast from 'react-hot-toast';
import { traduzErroEstoque } from '../../../lib/estoqueErros';
import {
  STATUS_OS_ATIVOS,
  STATUS_OS_ENCERRADOS,
  statusOS,
  tipoOS,
  type StatusOS,
} from '../../../utils/manutencaoFrota';
import { buscarTodasAsLinhas } from '../utils/buscarTodas';
import { motivoDaLeitura } from '../utils/leituraMedidor';
import { hojeBrasilia } from '../../../utils/date';
import type { DadosContaPagar } from '../../../components/Forms/ContaPagarCampos';

export type MaintenanceStatus = StatusOS;

/** As regras da OS já vêm em português; as do estoque (saldo, lote vencido) são traduzidas. */
const mensagemErro = (err: any) => traduzErroEstoque(String(err?.message || 'erro desconhecido'));

export const useMaintenanceData = (
  filterValues: any,
  activeTab: string,
  searchTerm: string,
  /** quadro: todas as OS do filtro (não tem páginas); lista: 20 por vez */
  quadro = false
) => {
  const { activeFarmId, activeTenantId, isGlobalMode, applyFarmFilter, insertPayload } =
    useFarmFilter();
  const { page, pageSize, totalCount, setTotalCount, setPage, getRange } = useServerPagination(20);
  const queryClient = useQueryClient();
  const range = getRange();

  // filtro novo começa da primeira página (a página 3 de antes pode nem existir)
  useEffect(() => {
    queueMicrotask(() => setPage(1));
  }, [filterValues, activeTab, searchTerm, activeFarmId, setPage]);

  /** Consulta da lista com os filtros da tela; null quando a combinação de filtros não admite nenhuma OS. */
  const montarConsulta = (comContagem: boolean) => {
    let query = supabase
      .from('manutencao_frota')
      .select(
        '*, maquinas:maquina_id (nome, tipo_medidor, horimetro_atual, quilometragem_atual), contas_pagar:conta_pagar_id (status, valor_total, data_vencimento)',
        comContagem ? { count: 'exact' } : undefined
      )
      .eq('tenant_id', activeTenantId)
      .order('data_inicio', { ascending: false })
      .order('id');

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
      return null;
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

    return query;
  };

  /** Todas as OS do filtro atual (não só a página), para o quadro e para exportar — FRO-19. */
  const buscarTodasOrdens = async () => {
    if (!montarConsulta(false)) {
      return { linhas: [] as any[], truncado: false };
    }
    return buscarTodasAsLinhas<any>((de, ate) => montarConsulta(false)!.range(de, ate));
  };

  const { data: orders = [], isLoading: loading } = useQuery({
    queryKey: [
      'maintenance_orders',
      activeFarmId,
      activeTenantId,
      isGlobalMode,
      quadro ? 'quadro' : range.from,
      filterValues,
      activeTab,
      searchTerm,
    ],
    queryFn: async () => {
      const query = montarConsulta(true);
      if (!query) {
        setTotalCount(0);
        return [];
      }
      if (quadro) {
        const { linhas } = await buscarTodasOrdens();
        return linhas;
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

  // Indicadores sobre todas as OS (respeitando o período do filtro), não só a página visível.
  const { data: ordensIndicadores = [] } = useQuery({
    queryKey: [
      'maintenance_kpis',
      activeFarmId,
      activeTenantId,
      isGlobalMode,
      filterValues.dateStart,
      filterValues.dateEnd,
    ],
    queryFn: async () => {
      const { linhas } = await buscarTodasAsLinhas<any>((de, ate) => {
        let q = applyFarmFilter(
          supabase
            .from('manutencao_frota')
            .select('id, tipo, status, custo, data_inicio, data_fim')
            .eq('tenant_id', activeTenantId)
            .order('id')
        );
        if (filterValues.dateStart) {
          q = q.gte('data_inicio', filterValues.dateStart);
        }
        if (filterValues.dateEnd) {
          q = q.lte('data_inicio', filterValues.dateEnd);
        }
        return q.range(de, ate);
      });
      return linhas;
    },
    enabled: isGlobalMode ? !!activeTenantId : !!activeFarmId,
  });

  const invalidar = () => {
    queryClient.invalidateQueries({ queryKey: ['maintenance_orders'] });
    queryClient.invalidateQueries({ queryKey: ['maintenance_board'] });
    queryClient.invalidateQueries({ queryKey: ['maintenance_kpis'] });
    queryClient.invalidateQueries({ queryKey: ['fleet_dashboard'] });
    // o servidor muda a situação e o medidor da máquina conforme a OS
    queryClient.invalidateQueries({ queryKey: ['machines'] });
    // peças da OS entram e saem do estoque
    queryClient.invalidateQueries({ queryKey: ['inventory_products'] });
    queryClient.invalidateQueries({ queryKey: ['movements'] });
    // a OS pode gerar, alterar ou apagar conta a pagar
    queryClient.invalidateQueries({ queryKey: ['report', 'contas-pagar'] });
  };

  // Concluir a OS (e, se pedido, gerar a conta a pagar) — uma operação só no servidor.
  const closeMutation = useMutation({
    mutationFn: async (data: {
      id: string;
      custo_pecas_externas: number;
      custo_mao_obra: number;
      mao_obra_propria_horas?: number | null;
      mao_obra_propria_valor_hora?: number | null;
      mecanico?: string;
      parada_inicio?: string | null;
      parada_fim?: string | null;
      data_fim: string;
      valor_medidor: number | null;
      responsavel: string;
      contaPagar: DadosContaPagar | null;
      maquina_id?: string;
    }) => {
      const leituraMotivo = data.maquina_id
        ? await motivoDaLeitura({
            maquinaId: data.maquina_id,
            data: data.data_fim.slice(0, 10),
            leitura: data.valor_medidor,
            registroId: data.id,
          })
        : undefined;
      const { data: res, error } = await supabase.rpc('concluir_manutencao_frota', {
        payload: {
          id: data.id,
          tenant_id: activeTenantId,
          custo_pecas_externas: data.custo_pecas_externas,
          custo_mao_obra: data.custo_mao_obra,
          mao_obra_propria_horas: data.mao_obra_propria_horas ?? null,
          mao_obra_propria_valor_hora: data.mao_obra_propria_valor_hora ?? null,
          mecanico: data.mecanico ?? '',
          parada_inicio: data.parada_inicio ?? null,
          parada_fim: data.parada_fim ?? null,
          data_fim: data.data_fim,
          ...(data.valor_medidor !== null ? { valor_medidor: data.valor_medidor } : {}),
          ...(leituraMotivo ? { leitura_motivo: leituraMotivo } : {}),
          responsavel: data.responsavel,
          ...(data.contaPagar
            ? {
                conta_pagar: {
                  fornecedor_id: data.contaPagar.fornecedorId,
                  vencimento: data.contaPagar.vencimento,
                  metodo: data.contaPagar.metodo,
                  documento: data.contaPagar.documento || null,
                  conta_bancaria_id: data.contaPagar.aVista
                    ? data.contaPagar.contaBancariaId
                    : null,
                },
              }
            : {}),
        },
      });
      if (error) {
        throw error;
      }
      return res;
    },
    onSuccess: (_r, data) => {
      invalidar();
      toast.success(
        data.contaPagar
          ? 'Ordem de serviço concluída e conta a pagar gerada no Financeiro.'
          : 'Ordem de serviço concluída.'
      );
    },
    onError: (err: any) => {
      toast.error(`Não foi possível concluir a ordem de serviço: ${mensagemErro(err)}`);
    },
  });

  // Gerar (ou atualizar) a conta a pagar de uma OS já lançada.
  const payableMutation = useMutation({
    mutationFn: async (data: DadosContaPagar & { id: string }) => {
      const { error } = await supabase.rpc('gerar_conta_pagar_manutencao', {
        p_id: data.id,
        p_tenant_id: activeTenantId,
        p_fornecedor_id: data.fornecedorId,
        p_vencimento: data.vencimento,
        p_metodo: data.metodo,
        p_documento: data.documento || undefined,
        p_conta_bancaria: data.aVista ? data.contaBancariaId : undefined,
      });
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      invalidar();
      toast.success('Conta a pagar gerada no Financeiro.');
    },
    onError: (err: any) => {
      toast.error(`Não foi possível gerar a conta a pagar: ${mensagemErro(err)}`);
    },
  });

  const saveMutation = useMutation({
    mutationFn: async (data: any) => {
      // Só entram no comando os campos informados: fechar uma OS manda meia dúzia de campos e
      // não pode apagar descrição, trocar o tipo ou mover a OS de fazenda.
      const campos: Record<string, unknown> = {};
      let leituraMotivo: string | undefined;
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
      // o total ("custo") é somado pelo servidor a partir das parcelas
      if (data.custo_pecas_externas !== undefined) {
        campos.custo_pecas_externas = Number(data.custo_pecas_externas) || 0;
      }
      if (data.custo_mao_obra !== undefined) {
        campos.custo_mao_obra = Number(data.custo_mao_obra) || 0;
      }
      if (data.data_fim !== undefined) {
        campos.data_fim = data.data_fim || null;
      }
      if (data.valor_medidor !== undefined) {
        const leitura = data.valor_medidor === '' ? null : Number(data.valor_medidor);
        campos.valor_medidor = leitura !== null && Number.isFinite(leitura) ? leitura : null;
        if (data.maquina_id) {
          leituraMotivo = await motivoDaLeitura({
            maquinaId: data.maquina_id,
            data:
              campos.status === 'completed'
                ? String(data.data_fim || hojeBrasilia()).slice(0, 10)
                : data.data_inicio || hojeBrasilia(),
            leitura: campos.valor_medidor as number | null,
            registroId: data.id,
          });
        }
      }

      const envio = { ...campos, ...(leituraMotivo ? { leitura_motivo: leituraMotivo } : {}) };

      // Formulário da OS (nova, ou edição com a lista de peças): OS e peças são gravadas numa
      // operação só no servidor — se faltar saldo de uma peça, nada é gravado.
      if (!data.id || data.itens !== undefined) {
        const { data: res, error } = await supabase.rpc('salvar_manutencao_frota', {
          payload: {
            ...envio,
            ...(data.id
              ? {
                  id: data.id,
                  ...(data.esperado ? { esperado: data.esperado } : {}),
                  ...(data.itens_conhecidos ? { itens_conhecidos: data.itens_conhecidos } : {}),
                }
              : {
                  fazenda_id: insertPayload.fazenda_id,
                  ...(data.novo_id ? { novo_id: data.novo_id } : {}),
                }),
            tenant_id: activeTenantId,
            ...(data.itens !== undefined ? { itens: data.itens } : {}),
          },
        });
        if (error) {
          throw error;
        }
        if (res && res.success === false) {
          throw new Error(res.error || 'Erro ao salvar a ordem de serviço');
        }
        return;
      }

      // Fechamento da OS: atualização parcial (as peças não são tocadas).
      const { error } = await supabase
        .from('manutencao_frota')
        .update(envio)
        .eq('id', data.id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: (_d, data: any) => {
      invalidar();
      toast.success(
        statusOS(data?.status) === 'completed' && data?.id
          ? 'Ordem de serviço concluída.'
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
      // tela aberta há tempo: OS que alguém já concluiu ou cancelou não volta a abrir por aqui
      const { data, error } = await supabase
        .from('manutencao_frota')
        .update({ status: statusOS(status) })
        .eq('id', orderId)
        .eq('tenant_id', activeTenantId)
        .in('status', STATUS_OS_ATIVOS)
        .select('id');
      if (error) {
        throw error;
      }
      if (data?.length === 0) {
        throw new Error('ela foi encerrada em outro aparelho. A lista foi atualizada.');
      }
    },
    onSuccess: () => {
      invalidar();
      toast.success('Status da ordem de serviço atualizado.');
    },
    onError: (err: any) => {
      invalidar();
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
    ordensIndicadores,
    buscarTodasOrdens,
    loading,
    page,
    pageSize,
    totalCount,
    setPage,
    saveOrder: saveMutation.mutate,
    saveOrderAsync: saveMutation.mutateAsync,
    isSaving: saveMutation.isPending,
    updateStatus: statusMutation.mutate,
    isUpdatingStatus: statusMutation.isPending,
    deleteOrder: deleteMutation.mutate,
    closeOrder: closeMutation.mutate,
    isClosing: closeMutation.isPending,
    generatePayable: payableMutation.mutate,
    isGeneratingPayable: payableMutation.isPending,
  };
};
