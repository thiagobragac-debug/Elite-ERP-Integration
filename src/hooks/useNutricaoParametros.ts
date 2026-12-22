import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { useFarmFilter } from './useFarmFilter';
import { resolverLimites, type ExigenciaNutricional } from '../utils/dietaNutricao';

export interface LinhaParametrosNutricao {
  fazenda_id: string | null;
  limites: Record<string, unknown> | null;
  exigencias: ExigenciaNutricional[] | null;
  exigir_motivo_repetido: boolean;
}

/**
 * Parâmetros de nutrição: limites e exigências valem para a empresa (linha sem fazenda); a regra do
 * trato repetido pode ser diferente por fazenda. Sem a tabela no banco (migration não aplicada) ou
 * sem sinal, valem os padrões e nada é exigido.
 */
export function useNutricaoParametros() {
  const { activeTenantId, activeFarmId } = useFarmFilter();
  const consulta = useQuery({
    queryKey: ['nutricao_parametros', activeTenantId],
    enabled: !!activeTenantId,
    staleTime: 60_000,
    retry: false,
    queryFn: async () => {
      const { data, error } = await (supabase as any)
        .from('nutricao_parametros')
        .select('fazenda_id, limites, exigencias, exigir_motivo_repetido')
        .eq('tenant_id', activeTenantId);
      if (error) {
        return { linhas: [] as LinhaParametrosNutricao[], disponivel: false };
      }
      return { linhas: (data ?? []) as LinhaParametrosNutricao[], disponivel: true };
    },
  });
  const linhas = consulta.data?.linhas ?? [];
  const geral = linhas.find((l) => !l.fazenda_id);
  const daFazenda = linhas.find((l) => !!activeFarmId && l.fazenda_id === activeFarmId);
  return {
    disponivel: consulta.data?.disponivel ?? false,
    limites: resolverLimites(geral?.limites),
    exigencias: geral?.exigencias ?? [],
    exigirMotivoRepetido: (daFazenda ?? geral)?.exigir_motivo_repetido ?? false,
  };
}
