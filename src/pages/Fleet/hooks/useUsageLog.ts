import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';

export interface Apontamento {
  id: string;
  maquina_id: string;
  data: string;
  uso: number;
  atividade: string;
  pasto_id: string | null;
  lote_id: string | null;
  operador: string | null;
  observacao: string | null;
  custo_unitario: number | null;
  custo_total: number | null;
  maquinas?: { nome: string; tipo_medidor: string | null } | null;
  pastos?: { nome: string } | null;
  lotes?: { nome: string } | null;
}

export interface DadosApontamento {
  id?: string;
  maquina_id: string;
  data: string;
  uso: number;
  atividade: string;
  pasto_id: string | null;
  lote_id: string | null;
  operador: string | null;
  observacao: string | null;
  /** só no lançamento: informado à mão quando a máquina ainda não tem custo calculado */
  custo_unitario?: number | null;
}

export interface RateioLinha {
  mes: string;
  destino_tipo: 'LOTE' | 'PASTO' | 'SEM_DESTINO';
  destino_id: string | null;
  destino_nome: string;
  apontamentos: number;
  horas: number | null;
  km: number | null;
  custo: number;
  sem_custo: number;
}

const mensagemErro = (err: any) => String(err?.message || 'erro desconhecido');

/** Apontamento de uso das máquinas: o que cada uma fez, por quanto tempo e para qual pasto/lote. */
export const useUsageLog = () => {
  const { activeFarmId, activeTenantId, isGlobalMode, applyFarmFilter } = useFarmFilter();
  const queryClient = useQueryClient();
  const habilitado = isGlobalMode ? !!activeTenantId : !!activeFarmId;

  const { data: apontamentos = [], isLoading: loading } = useQuery({
    queryKey: ['frota_apontamentos', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      let q = supabase
        .from('frota_apontamentos')
        .select(
          '*, maquinas:maquina_id(nome, tipo_medidor), pastos:pasto_id(nome), lotes:lote_id(nome)'
        )
        .eq('tenant_id', activeTenantId)
        .order('data', { ascending: false })
        .order('created_at', { ascending: false })
        .limit(500);
      q = applyFarmFilter(q);
      const { data, error } = await q;
      if (error) {
        throw error;
      }
      return (data || []) as Apontamento[];
    },
    enabled: habilitado,
  });

  const { data: rateio = [] } = useQuery({
    queryKey: ['frota_rateio', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      let q = supabase.from('vw_frota_rateio').select('*').eq('tenant_id', activeTenantId);
      q = applyFarmFilter(q);
      const { data, error } = await q;
      if (error) {
        throw error;
      }
      return (data || []) as RateioLinha[];
    },
    enabled: habilitado,
  });

  const { data: opcoes } = useQuery({
    queryKey: ['frota_apontamento_opcoes', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      let m = supabase
        .from('maquinas')
        .select('id, nome, tipo_medidor, status')
        .eq('tenant_id', activeTenantId)
        .neq('status', 'inactive')
        .order('nome');
      m = applyFarmFilter(m);
      let p = supabase
        .from('pastos')
        .select('id, nome')
        .eq('tenant_id', activeTenantId)
        .is('deleted_at', null)
        .order('nome');
      p = applyFarmFilter(p);
      let l = supabase
        .from('lotes')
        .select('id, nome, status')
        .eq('tenant_id', activeTenantId)
        .order('nome');
      l = applyFarmFilter(l);
      const [mr, pr, lr] = await Promise.all([m, p, l]);
      return {
        maquinas: mr.data || [],
        pastos: pr.data || [],
        lotes: (lr.data || []).filter(
          (x: any) => String(x.status || '').toUpperCase() !== 'ENCERRADO'
        ),
      };
    },
    enabled: habilitado,
  });

  const invalidar = () => {
    queryClient.invalidateQueries({ queryKey: ['frota_apontamentos'] });
    queryClient.invalidateQueries({ queryKey: ['frota_rateio'] });
  };

  const saveMutation = useMutation({
    mutationFn: async (d: DadosApontamento) => {
      const campos = {
        data: d.data,
        uso: d.uso,
        atividade: d.atividade.trim(),
        pasto_id: d.pasto_id,
        lote_id: d.lote_id,
        operador: d.operador?.trim() || null,
        observacao: d.observacao?.trim() || null,
      };
      const { error } = d.id
        ? await supabase
            .from('frota_apontamentos')
            .update(campos)
            .eq('id', d.id)
            .eq('tenant_id', activeTenantId)
        : await supabase.from('frota_apontamentos').insert([
            {
              ...campos,
              maquina_id: d.maquina_id,
              tenant_id: activeTenantId,
              ...(d.custo_unitario !== undefined && d.custo_unitario !== null
                ? { custo_unitario: d.custo_unitario }
                : {}),
            },
          ]);
      if (error) {
        throw error;
      }
    },
    onSuccess: (_r, d) => {
      invalidar();
      toast.success(d.id ? 'Apontamento atualizado.' : 'Uso da máquina apontado.');
    },
    onError: (err: any) =>
      toast.error(`Não foi possível salvar o apontamento: ${mensagemErro(err)}`),
  });

  const deleteMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('frota_apontamentos')
        .delete()
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      invalidar();
      toast.success('Apontamento excluído.');
    },
    onError: (err: any) =>
      toast.error(`Não foi possível excluir o apontamento: ${mensagemErro(err)}`),
  });

  return {
    apontamentos,
    rateio,
    opcoes: opcoes || { maquinas: [], pastos: [], lotes: [] },
    loading,
    saveEntry: saveMutation.mutate,
    isSaving: saveMutation.isPending,
    deleteEntry: deleteMutation.mutate,
  };
};
