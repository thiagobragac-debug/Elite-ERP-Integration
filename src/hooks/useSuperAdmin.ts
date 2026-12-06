import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { useAuth } from '../contexts/AuthContext';

interface UseSuperAdminReturn {
  isSuperAdmin: boolean | null;
  loading: boolean;
}

const isAdminRole = (role?: string | null): boolean => {
  const r = role?.toLowerCase();
  return r === 'superadmin' || r === 'saas_admin';
};

/**
 * Hook que verifica se o usuário atual é super admin consultando a tabela `profiles`.
 * Retorna { isSuperAdmin, loading }.
 *
 * Usa React Query para que as várias telas/guards que chamam o hook compartilhem UMA
 * única consulta (antes cada chamada disparava a sua própria ida ao banco a cada montagem).
 */
export function useSuperAdmin(): UseSuperAdminReturn {
  const { user, loading: authLoading } = useAuth();

  const { data, isLoading } = useQuery<boolean>({
    queryKey: ['is-super-admin', user?.id],
    enabled: !authLoading && !!user,
    staleTime: 5 * 60 * 1000,
    queryFn: async () => {
      try {
        const { data: row, error } = await supabase
          .from('profiles')
          .select('role')
          .eq('id', user!.id)
          .single();
        if (error) {
          throw error;
        }
        return isAdminRole(row?.role);
      } catch {
        // Fallback para role local do contexto
        return isAdminRole((user as any)?.role);
      }
    },
  });

  if (authLoading) {
    return { isSuperAdmin: null, loading: true };
  }
  if (!user) {
    return { isSuperAdmin: false, loading: false };
  }
  return { isSuperAdmin: data ?? null, loading: isLoading };
}
