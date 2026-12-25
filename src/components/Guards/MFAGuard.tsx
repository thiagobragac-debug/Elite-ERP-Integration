import React from 'react';
import { Navigate, useLocation } from 'react-router-dom';
import { useAuth } from '../../contexts/AuthContext';
import { useTenant } from '../../contexts/TenantContext';
import { useExigenciaMfa } from '../../hooks/useExigenciaMfa';

// Verificação em duas etapas é escolha do cliente (SAAS-13). Só barra quando:
//  - a conta tem aplicativo cadastrado e a sessão ainda não confirmou o código (desafio);
//  - o dono do SaaS, sempre, ou o administrador de uma organização que ligou "MFA obrigatório"
//    e ainda não cadastrou o aplicativo (cadastro).
// Em todos os casos a tela /mfa-enroll oferece códigos de recuperação e a opção de sair.
export const MFAGuard: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const { isAuthenticated, loading: authLoading } = useAuth();
  const { loading: tenantLoading } = useTenant();
  const { decisao } = useExigenciaMfa();
  const location = useLocation();

  if (authLoading || tenantLoading) {
    return null;
  }

  if (!isAuthenticated) {
    return <Navigate to="/login" state={{ from: location }} replace />;
  }

  if (decisao === null) {
    return null;
  }

  if (decisao !== 'liberar' && location.pathname !== '/mfa-enroll') {
    return <Navigate to="/mfa-enroll" replace />;
  }

  return <>{children}</>;
};
