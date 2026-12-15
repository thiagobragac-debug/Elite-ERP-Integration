import React, { useState } from 'react';
import { useLocation } from 'react-router-dom';
import { useTenantCore, useTenantProfile } from '../../contexts/TenantContext';
import { TrialExpiredScreen } from '../../pages/Upgrade/TrialExpiredScreen';
import { rotaLiberadaComTesteVencido } from '../../utils/trial';

export const TrialExpirationGuard: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const { isTrialExpired, loading } = useTenantCore();
  const { userProfile } = useTenantProfile();
  const { pathname } = useLocation();
  // "Só consultar meus dados": vale enquanto a página não é recarregada (o servidor já recusa a escrita).
  const [soConsultando, setSoConsultando] = useState(false);

  if (loading) {
    return null; // O App.tsx já tem um skeleton de loading global
  }

  // O dono do SaaS entra no cliente (sessão de suporte) justamente para atender: sem muro.
  const isSuporte = userProfile?.role === 'SAAS_ADMIN';

  // Teste vencido: muro em todas as rotas, menos onde o cliente escolhe um plano e cuida da conta.
  if (isTrialExpired && !isSuporte && !soConsultando && !rotaLiberadaComTesteVencido(pathname)) {
    return <TrialExpiredScreen onConsultar={() => setSoConsultando(true)} />;
  }

  return <>{children}</>;
};
