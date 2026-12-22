import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { useAuth } from '../contexts/AuthContext';
import { semRede } from '../lib/contaOffline';

interface UseSuperAdminReturn {
  isSuperAdmin: boolean | null;
  loading: boolean;
}

/**
 * Hook que pergunta ao SERVIDOR se o usuário atual é super admin (`fn_sou_super_admin`, que confere o papel
 * SAAS_ADMIN no banco). Retorna { isSuperAdmin, loading }. Em erro, nega: nunca cai para o papel local.
 *
 * Usa React Query para que as várias telas/guards que chamam o hook compartilhem UMA
 * única consulta (antes cada chamada disparava a sua própria ida ao banco a cada montagem).
 */
export function useSuperAdmin(): UseSuperAdminReturn {
  const { user, loading: authLoading } = useAuth();

  const { data, isLoading, isError } = useQuery<boolean>({
    queryKey: ['is-super-admin', user?.id],
    enabled: !authLoading && !!user && !semRede(),
    staleTime: 5 * 60 * 1000,
    retry: 2,
    queryFn: async () => {
      const { data: ok, error } = await supabase.rpc('fn_sou_super_admin');
      if (error) {
        throw error;
      }
      return ok === true;
    },
  });

  if (authLoading) {
    return { isSuperAdmin: null, loading: true };
  }
  // sem rede o painel do dono não funciona: nega sem esperar o servidor (~30 s com token vencido)
  if (!user || (semRede() && data === undefined)) {
    return { isSuperAdmin: false, loading: false };
  }
  if (isError && data === undefined) {
    return { isSuperAdmin: false, loading: false };
  }
  return { isSuperAdmin: data ?? null, loading: isLoading };
}
