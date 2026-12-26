import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { semRede } from '../lib/contaOffline';

/**
 * A pessoa pertence a mais de uma organização? `null` enquanto não se sabe. Falha na consulta não prende
 * ninguém fora do sistema: segue na organização em que já estava.
 */
export function useVariasOrganizacoes(uid: string | undefined): boolean | null {
  const { data } = useQuery<boolean>({
    queryKey: ['varias-organizacoes', uid],
    enabled: !!uid && !semRede(),
    // vale até sair da conta: a escolha é pedida a cada novo acesso, nunca no meio de um lançamento
    staleTime: Infinity,
    queryFn: async () => {
      try {
        const { data: lista } = await supabase.rpc('minhas_organizacoes');
        return Array.isArray(lista) && lista.length > 1;
      } catch {
        return false;
      }
    },
  });
  return data ?? null;
}
