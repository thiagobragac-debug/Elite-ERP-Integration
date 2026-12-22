import React, { useEffect, useState } from 'react';
import { Link, Navigate, useLocation } from 'react-router-dom';
import { supabase } from '../../lib/supabase';
import { useAuth } from '../../contexts/AuthContext';
import { useTenant } from '../../contexts/TenantContext';
import { useSecurityEnforcer } from '../../hooks/useSecurityEnforcer';
import { useExigenciaMfa } from '../../hooks/useExigenciaMfa';
import { semRede } from '../../lib/contaOffline';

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

const CHAVE_AVISO_CODIGOS = 'tauze_aviso_codigos_dispensado';

// Quem ativou a verificação antes dos códigos de recuperação existirem não tem como entrar se perder o
// celular. Este aviso leva a Meu Perfil até gerar os códigos (pode ser dispensado na sessão).
const AvisoCodigosRecuperacao: React.FC = () => {
  const { temFator, nivelAtual } = useExigenciaMfa();
  const location = useLocation();
  const [restantes, setRestantes] = useState<number | null>(null);
  const [dispensado, setDispensado] = useState(
    () => sessionStorage.getItem(CHAVE_AVISO_CODIGOS) === '1'
  );

  useEffect(() => {
    if (!temFator || nivelAtual !== 'aal2') {
      return;
    }
    let vivo = true;
    void supabase.rpc('mfa_codigos_restantes').then(({ data }) => {
      if (vivo) {
        setRestantes(typeof data === 'number' ? data : null);
      }
    });
    return () => {
      vivo = false;
    };
  }, [temFator, nivelAtual, location.pathname]);

  if (!temFator || restantes !== 0 || dispensado || location.pathname === '/admin/perfil') {
    return null;
  }
  return (
    <div
      role="status"
      style={{
        position: 'fixed',
        bottom: 16,
        left: '50%',
        transform: 'translateX(-50%)',
        zIndex: 9000,
        background: '#fffbeb',
        color: '#78350f',
        border: '1px solid #f59e0b',
        borderRadius: 12,
        padding: '10px 14px',
        display: 'flex',
        gap: 12,
        alignItems: 'center',
        fontSize: 13,
        boxShadow: '0 8px 24px rgba(0,0,0,.2)',
        maxWidth: 'min(440px, calc(100vw - 32px))',
        // só o link e o botão recebem clique: o resto do aviso não tampa os botões da página por baixo
        pointerEvents: 'none',
      }}
    >
      <span>
        Você não tem códigos de recuperação. Sem eles, perder o celular pode travar o seu acesso.
      </span>
      <Link to="/admin/perfil" style={{ fontWeight: 800, color: '#92400e', pointerEvents: 'auto' }}>
        Gerar agora
      </Link>
      <button
        type="button"
        aria-label="Dispensar aviso"
        onClick={() => {
          sessionStorage.setItem(CHAVE_AVISO_CODIGOS, '1');
          setDispensado(true);
        }}
        style={{
          background: 'none',
          border: 'none',
          cursor: 'pointer',
          color: 'inherit',
          pointerEvents: 'auto',
        }}
      >
        ✕
      </button>
    </div>
  );
};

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

  // sem rede não há como perguntar quantas organizações a pessoa tem: segue na que já estava
  if (varias === null && user && userProfile && !eDonoSaas && !semRede()) {
    return null;
  }

  const jaEscolheu = !!user && sessionStorage.getItem(CHAVE_ORGANIZACAO_ESCOLHIDA) === user.id;
  if (varias && !jaEscolheu && location.pathname !== '/escolher-organizacao') {
    return <Navigate to="/escolher-organizacao" replace />;
  }

  return (
    <>
      {children}
      <AvisoCodigosRecuperacao />
      {segundosParaSair !== null && (
        <AvisoInatividade segundos={segundosParaSair} onContinuar={continuarSessao} />
      )}
    </>
  );
};
