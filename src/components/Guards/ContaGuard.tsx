import React, { useEffect, useState } from 'react';
import { Navigate, useLocation } from 'react-router-dom';
import { supabase } from '../../lib/supabase';
import { useAuth } from '../../contexts/AuthContext';
import { useTenant } from '../../contexts/TenantContext';
import { useSecurityEnforcer } from '../../hooks/useSecurityEnforcer';

// Fica dentro do MFAGuard, em volta do app do cliente. Faz duas coisas:
//  1. aplica a política de segurança da organização (inatividade, manutenção, sessão única);
//  2. se a mesma pessoa pertence a mais de uma organização, pede para escolher qual abrir a cada
//     novo acesso (ADM-05).

export const CHAVE_ORGANIZACAO_ESCOLHIDA = 'tauze_org_escolhida';

const AvisoInatividade: React.FC<{ segundos: number; onContinuar: () => void }> = ({
  segundos,
  onContinuar,
}) => (
  <div
    role="alertdialog"
    aria-modal="true"
    aria-labelledby="aviso-inatividade-titulo"
    style={{
      position: 'fixed',
      inset: 0,
      background: 'rgba(15,23,42,.6)',
      zIndex: 10000,
      display: 'grid',
      placeItems: 'center',
      padding: 16,
    }}
  >
    <div
      style={{
        background: '#fff',
        color: '#0f172a',
        borderRadius: 16,
        padding: 24,
        maxWidth: 360,
        width: '100%',
        display: 'grid',
        gap: 12,
        textAlign: 'center',
      }}
    >
      <h2 id="aviso-inatividade-titulo" style={{ margin: 0, fontSize: 18 }}>
        Você ainda está aí?
      </h2>
      <p style={{ margin: 0, color: '#475569', fontSize: 14 }}>
        Por segurança, você será desconectado por inatividade em <strong>{segundos} s</strong>.
      </p>
      <button
        type="button"
        onClick={onContinuar}
        autoFocus
        style={{
          padding: '12px 16px',
          borderRadius: 12,
          border: 'none',
          background: '#16a34a',
          color: '#fff',
          fontWeight: 800,
          cursor: 'pointer',
        }}
      >
        Continuar conectado
      </button>
    </div>
  </div>
);

export const ContaGuard: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const { user } = useAuth();
  const { userProfile } = useTenant();
  const location = useLocation();
  const { segundosParaSair, continuarSessao } = useSecurityEnforcer();
  // O resultado fica preso ao usuário que o gerou: ao trocar de conta sem recarregar, não vale o do anterior.
  const [leitura, setLeitura] = useState<{ uid: string; varias: boolean } | null>(null);
  const varias = leitura && leitura.uid === user?.id ? leitura.varias : null;

  const papel = String(userProfile?.role ?? '').toUpperCase();
  const eDonoSaas = papel === 'SAAS_ADMIN';

  useEffect(() => {
    if (!user || !userProfile) {
      return;
    }
    if (eDonoSaas) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- dono do SaaS não escolhe organização
      setLeitura({ uid: user.id, varias: false });
      return;
    }
    let vivo = true;
    void supabase.rpc('minhas_organizacoes').then(({ data }) => {
      if (vivo) {
        setLeitura({ uid: user.id, varias: Array.isArray(data) && data.length > 1 });
      }
    });
    return () => {
      vivo = false;
    };
  }, [user, userProfile, eDonoSaas]);

  if (varias === null && user && userProfile && !eDonoSaas) {
    return null;
  }

  const jaEscolheu = !!user && sessionStorage.getItem(CHAVE_ORGANIZACAO_ESCOLHIDA) === user.id;
  if (varias && !jaEscolheu && location.pathname !== '/escolher-organizacao') {
    return <Navigate to="/escolher-organizacao" replace />;
  }

  return (
    <>
      {children}
      {segundosParaSair !== null && (
        <AvisoInatividade segundos={segundosParaSair} onContinuar={continuarSessao} />
      )}
    </>
  );
};
