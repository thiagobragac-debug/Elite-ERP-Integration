import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { supabase } from '../../lib/supabase';
import { buscarAcompanhamento } from '../../lib/harasControle';
import type {
  AchadosDoControle,
  EguaPrenhe,
  EmbrioesDoHaras,
  SemenDoHaras,
} from '../../utils/haras';

/** Tudo da reprodução do Haras começa por 'haras': quem grava manda reler de uma vez. */
export const CHAVE_DO_HARAS = 'haras';

/** O que muda no resto do sistema quando a reprodução muda: listas, ficha e números. */
export const useRelerReproducao = () => {
  const queryClient = useQueryClient();
  return () =>
    [
      CHAVE_DO_HARAS,
      'animal',
      'animal_ficha_reprodutiva',
      'animal_costs',
      'animal_custo_motor',
      'animal_timeline',
      'report',
      'estacao_monta_fatos',
    ].forEach((k) => void queryClient.invalidateQueries({ queryKey: [k] }));
};

export interface MesDaEstacao {
  /** "2026-12" */
  mes: string;
  cobertas: number;
  ciclos: number;
  prenhes: number;
  prenhezes: number;
}
export type ResumoDaEstacao = Omit<MesDaEstacao, 'mes'> & { inicio: string; serie: MesDaEstacao[] };

export const useAcompanhamento = (ligado = true) => {
  const { activeTenantId, activeFarmId } = useFarmFilter();
  return useQuery({
    queryKey: [CHAVE_DO_HARAS, 'acompanhamento', activeTenantId, activeFarmId],
    enabled: ligado && !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await buscarAcompanhamento(activeFarmId || null);
      if (error) {
        throw error;
      }
      return data?.[0] ?? { eguas: [], garanhoes: [] };
    },
  });
};

export const usePrenhezes = (ligado = true) => {
  const { activeTenantId, activeFarmId } = useFarmFilter();
  return useQuery({
    queryKey: [CHAVE_DO_HARAS, 'prenhezes', activeTenantId, activeFarmId],
    enabled: ligado && !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('haras_prenhezes', {
        p_fazenda: activeFarmId || null,
      });
      if (error) {
        throw error;
      }
      return (data ?? []) as unknown as EguaPrenhe[];
    },
  });
};

export const useResumoDaEstacao = (ligado = true) => {
  const { activeTenantId, activeFarmId } = useFarmFilter();
  return useQuery({
    queryKey: [CHAVE_DO_HARAS, 'estacao', activeTenantId, activeFarmId],
    enabled: ligado && !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('haras_reproducao_resumo', {
        p_fazenda: activeFarmId || null,
      });
      if (error) {
        throw error;
      }
      return data as unknown as ResumoDaEstacao;
    },
  });
};

export const useEmbrioes = (ligado = true) => {
  const { activeTenantId, activeFarmId } = useFarmFilter();
  return useQuery({
    queryKey: [CHAVE_DO_HARAS, 'embrioes', activeTenantId, activeFarmId],
    enabled: ligado && !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('haras_embrioes', {
        p_fazenda: activeFarmId || null,
      });
      if (error) {
        throw error;
      }
      return data as unknown as EmbrioesDoHaras;
    },
  });
};

export const useSemen = (ligado = true) => {
  const { activeTenantId, activeFarmId } = useFarmFilter();
  return useQuery({
    queryKey: [CHAVE_DO_HARAS, 'semen', activeTenantId, activeFarmId],
    enabled: ligado && !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('haras_semen', {
        p_fazenda: activeFarmId || null,
      });
      if (error) {
        throw error;
      }
      return (data ?? []) as unknown as SemenDoHaras[];
    },
  });
};

export interface ControleGravado extends AchadosDoControle {
  id: string;
  data: string;
  garanhao_nome: string | null;
  observacao: string | null;
  evento_id: string | null;
}

export const useControlesDaEgua = (animalId: string, ligado: boolean) => {
  const { activeTenantId } = useFarmFilter();
  return useQuery({
    queryKey: [CHAVE_DO_HARAS, 'controles', activeTenantId, animalId],
    enabled: ligado && !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('eguas_controles')
        .select('id, data, foliculo_mm, edema, ovulou, feito, garanhao_nome, observacao, evento_id')
        .eq('animal_id', animalId)
        .is('deleted_at', null)
        .order('data', { ascending: false })
        .order('created_at', { ascending: false })
        .limit(200);
      if (error) {
        throw error;
      }
      return (data ?? []) as unknown as ControleGravado[];
    },
  });
};
