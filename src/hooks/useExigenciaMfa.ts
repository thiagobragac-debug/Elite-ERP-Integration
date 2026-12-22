import { useCallback, useEffect, useState } from 'react';
import { supabase } from '../lib/supabase';
import { useAuth } from '../contexts/AuthContext';
import { useTenant } from '../contexts/TenantContext';
import { lerSessaoGuardada, semRede } from '../lib/contaOffline';
import { decidirMfa, type DecisaoMfa, type NivelAal } from '../utils/acessoMfa';

interface Estado {
  atual: NivelAal;
  proximo: NivelAal;
  organizacaoExige: boolean;
  /** Para qual papel/organização esta leitura vale (evita decidir com dado velho). */
  chave: string;
}

/**
 * O que a verificação em duas etapas pede nesta sessão (ver `decidirMfa`).
 * `decisao` é null enquanto a consulta não termina. `recarregar` relê a conta (use depois de
 * ativar, desativar ou recuperar o acesso).
 */
export const useExigenciaMfa = () => {
  const { isAuthenticated, aal } = useAuth();
  const { userProfile } = useTenant();
  const [estado, setEstado] = useState<Estado | null>(null);

  const papel = userProfile?.role;
  const tenantId = userProfile?.tenant_id;

  const recarregar = useCallback(async () => {
    if (!isAuthenticated) {
      setEstado(null);
      return;
    }
    let atual: NivelAal = null;
    let proximo: NivelAal = null;
    // sem rede o cliente passaria ~30 s tentando renovar o token: decide pela sessão do aparelho
    const guardada = semRede() ? lerSessaoGuardada() : null;
    try {
      const { data } = guardada
        ? { data: { currentLevel: guardada.aal, nextLevel: guardada.proximoAal } }
        : await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
      atual = (data?.currentLevel as NivelAal) ?? null;
      proximo = (data?.nextLevel as NivelAal) ?? null;
    } catch {
      // sem resposta: decide só pelo que o contexto já sabe
    }
    let organizacaoExige = false;
    const eAdmin = ['ADMIN', 'ADMINISTRADOR'].includes(String(papel ?? '').toUpperCase());
    if (eAdmin && proximo !== 'aal2' && tenantId && !guardada) {
      const { data } = await supabase
        .from('tenant_security_settings')
        .select('mfa_required')
        .eq('tenant_id', tenantId)
        .maybeSingle();
      organizacaoExige = data?.mfa_required === true;
    }
    setEstado({
      atual: atual ?? (aal as NivelAal),
      proximo: proximo ?? atual,
      organizacaoExige,
      chave: `${papel}|${tenantId}`,
    });
  }, [isAuthenticated, aal, papel, tenantId]);

  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect -- leitura do nível de MFA da sessão
    void recarregar();
  }, [recarregar]);

  const valido = estado !== null && estado.chave === `${papel}|${tenantId}`;
  const decisao: DecisaoMfa | null =
    valido && estado
      ? decidirMfa({
          papel,
          nivelAtual: estado.atual,
          proximoNivel: estado.proximo,
          organizacaoExigeMfa: estado.organizacaoExige,
        })
      : null;

  return {
    decisao,
    papel,
    tenantId,
    organizacaoExige: estado?.organizacaoExige ?? false,
    temFator: estado?.proximo === 'aal2',
    nivelAtual: estado?.atual ?? null,
    recarregar,
  };
};
