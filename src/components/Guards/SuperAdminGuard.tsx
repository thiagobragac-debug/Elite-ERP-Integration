import React from 'react';
import { Navigate, useLocation } from 'react-router-dom';
import { useSuperAdmin } from '../../hooks/useSuperAdmin';
import { limparAcessoSuporte } from '../../utils/suporteAcesso';

/**
 * Painel do dono do SaaS: só super admin (papel SAAS_ADMIN). A decisão vem do servidor
 * (`fn_sou_super_admin`); em erro, nega. O dono de uma conta de cliente (ADMIN) não passa.
 */
export const SuperAdminGuard: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const { isSuperAdmin, loading } = useSuperAdmin();
  const location = useLocation();
  const isAuthorized = loading ? null : isSuperAdmin;

  if (isAuthorized === null) {
    return (
      <div
        style={{
          display: 'flex',
          height: '100vh',
          alignItems: 'center',
          justifyContent: 'center',
          background: '#0f172a',
        }}
      >
        <div
          style={{
            display: 'flex',
            flexDirection: 'column',
            alignItems: 'center',
            gap: '16px',
            color: '#38bdf8',
          }}
        >
          <div
            className="spinner"
            style={{
              width: '32px',
              height: '32px',
              border: '3px solid',
              borderTopColor: 'transparent',
              borderRadius: '50%',
              animation: 'spin 1s linear infinite',
            }}
          />
          <span style={{ fontSize: '14px', fontWeight: 600 }}>
            Verificando credenciais de governança...
          </span>
          <style>{`@keyframes spin { 100% { transform: rotate(360deg); } }`}</style>
        </div>
      </div>
    );
  }

  if (!isAuthorized) {
    // If not authorized, redirect to the main app dashboard and clear impersonation if any
    limparAcessoSuporte();
    return <Navigate to="/" state={{ from: location }} replace />;
  }

  return <>{children}</>;
};
