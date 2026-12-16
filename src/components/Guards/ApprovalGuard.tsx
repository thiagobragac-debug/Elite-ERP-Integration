import React from 'react';
import { Navigate } from 'react-router-dom';
import { useAuth } from '../../contexts/AuthContext';
import { useTenantCore } from '../../contexts/TenantContext';
import { usePermissions } from '../../hooks/usePermissions';
import { podeAprovarAlgo } from '../../utils/alcadaAcesso';
import { planoTemModulo } from '../../utils/planModules';
import { planoSemRestricao } from '../../utils/menuAcesso';

/**
 * Central de Aprovações: abre para quem tem a ação "aprovar" em algum módulo (financeiro, compras,
 * vendas) ou configura a empresa. Antes ficava sob a Administração e o gerente que só aprova não entrava.
 * Quem decide o quê continua sendo o servidor.
 */
export const ApprovalGuard: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const { isAuthenticated } = useAuth();
  const { loading, tenant } = useTenantCore();
  const { can } = usePermissions();

  if (!isAuthenticated) {
    return <Navigate to="/login" replace />;
  }
  if (loading) {
    return null;
  }
  if (!podeAprovarAlgo(can)) {
    return <Navigate to="/painel" replace />;
  }
  // Mesma checagem de plano que o PermissionGuard faz para o módulo Administração.
  const planModules = tenant?.plan_details?.modules;
  if (
    tenant &&
    !planoSemRestricao(tenant) &&
    Array.isArray(planModules) &&
    !planoTemModulo(planModules, 'Administração')
  ) {
    return <Navigate to="/painel" replace />;
  }
  return <>{children}</>;
};
