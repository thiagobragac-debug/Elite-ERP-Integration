import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { useFarmFilter } from './useFarmFilter';
import {
  resolverParametrosPecuaria,
  diasGestacaoPorRaca,
  type ParametrosPecuaria,
} from '../constants/livestock';

/**
 * Busca os parâmetros zootécnicos do tenant, no MESMO lugar em que a aba
 * Configurações > Bovinocultura os salva: fazendas.configuracoes.pecuaria da
 * primeira fazenda do tenant (ordenada por created_at, p/ ser determinística).
 */
export async function fetchParametrosPecuaria(tenantId: string): Promise<ParametrosPecuaria> {
  const { data } = await supabase
    .from('fazendas')
    .select('configuracoes')
    .eq('tenant_id', tenantId)
    .order('created_at', { ascending: true })
    .limit(1)
    .maybeSingle();
  return resolverParametrosPecuaria((data?.configuracoes as any)?.pecuaria);
}

/** Parâmetros efetivos (padrão do sistema + o que o usuário configurou). */
export function useParametrosPecuaria() {
  const { activeTenantId } = useFarmFilter();

  const { data } = useQuery({
    queryKey: ['parametros_pecuaria', activeTenantId],
    queryFn: () => fetchParametrosPecuaria(activeTenantId as string),
    enabled: !!activeTenantId,
    staleTime: 60_000,
  });

  const parametros = data ?? resolverParametrosPecuaria(null);

  return {
    ...parametros,
    /** Dias de gestação para a raça informada, respeitando os ajustes da fazenda. */
    diasGestacao: (raca?: string | null) => diasGestacaoPorRaca(raca, parametros.gestacaoPorRaca),
  };
}
