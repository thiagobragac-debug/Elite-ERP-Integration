import { concordar } from '../../../lib/concordar';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { useEnvioUnico } from '../../../hooks/useEnvioUnico';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { novoId } from '../utils/filaOffline';
import { enviarApontamento, filaApontamentosOffline } from '../utils/filasFrota';
import { motivoDaLeitura } from '../utils/leituraMedidor';
import { listaComCache } from '../../../lib/listaComCache';
import { listasFrotaCampo } from '../../../lib/listasFrotaCampo';
import { useFilaPendencias } from './useFilaPendencias';

export interface Apontamento {
  id: string;
  maquina_id: string;
  data: string;
  uso: number;
  atividade: string;
  pasto_id: string | null;
  lote_id: string | null;
  implemento_id?: string | null;
  medidor_inicial?: number | null;
  medidor_final?: number | null;
  operador: string | null;
  observacao: string | null;
  custo_unitario: number | null;
  custo_total: number | null;
  /** mão de obra gravada no lançamento (horas × R$/hora do operador) */
  custo_operador?: number | null;
  /** em máquina de km, as horas do motorista; em máquina de hora, vazio = as horas da máquina */
  horas_operador?: number | null;
  custo_origem?: 'MEDIDO' | 'REFERENCIA' | 'MANUAL' | null;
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
  implemento_id?: string | null;
  /** horímetro/hodômetro no início e no fim; com os dois, o uso é a diferença (calculada no servidor) */
  medidor_inicial?: number | null;
  medidor_final?: number | null;
  operador: string | null;
  observacao: string | null;
  /** só em máquina de km: horas do motorista, para somar a mão de obra */
  horas_operador?: number | null;
  /** só no lançamento: informado à mão quando a máquina ainda não tem custo calculado */
  custo_unitario?: number | null;
}

/** Conciliação do mês por máquina (visão vw_frota_conciliacao_mensal). */
export interface ConciliacaoLinha {
  maquina_id: string;
  maquina_nome: string;
  usa_km: boolean;
  mes: string;
  uso_medido: number;
  uso_apontado: number;
  nao_apontado: number;
  nao_apontado_pct: number | null;
  custo_combustivel: number;
  custo_manutencao: number;
  custo_depreciacao: number;
  custo_real: number;
  custo_distribuido: number;
  diferenca: number;
  sem_dono: boolean;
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

export interface ResultadoRecalculo {
  atualizados: number;
  mes_fechado: number;
  sem_base: number;
  recusados: number;
}

/** Diz o que foi completado e, principalmente, o que ficou de fora e por quê. */
export const textoRecalculo = (r: ResultadoRecalculo): string => {
  const partes = [
    r.atualizados > 0
      ? concordar(`Custo preenchido em ${r.atualizados} apontamento(s).`)
      : 'Nenhum apontamento mudou.',
  ];
  if (r.sem_base > 0) {
    partes.push(
      `Sem custo ainda: ${r.sem_base}. A máquina não tem custo medido nem custo de referência no cadastro.`
    );
  }
  if (r.mes_fechado > 0) {
    partes.push(`De mês fechado, que não muda: ${r.mes_fechado}.`);
  }
  if (r.recusados > 0) {
    partes.push(`Recusados: ${r.recusados}. Abra e salve cada um para ver o motivo.`);
  }
  return partes.join(' ');
};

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

  const { data: conciliacao = [] } = useQuery({
    queryKey: ['frota_conciliacao', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      let q = supabase
        .from('vw_frota_conciliacao_mensal')
        .select('*')
        .eq('tenant_id', activeTenantId)
        .order('mes', { ascending: false });
      q = applyFarmFilter(q);
      const { data, error } = await q;
      if (error) {
        throw error;
      }
      return (data || []) as ConciliacaoLinha[];
    },
    enabled: habilitado,
  });

  const { data: opcoes } = useQuery({
    queryKey: ['frota_apontamento_opcoes', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      // cópia no aparelho: sem lote e pasto na lista, o trato não podia ser apontado sem sinal
      const escopo = isGlobalMode ? 'global' : activeFarmId;
      const ler = async (lista: 'maquinas' | 'pastos' | 'lotes') =>
        (
          await listaComCache<any>(
            listasFrotaCampo[lista].chave(activeTenantId, escopo),
            () => listasFrotaCampo[lista].buscar(activeTenantId, applyFarmFilter) as never
          )
        ).data || [];
      const [maquinas, pastos, lotes] = await Promise.all([
        ler('maquinas'),
        ler('pastos'),
        ler('lotes'),
      ]);
      return {
        maquinas,
        pastos,
        lotes: lotes.filter((x: any) => String(x.status || '').toUpperCase() !== 'ENCERRADO'),
      };
    },
    enabled: habilitado,
  });

  const invalidar = () => {
    queryClient.invalidateQueries({ queryKey: ['frota_apontamentos'] });
    queryClient.invalidateQueries({ queryKey: ['frota_rateio'] });
    queryClient.invalidateQueries({ queryKey: ['frota_conciliacao'] });
    queryClient.invalidateQueries({ queryKey: ['frota_apontamento_opcoes'] });
    queryClient.invalidateQueries({ queryKey: ['machine_costs'] });
  };

  const fila = useFilaPendencias({
    fila: filaApontamentosOffline,
    tenantId: activeTenantId,
    rotulo: 'apontamentos',
    enviar: enviarApontamento,
    aoEntregar: () => {
      queryClient.invalidateQueries({ queryKey: ['frota_apontamentos'] });
      queryClient.invalidateQueries({ queryKey: ['frota_rateio'] });
      queryClient.invalidateQueries({ queryKey: ['frota_conciliacao'] });
    },
  });

  const motivo = (d: DadosApontamento) =>
    motivoDaLeitura({
      maquinaId: d.maquina_id,
      data: d.data,
      leitura: d.medidor_final,
      uso: d.uso,
      registroId: d.id,
      maquina: opcoes?.maquinas.find((m) => m.id === d.maquina_id),
    });

  // `isPending` só muda depois do clique: o toque duplo gravava dois apontamentos
  const { enviar } = useEnvioUnico();
  const saveMutation = useMutation({
    mutationFn: async (d: DadosApontamento) => {
      const leituraMotivo = await motivo(d);
      const campos = {
        ...(leituraMotivo ? { leitura_motivo: leituraMotivo } : {}),
        data: d.data,
        uso: d.uso,
        atividade: d.atividade.trim(),
        pasto_id: d.pasto_id,
        lote_id: d.lote_id,
        implemento_id: d.implemento_id || null,
        medidor_inicial: d.medidor_inicial ?? null,
        medidor_final: d.medidor_final ?? null,
        operador: d.operador?.trim() || null,
        observacao: d.observacao?.trim() || null,
        ...(d.horas_operador !== undefined ? { horas_operador: d.horas_operador } : {}),
      };
      if (d.id) {
        const { error } = await supabase
          .from('frota_apontamentos')
          .update(campos)
          .eq('id', d.id)
          .eq('tenant_id', activeTenantId);
        if (error) {
          throw error;
        }
        return 'enviado' as const;
      }
      return fila.salvar({
        ...campos,
        id: novoId(),
        maquina_id: d.maquina_id,
        tenant_id: activeTenantId,
        ...(d.custo_unitario !== undefined && d.custo_unitario !== null
          ? { custo_unitario: d.custo_unitario }
          : {}),
      });
    },
    onSuccess: (r, d) => {
      invalidar();
      if (r === 'guardado') {
        toast(
          'Sem conexão: apontamento guardado no aparelho. Será enviado quando o sinal voltar.',
          { icon: '📶', duration: 6000 }
        );
        return;
      }
      if (r === 'aguardando') {
        return;
      }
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

  const recalcularMutation = useMutation({
    mutationFn: async () => {
      const { data, error } = await supabase.rpc(
        'frota_recalcular_sem_custo' as never,
        { p_fazenda: isGlobalMode ? null : activeFarmId } as never
      );
      if (error) {
        throw error;
      }
      return data as unknown as ResultadoRecalculo;
    },
    onSuccess: (r) => {
      invalidar();
      const texto = textoRecalculo(r);
      if (r.atualizados > 0) {
        toast.success(texto, { duration: 8000 });
      } else {
        toast(texto, { duration: 8000 });
      }
    },
    onError: (err: any) =>
      toast.error(`Não foi possível recalcular os apontamentos: ${mensagemErro(err)}`),
  });

  return {
    recalcularSemCusto: () => recalcularMutation.mutate(),
    recalculando: recalcularMutation.isPending,
    apontamentos,
    rateio,
    conciliacao,
    opcoes: opcoes || { maquinas: [], pastos: [], lotes: [] },
    loading,
    fila,
    /** Corrige um apontamento guardado (recusado) e reenvia com o mesmo id. */
    corrigirGuardado: async (id: string, d: DadosApontamento & { maquina_id: string }) => {
      const leituraMotivo = await motivo(d);
      return fila.salvar({
        ...(leituraMotivo ? { leitura_motivo: leituraMotivo } : {}),
        data: d.data,
        uso: d.uso,
        atividade: d.atividade.trim(),
        pasto_id: d.pasto_id,
        lote_id: d.lote_id,
        implemento_id: d.implemento_id || null,
        medidor_inicial: d.medidor_inicial ?? null,
        medidor_final: d.medidor_final ?? null,
        operador: d.operador?.trim() || null,
        observacao: d.observacao?.trim() || null,
        ...(d.horas_operador !== undefined ? { horas_operador: d.horas_operador } : {}),
        id,
        maquina_id: d.maquina_id,
        tenant_id: activeTenantId,
        ...(d.custo_unitario != null ? { custo_unitario: d.custo_unitario } : {}),
      });
    },
    /** O erro já é mostrado pela gravação; aqui só não pode escapar. */
    saveEntry: (d: DadosApontamento, opcoesDoEnvio?: { onSuccess?: () => void }) =>
      void enviar('apontamento', () =>
        saveMutation.mutateAsync(d, opcoesDoEnvio).catch(() => undefined)
      ),
    isSaving: saveMutation.isPending,
    deleteEntry: deleteMutation.mutate,
  };
};
