import { ultimaDataDoPlano, ultimoMedidorDoPlano } from '../utils/planoPadrao';
import { confirmar } from '../../../lib/dialogos';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { getTodayStr } from '../../../utils/date';
import { PLANO_PADRAO, medidorAtual, usaKm, type ItemPlano } from '../../../utils/manutencaoFrota';

export interface DadosItemPlano {
  id?: string;
  maquina_id: string;
  descricao: string;
  intervalo_medidor: number | null;
  intervalo_dias: number | null;
  ultimo_medidor: number;
  ultima_data: string | null;
}

/** Erros de banco que não chegam em português: serviço repetido e limites dos campos. */
const mensagemErro = (err: any): string => {
  const m = String(err?.message || 'erro desconhecido');
  if (m.includes('uq_manutencao_planos_servico')) {
    return 'esta máquina já tem um item do plano com esse serviço.';
  }
  if (m.includes('manutencao_planos_') && m.includes('check')) {
    return 'intervalo e leitura precisam ser maiores que zero.';
  }
  return m;
};

/**
 * Plano de manutenção preventiva: lê a situação de cada serviço (visão vw_frota_plano_preventivo,
 * calculada no servidor) e grava os itens em manutencao_planos.
 */
export const usePreventivePlan = () => {
  const { activeFarmId, activeTenantId, isGlobalMode, applyFarmFilter } = useFarmFilter();
  const queryClient = useQueryClient();

  const { data: itens = [], isLoading: loading } = useQuery({
    queryKey: ['preventive_plan', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      let q = supabase
        .from('vw_frota_plano_preventivo')
        .select('*')
        .eq('tenant_id', activeTenantId);
      q = applyFarmFilter(q);
      const { data, error } = await q;
      if (error) {
        throw error;
      }
      return (data || []) as ItemPlano[];
    },
    enabled: isGlobalMode ? !!activeTenantId : !!activeFarmId,
  });

  const { data: maquinas = [] } = useQuery({
    queryKey: ['preventive_plan_machines', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      let q = supabase
        .from('maquinas')
        .select('id, nome, tipo_medidor, horimetro_atual, quilometragem_atual, status')
        .eq('tenant_id', activeTenantId)
        .neq('status', 'inactive')
        .order('nome');
      q = applyFarmFilter(q);
      const { data, error } = await q;
      if (error) {
        throw error;
      }
      return data || [];
    },
    enabled: isGlobalMode ? !!activeTenantId : !!activeFarmId,
  });

  const invalidar = () => {
    queryClient.invalidateQueries({ queryKey: ['preventive_plan'] });
    // a revisão geral espelha o cadastro da máquina; abrir OS muda o quadro de manutenções
    queryClient.invalidateQueries({ queryKey: ['machines'] });
    queryClient.invalidateQueries({ queryKey: ['maintenance_orders'] });
    queryClient.invalidateQueries({ queryKey: ['maintenance_board'] });
    queryClient.invalidateQueries({ queryKey: ['fleet_dashboard'] });
  };

  const saveMutation = useMutation({
    mutationFn: async (d: DadosItemPlano) => {
      const campos = {
        descricao: d.descricao.trim(),
        intervalo_medidor: d.intervalo_medidor,
        intervalo_dias: d.intervalo_dias,
        ultimo_medidor: d.ultimo_medidor,
        ultima_data: d.ultima_data,
      };
      const { error } = d.id
        ? await supabase
            .from('manutencao_planos')
            .update(campos)
            .eq('id', d.id)
            .eq('tenant_id', activeTenantId)
        : await supabase
            .from('manutencao_planos')
            .insert([{ ...campos, maquina_id: d.maquina_id, tenant_id: activeTenantId }]);
      if (error) {
        throw error;
      }
    },
    onSuccess: (_r, d) => {
      invalidar();
      toast.success(d.id ? 'Item do plano atualizado.' : 'Serviço incluído no plano preventivo.');
    },
    onError: (err: any) =>
      toast.error(`Não foi possível salvar o item do plano: ${mensagemErro(err)}`),
  });

  const pauseMutation = useMutation({
    mutationFn: async ({ id, ativo }: { id: string; ativo: boolean }) => {
      const { error } = await supabase
        .from('manutencao_planos')
        .update({ ativo })
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: (_r, v) => {
      invalidar();
      toast.success(v.ativo ? 'Item reativado.' : 'Item pausado: deixa de entrar nos avisos.');
    },
    onError: (err: any) => toast.error(`Não foi possível alterar o item: ${mensagemErro(err)}`),
  });

  const deleteMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('manutencao_planos')
        .delete()
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      invalidar();
      toast.success('Item retirado do plano.');
    },
    onError: (err: any) => toast.error(`Não foi possível excluir o item: ${mensagemErro(err)}`),
  });

  // Abre a OS preventiva do item (uma por vez; concluir a OS zera a contagem do item).
  const openOrderMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.rpc('abrir_os_do_plano', {
        p_plano_id: id,
        p_tenant_id: activeTenantId,
      });
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      invalidar();
      toast.success('Ordem de serviço preventiva aberta. Ela está em Manutenções > OS Ativas.');
    },
    onError: (err: any) => toast.error(`Não foi possível abrir a OS: ${mensagemErro(err)}`),
  });

  // Plano padrão: inclui os serviços usuais que a máquina ainda não tem, contando a partir de hoje.
  const templateMutation = useMutation({
    mutationFn: async (maquinaId: string) => {
      const maq: any = maquinas.find((m: any) => m.id === maquinaId);
      if (!maq) {
        throw new Error('selecione a máquina.');
      }
      const ja = new Set(
        itens.filter((i) => i.maquina_id === maquinaId).map((i) => i.descricao.trim().toLowerCase())
      );
      // FRO-14: máquina com uso acumulado não pode nascer "em dia" sem ninguém ter conferido.
      if (
        !(await confirmar(`Incluir o plano padrão de serviços em "${maq.nome}"?`, {
          confirmText: 'Incluir',
          variant: 'primary',
        }))
      ) {
        return null;
      }
      const vencido = !(await confirmar(`Os serviços de "${maq.nome}" foram feitos recentemente?`, {
        confirmText: 'Sim, contar a partir de hoje',
        cancelText: 'Não sei: considerar vencidos',
        variant: 'warning',
      }));
      const novos = PLANO_PADRAO[usaKm(maq.tipo_medidor) ? 'km' : 'h']
        .filter((p) => !ja.has(p.descricao.toLowerCase()))
        .map((p) => ({
          tenant_id: activeTenantId,
          maquina_id: maquinaId,
          descricao: p.descricao,
          intervalo_medidor: p.intervalo_medidor ?? null,
          intervalo_dias: p.intervalo_dias ?? null,
          ultimo_medidor: ultimoMedidorDoPlano(medidorAtual(maq), p.intervalo_medidor, vencido),
          ultima_data: ultimaDataDoPlano(getTodayStr(), p.intervalo_dias, vencido),
        }));
      if (novos.length === 0) {
        return 0;
      }
      const { error } = await supabase.from('manutencao_planos').insert(novos);
      if (error) {
        throw error;
      }
      return novos.length;
    },
    onSuccess: (n) => {
      if (n === null) {
        return;
      }
      invalidar();
      toast.success(
        n > 0
          ? `${n} ${n === 1 ? 'serviço incluído' : 'serviços incluídos'}. Ajuste os intervalos e a última realização pelo manual e pelo histórico da máquina.`
          : 'Esta máquina já tem todos os serviços do plano padrão.'
      );
    },
    onError: (err: any) =>
      toast.error(`Não foi possível aplicar o plano padrão: ${mensagemErro(err)}`),
  });

  return {
    itens,
    maquinas,
    loading,
    saveItem: saveMutation.mutate,
    isSaving: saveMutation.isPending,
    togglePause: pauseMutation.mutate,
    deleteItem: deleteMutation.mutate,
    openOrder: openOrderMutation.mutate,
    isOpeningOrder: openOrderMutation.isPending,
    applyTemplate: templateMutation.mutate,
    isApplyingTemplate: templateMutation.isPending,
  };
};
