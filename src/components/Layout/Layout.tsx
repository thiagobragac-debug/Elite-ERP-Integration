import React, { useState, useEffect } from 'react';
import { Sidebar } from '../Sidebar/Sidebar';
import { Header } from './Header';
import { Link, useLocation, useNavigate, Outlet } from 'react-router-dom';
import { AlertTriangle } from 'lucide-react';
import { useSystemSettings } from '../../contexts/SystemSettingsContext';
import { ProfileSidebar } from '../Navigation/ProfileSidebar';
import { BillingBanner } from '../Billing/BillingBanner';
import { ImpersonationBar } from './ImpersonationBar';
import { PendenciasDeEnvio, PendenciasDeEnvioProvider } from '../OfflineSync/PendenciasDeEnvio';
import { EnvioDeFotos } from '../OfflineSync/EnvioDeFotos';
import { PreparoAutomatico } from '../OfflineSync/PreparoAutomatico';
import { BarraInferior } from './BarraInferior';
import { usePageLoadTracking } from '../../hooks/usePageLoadTracking';
import { useTenantCore, useTenantFarm, useTenantProfile } from '../../contexts/TenantContext';
import { normalizarStatusCliente } from '../../utils/tenantStatus';
import { useAtrasoDaAssinatura } from '../../hooks/useAtrasoDaAssinatura';
import { ReaceiteTermos } from '../Lgpd/ReaceiteTermos';
import { AvisoDeLeitura } from '../Feedback/AvisoDeLeitura';
import { ConvitesPendentes } from './ConvitesPendentes';
import './Layout.css';
import '../../styles/mobile.css';
import { segurarAvisos, soltarQuandoATelaTerminar } from '../../lib/depoisDaTela';
import { useMediaQuery, MOBILE_SHELL_QUERY } from '../../hooks/useMediaQuery';
import { useCampoNoAparelho } from '../../hooks/useCampoNoAparelho';
import { guardarEntrada } from '../../lib/entradaDoAparelho';
import { TarefasAoLado } from '../Campo/TarefasAoLado';

const estiloAviso: React.CSSProperties = {
  margin: '0 0 16px 0',
  padding: '8px 14px',
  borderRadius: 10,
  fontSize: 13,
  fontWeight: 600,
  background: 'hsl(var(--bg-card, 0 0% 100%))',
  border: '1px solid hsl(var(--border, 0 0% 85%))',
  color: 'hsl(var(--text-muted, 0 0% 40%))',
};

export const Layout: React.FC = () => {
  // avisos e contadores da moldura só consultam o banco depois do conteúdo da tela
  useState(segurarAvisos);
  useEffect(() => soltarQuandoATelaTerminar(), []);
  usePageLoadTracking(); // Track page load performance for all routes
  const location = useLocation();
  const navigate = useNavigate();
  const [isSidebarCollapsed, setIsSidebarCollapsed] = useState(false);
  const [isKioskMode, setIsKioskMode] = useState(false);
  const [isProfileOpen, setIsProfileOpen] = useState(false);
  const isMobile = useMediaQuery(MOBILE_SHELL_QUERY);
  const { soCampo, aoLado } = useCampoNoAparelho();
  useEffect(() => {
    if (soCampo) {
      guardarEntrada('campo');
    }
  }, [soCampo]);
  // A gaveta guarda a rota em que foi aberta: ao navegar, a rota muda e ela
  // fecha sozinha (derivado, sem setState em effect).
  const [mobileNavOpenAt, setMobileNavOpenAt] = useState<string | null>(null);
  const isMobileNavOpen = isMobile && mobileNavOpenAt === location.pathname;
  const closeMobileNav = () => setMobileNavOpenAt(null);
  const { tenant, activeTenantId, loading, isTrialExpired, trialDaysLeft } = useTenantCore();
  const { settings } = useSystemSettings();

  // Situação da assinatura (SAAS-06): o servidor já recusa escrita em somente_leitura/suspenso; aqui a tela avisa.
  // O dono do SaaS (sessão de suporte) não vê o muro: ele entra justamente para regularizar.
  const { userProfile } = useTenantProfile();
  const { isGlobalMode } = useTenantFarm();
  const isSuporte = userProfile?.role === 'SAAS_ADMIN';
  const statusCliente = normalizarStatusCliente(tenant?.status);
  const naRotaDeRegularizar =
    location.pathname.startsWith('/admin/assinatura') ||
    location.pathname.startsWith('/admin/perfil');
  const isLocked = !isSuporte && statusCliente === 'suspenso' && !naRotaDeRegularizar;
  const isReadOnly = !isSuporte && statusCliente === 'somente_leitura';
  const isCancelled = !isSuporte && statusCliente === 'cancelado';
  // Teste grátis tem o muro próprio (e o servidor não bloqueia por atraso): fatura de checkout vencida não vira aviso.
  const emTeste = String(tenant?.plano ?? '')
    .toLowerCase()
    .includes('trial');
  const diasEmAtraso = useAtrasoDaAssinatura(
    tenant?.id as string | undefined,
    !isSuporte && !emTeste && statusCliente !== 'cancelado'
  );
  const isOverdue = !isSuporte && statusCliente === 'ativo' && (diasEmAtraso ?? 0) > 0;
  const daysOverdue = diasEmAtraso ?? 0;

  useEffect(() => {
    const handleKeyDown = (e: KeyboardEvent) => {
      if (e.altKey && e.key.toLowerCase() === 'f') {
        setIsKioskMode((prev) => !prev);
      }
      if (e.key === 'Escape') {
        setIsKioskMode(false);
        setMobileNavOpenAt(null);
      }
    };
    window.addEventListener('keydown', handleKeyDown);
    return () => window.removeEventListener('keydown', handleKeyDown);
  }, []);

  // Com a gaveta aberta o fundo não rola.
  useEffect(() => {
    if (!isMobileNavOpen) {
      return;
    }
    document.body.classList.add('mobile-nav-open');
    return () => document.body.classList.remove('mobile-nav-open');
  }, [isMobileNavOpen]);

  return (
    <PendenciasDeEnvioProvider>
      <div
        className={`layout ${isKioskMode ? 'kiosk-mode' : ''} ${isSidebarCollapsed ? 'sidebar-collapsed' : ''} ${soCampo ? 'so-campo' : ''} ${aoLado ? 'com-tarefas-ao-lado' : ''}`}
      >
        <ReaceiteTermos ativo={!!userProfile?.id && !isSuporte} />
        <PendenciasDeEnvio />
        <EnvioDeFotos />
        <PreparoAutomatico />

        {isMobileNavOpen && (
          <div className="sidebar-overlay" onClick={closeMobileNav} aria-hidden="true" />
        )}
        {!soCampo && (
          <Sidebar
            isCollapsed={isSidebarCollapsed && !isMobile}
            onToggleCollapse={() => setIsSidebarCollapsed(!isSidebarCollapsed)}
            isMobile={isMobile}
            isMobileOpen={isMobileNavOpen}
            onCloseMobile={closeMobileNav}
          />
        )}
        <main className="main-content">
          <ImpersonationBar />
          {settings.broadcast_active && settings.broadcast_message && (
            <div
              className="global-broadcast-banner"
              style={{ borderRadius: '12px', margin: '16px 24px 0 24px' }}
            >
              <div className="broadcast-content">
                <AlertTriangle size={16} className="animate-pulse" style={{ flexShrink: 0 }} />
                <span>{settings.broadcast_message}</span>
              </div>
            </div>
          )}
          {!soCampo && (
            <Header
              onOpenMobileMenu={() => setMobileNavOpenAt(location.pathname)}
              isMobileMenuOpen={isMobileNavOpen}
              onOpenProfile={() => setIsProfileOpen(true)}
              onToggleKiosk={() => setIsKioskMode(true)}
              onOpenCommandPalette={() =>
                window.dispatchEvent(new CustomEvent('open-command-palette'))
              }
            />
          )}

          <ProfileSidebar isOpen={isProfileOpen} onClose={() => setIsProfileOpen(false)} />

          <div className="page-container">
            <ConvitesPendentes ativo={!!userProfile?.id && !isSuporte} />
            {isSuporte && !loading && !activeTenantId && (
              <div role="note" style={estiloAviso}>
                Nenhum cliente aberto: esta conta administra o sistema e não tem fazenda própria. As
                telas ficam sem dados até você acessar um cliente.{' '}
                <Link to="/saas/tenants" style={{ color: 'hsl(var(--brand))', fontWeight: 800 }}>
                  Ver clientes
                </Link>
              </div>
            )}
            {isGlobalMode && activeTenantId && (
              <div role="note" style={estiloAviso}>
                Você está vendo todas as fazendas: para lançar um registro novo, escolha uma fazenda{' '}
                {soCampo ? 'no início do Campo.' : 'em “Fazenda ativa”, no menu.'}
              </div>
            )}
            {isOverdue && <BillingBanner status="warning" daysOverdue={daysOverdue} />}
            {isReadOnly && <BillingBanner status="readonly" daysOverdue={daysOverdue} />}
            {isCancelled && <BillingBanner status="cancelled" />}
            {isLocked && (
              <BillingBanner
                status="lock"
                motivo={tenant?.status_motivo as string | null | undefined}
              />
            )}
            {!isSuporte &&
              emTeste &&
              trialDaysLeft !== null &&
              (trialDaysLeft <= 5 || isTrialExpired) && (
                <div
                  className="global-broadcast-banner"
                  style={{
                    borderRadius: '12px',
                    margin: '0 0 24px 0',
                    background:
                      'linear-gradient(45deg, rgba(234, 179, 8, 0.1), rgba(234, 179, 8, 0.05))',
                    border: '1px solid rgba(234, 179, 8, 0.2)',
                    color: '#facc15',
                  }}
                >
                  <div
                    className="broadcast-content"
                    style={{
                      display: 'flex',
                      alignItems: 'center',
                      gap: '12px',
                      padding: '12px 16px',
                    }}
                  >
                    <AlertTriangle size={18} style={{ flexShrink: 0 }} />
                    <span style={{ flex: 1 }}>
                      {isTrialExpired ? (
                        <>
                          <strong>Seu teste grátis terminou.</strong> Você consulta tudo, mas não
                          consegue lançar nada até escolher um plano.
                        </>
                      ) : (
                        <>
                          <strong>Seu teste grátis</strong> termina em{' '}
                          <strong>
                            {trialDaysLeft} {trialDaysLeft === 1 ? 'dia' : 'dias'}
                          </strong>
                          . Escolha um plano para não parar de lançar.
                        </>
                      )}
                    </span>
                    <button
                      type="button"
                      onClick={() => navigate('/admin/assinatura')}
                      style={{
                        background: '#facc15',
                        color: '#1c1917',
                        border: 'none',
                        borderRadius: '8px',
                        padding: '6px 14px',
                        fontWeight: 700,
                        cursor: 'pointer',
                      }}
                    >
                      Ver planos
                    </button>
                  </div>
                </div>
              )}

            <AvisoDeLeitura />
            {/* a tela aberta fica sempre no mesmo lugar: girar o tablet não apaga o que foi digitado */}
            <div className={aoLado ? 'campo-dividido' : undefined}>
              {aoLado && <TarefasAoLado />}
              <div className="page-transition-wrapper">
                <Outlet />
              </div>
            </div>
          </div>
        </main>
        {(isMobile || soCampo) && (
          <BarraInferior
            soCampo={soCampo}
            onAbrirMenu={() => setMobileNavOpenAt(location.pathname)}
            menuAberto={isMobileNavOpen}
          />
        )}
      </div>
    </PendenciasDeEnvioProvider>
  );
};
