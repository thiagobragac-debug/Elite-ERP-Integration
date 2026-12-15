import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { useTenant } from '../contexts/TenantContext';
import type { PrecoPraca } from '../lib/precoPraca';

export interface FonteMercado {
  coletaAtiva: boolean;
  rotulo: string;
  /** Nome curto para frases e rótulos de tela: "CEPEA" ou "cotação do cliente" (PCT-36). */
  rotuloCurto: string;
}
const FONTE_PADRAO: FonteMercado = {
  coletaAtiva: true,
  rotulo: 'CEPEA/ESALQ-USP',
  rotuloCurto: 'CEPEA',
};

/** Fonte das cotações: coleta automática ligada ou só os preços do cliente (MER-01). */
export function useFonteMercado(): FonteMercado {
  const { data } = useQuery({
    queryKey: ['market', 'fonte'],
    staleTime: 10 * 60 * 1000,
    queryFn: async (): Promise<FonteMercado> => {
      const { data: d, error } = await supabase.rpc('mercado_fonte_atual');
      if (error || !d) {
        return FONTE_PADRAO;
      }
      const coletaAtiva = d.coleta_ativa !== false;
      return {
        coletaAtiva,
        rotulo: d.rotulo || FONTE_PADRAO.rotulo,
        rotuloCurto: coletaAtiva ? 'CEPEA' : 'cotação do cliente',
      };
    },
  });
  return data ?? FONTE_PADRAO;
}

export interface UltimaColeta {
  executed_at: string | null;
  status: string | null;
  indicators_ok: number | null;
  indicators_failed: number | null;
  dia_util_esperado: string | null;
  datas: Record<string, string | null> | null;
  coleta_ativa: boolean;
}

/** Última execução da coleta, o dia que já deveria estar no ar e a data mais recente de cada indicador. */
export function useUltimaColeta() {
  return useQuery({
    queryKey: ['market', 'ultima_coleta'],
    staleTime: 5 * 60 * 1000,
    queryFn: async (): Promise<UltimaColeta | null> => {
      // A tabela de logs não é legível pelo app; a função devolve só o resumo.
      const { data, error } = await supabase.rpc('market_ultima_coleta');
      return error || !data?.length ? null : (data[0] as UltimaColeta);
    },
  });
}

/** Preço do boi gordo na praça da fazenda ativa, com a origem (MER-02). */
export function usePrecoPraca() {
  const { activeTenantId, activeFarmId, isGlobalMode } = useTenant();
  const fazenda = isGlobalMode ? null : activeFarmId;
  return useQuery({
    queryKey: ['market', 'preco_praca', activeTenantId, fazenda],
    enabled: !!activeTenantId && (isGlobalMode || !!activeFarmId),
    staleTime: 10 * 60 * 1000,
    retry: 1,
    queryFn: async (): Promise<PrecoPraca> => {
      const { data, error } = await supabase.rpc('fn_preco_boi_praca', {
        p_tenant_id: activeTenantId,
        p_fazenda_id: fazenda,
      });
      if (error) {
        throw error;
      }
      return data as PrecoPraca;
    },
  });
}
