import { useEffect } from 'react';
import { useSuperAdmin } from './useSuperAdmin';
import { useVariasOrganizacoes } from './useVariasOrganizacoes';

/**
 * As verificações de acesso rodavam em fila (perfil, conta, organizações, dono do sistema, arquivo da tela),
 * cada uma esperando a resposta da anterior. As que só dependem de quem entrou saem aqui, junto com o
 * perfil; os guardas continuam decidindo e aproveitam a mesma resposta.
 */
export function useAdiantarEntrada(uid: string | undefined): void {
  useSuperAdmin();
  useVariasOrganizacoes(uid);
  useEffect(() => {
    if (uid && window.location.pathname === '/painel') {
      void import('../pages/Dashboard/ExecutiveDashboard').catch(() => undefined);
    }
  }, [uid]);
}
