import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { useFarmFilter } from './useFarmFilter';
import { resolverParametrosPecuaria, type ParametrosPecuaria } from '../constants/livestock';
import { diasGestacaoPorRaca, regrasDaEspecie, usaMetasDoGado } from '../constants/especies';

/**
 * Busca os parâmetros zootécnicos do tenant, no MESMO lugar em que a aba
 * Configurações > Rebanho os salva: fazendas.configuracoes.pecuaria da
 * primeira fazenda do tenant (ordenada por created_at, p/ ser determinística).
 * `lidos: false` = a leitura falhou e vieram os padrões do sistema: relatório que os usa precisa avisar.
 */
export async function fetchParametrosPecuaria(
  tenantId: string
): Promise<ParametrosPecuaria & { lidos: boolean }> {
  const { data, error } = await supabase
    .from('fazendas')
    .select('configuracoes')
    .eq('tenant_id', tenantId)
    .order('created_at', { ascending: true })
    .order('id', { ascending: true })
    .limit(1)
    .maybeSingle();
  if (error) {
    // Cai nos padrões do sistema (a tela segue funcionando), mas o erro NÃO some em silêncio.
    console.error('[parametros_pecuaria] falha ao ler as configurações da fazenda', error);
  }
  return { ...resolverParametrosPecuaria((data?.configuracoes as any)?.pecuaria), lidos: !error };
}

/** Parâmetros efetivos (padrão do sistema + o que o usuário configurou). */
export function useParametrosPecuaria() {
  const { activeTenantId, especieId } = useFarmFilter();

  const { data } = useQuery({
    queryKey: ['parametros_pecuaria', activeTenantId],
    queryFn: () => fetchParametrosPecuaria(activeTenantId as string),
    enabled: !!activeTenantId,
    staleTime: 60_000,
  });

  const parametros = data ?? resolverParametrosPecuaria(null);

  // os mínimos para cobrir das configurações são do gado; as outras criações usam os da espécie
  const regra = usaMetasDoGado(especieId) ? null : regrasDaEspecie(especieId);

  return {
    ...parametros,
    ...(regra
      ? {
          diasMinimosPosParto: regra.diasMinPosParto,
          idadeMinimaCoberturaMeses: regra.idadeMinCoberturaMeses,
          pesoMinimoCoberturaKg: 0,
        }
      : {}),
    /** Dias de gestação para a raça e a espécie, respeitando os ajustes da fazenda; null = espécie desconhecida. */
    diasGestacao: (raca?: string | null, especieId?: string | null) =>
      diasGestacaoPorRaca(raca, parametros.gestacaoPorRaca, especieId),
  };
}
