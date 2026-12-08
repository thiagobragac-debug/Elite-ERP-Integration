import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { useFarmFilter } from './useFarmFilter';

/**
 * Aviso da Frota para a barra lateral: serviços do plano preventivo VENCIDOS (de máquinas em uso
 * e itens não pausados). Lê a visão vw_frota_plano_preventivo; sem a visão (banco sem a migration
 * do plano) devolve zero em vez de quebrar a barra.
 */
export const useFrotaAlerts = (enabled = true) => {
  const { activeTenantId, activeFarmId, applyFarmFilter } = useFarmFilter();

  const { data } = useQuery<number>({
    queryKey: ['frota-alerts', activeTenantId, activeFarmId],
    queryFn: async () => {
      let q = supabase
        .from('vw_frota_plano_preventivo')
        .select('id', { count: 'exact', head: true })
        .eq('tenant_id', activeTenantId)
        .eq('ativo', true)
        .neq('maquina_status', 'inactive')
        .eq('situacao', 'VENCIDA');
      q = applyFarmFilter(q);
      const { count, error } = await q;
      return error ? 0 : count || 0;
    },
    enabled: !!activeTenantId && enabled,
    staleTime: 5 * 60 * 1000,
    refetchInterval: 5 * 60 * 1000,
  });

  return { preventivasVencidas: data || 0 };
};
