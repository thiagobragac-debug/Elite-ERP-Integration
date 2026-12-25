import React from 'react';
import {
  BrowserRouter as Router,
  Routes,
  Route,
  Navigate,
  Outlet,
  useLocation,
  useNavigate,
} from 'react-router-dom';
import { anotarUsuario, esquecerDestino, guardarDestino, lerDestino } from './lib/destinoAposLogin';
import { Toaster } from 'react-hot-toast';
import { useMetaDaRotaPublica } from './hooks/useMetaDaRotaPublica';

// Contexts
import { AuthProvider, useAuth } from './contexts/AuthContext';
import { TenantProvider, useTenantCore, useTenantFarm } from './contexts/TenantContext';
import { usePermissions } from './hooks/usePermissions';
import { ehPerfilDeCampo } from './utils/menuAcesso';
import { destinoDoCampo } from './constants/tarefasDoCampo';
import { useTarefasDoCampo } from './hooks/useTarefasDoCampo';
import { useMediaQuery } from './hooks/useMediaQuery';
import { APARELHO_DE_MAO, lerEntrada } from './lib/entradaDoAparelho';
import { ThemeProvider, useTheme } from './contexts/ThemeContext';
import { CepeaProvider } from './contexts/CepeaContext';
import { OfflineJobsProvider } from './contexts/OfflineJobsContext';
import { ConfirmProvider } from './contexts/ConfirmContext';
import { SystemSettingsProvider } from './contexts/SystemSettingsContext';
import { ScaleProvider } from './contexts/ScaleContext';

// Feedback
import { ErrorBoundary } from './components/Feedback/ErrorBoundary';
import { LoadingSkeleton } from './components/Feedback/LoadingSkeleton';
import { EsperaDaTela } from './components/Feedback/EsperaDaTela';
import { TelaDeEspera } from './components/Feedback/TelaDeEspera';

// Guards
import { MFAGuard } from './components/Guards/MFAGuard';
import { ContaGuard } from './components/Guards/ContaGuard';
import { SuperAdminGuard } from './components/Guards/SuperAdminGuard';
import { TrialExpirationGuard } from './components/Guards/TrialExpirationGuard';
import { OnboardingGuard } from './components/Guards/OnboardingGuard';

// Navigation
import { CommandPalette } from './components/Navigation/CommandPalette';

// Hooks & Utils
import { useSuperAdmin } from './hooks/useSuperAdmin';
import { useAdiantarEntrada } from './hooks/useAdiantarEntrada';
import { initPwaUpdate } from './lib/pwaUpdate';
import { useGlobalShortcuts } from './hooks/useGlobalShortcuts';

// Route modules
import { adminRoutes, aprovacoesRoute, perfilRoute } from './routes/AdminRoutes';
import { harasRoutes } from './routes/HarasRoutes';
import { bovinoculturaRoutes, enderecoAntigoDoRebanho } from './routes/BovinoculturaRoutes';
import { financeiroRoutes } from './routes/FinanceiroRoutes';
import { frotaRoutes } from './routes/FrotaRoutes';
import { estoqueRoutes } from './routes/EstoqueRoutes';
import { comprasRoutes } from './routes/ComprasRoutes';
import { vendasRoutes } from './routes/VendasRoutes';
import { mercadoRoutes } from './routes/MercadoRoutes';

// ── Eager loaded (Critical) ───────────────────────────────────────────────────
import { Layout } from './components/Layout/Layout';
import { Login } from './pages/Auth/Login';
import { DefinirSenha } from './pages/Auth/DefinirSenha';
import { EscolherOrganizacao } from './pages/Auth/EscolherOrganizacao';
import { NaoEncontrada } from './pages/NaoEncontrada/NaoEncontrada';

// ── Lazy loaded (Auth & SaaS) ─────────────────────────────────────────────────
const Inicio = React.lazy(() =>
  Promise.all([import('./pages/Inicio/Inicio'), import('./pages/Inicio/dados')]).then(([m, d]) => ({
    default: () => <m.Inicio inicial={d.dadosDoBuild()} />,
  }))
);
const TermosDeUso = React.lazy(() =>
  import('./pages/Legal/TermosDeUso').then((m) => ({ default: m.TermosDeUso }))
);
const PoliticaPrivacidade = React.lazy(() =>
  import('./pages/Legal/PoliticaPrivacidade').then((m) => ({ default: m.PoliticaPrivacidade }))
);
const TenantRegistration = React.lazy(() =>
  import('./pages/Auth/TenantRegistration').then((m) => ({ default: m.TenantRegistration }))
);
const OnboardingWizard = React.lazy(() =>
  import('./pages/Onboarding/OnboardingWizard').then((m) => ({ default: m.OnboardingWizard }))
);
const RoleSelector = React.lazy(() =>
  import('./pages/Auth/RoleSelector').then((m) => ({ default: m.RoleSelector }))
);
const MFAEnroll = React.lazy(() =>
  import('./pages/Auth/MFAEnroll').then((m) => ({ default: m.MFAEnroll }))
);
const Reports = React.lazy(() =>
  import('./pages/Reports/Reports').then((m) => ({ default: m.Reports }))
);
const SaaSLayout = React.lazy(() =>
  import('./components/SaaSLayout/SaaSLayout').then((m) => ({ default: m.SaaSLayout }))
);
const SaaSAdminPanel = React.lazy(() =>
  import('./pages/Admin/SaaSAdminPanel').then((m) => ({ default: m.SaaSAdminPanel }))
);
const ExecutiveDashboard = React.lazy(() =>
  import('./pages/Dashboard/ExecutiveDashboard').then((m) => ({ default: m.ExecutiveDashboard }))
);

// ── Root Index ────────────────────────────────────────────────────────────────

/** Sem sessão: guarda a página pedida e leva ao login (RootIndex volta a ela). */
function IrParaLogin() {
  const { pathname, search, hash } = useLocation();
  React.useEffect(() => {
    guardarDestino(pathname + search + hash);
  }, [pathname, search, hash]);
  return <Navigate to="/login" replace />;
}

function RootIndex() {
  const { isAuthenticated, user } = useAuth();
  const { isSuperAdmin, loading } = useSuperAdmin();
  const { loading: lendoConta } = useTenantCore();
  const { can } = usePermissions();
  const { farms } = useTenantFarm();
  const tarefas = useTarefasDoCampo();
  const deMao = useMediaQuery(APARELHO_DE_MAO);
  const uid = user?.id;
  // lido uma vez ao entrar: depois de apagado, uma nova renderização não pode mandar para o painel
  const [destino] = React.useState(() => (uid ? lerDestino(uid) : null));
  React.useEffect(() => {
    if (uid) {
      esquecerDestino();
    }
  }, [uid]);

  if (!isAuthenticated) {
    return (
      <React.Suspense fallback={<TelaDeEspera />}>
        <Inicio />
      </React.Suspense>
    );
  }

  if (loading || lendoConta) {
    return <TelaDeEspera />;
  }

  if (destino) {
    return <Navigate to={destino} replace />;
  }
  if (isSuperAdmin) {
    return <Navigate to="/select-role" replace />;
  }
  // celular e tablet abrem no Campo para quem lança nele, até a pessoa pedir o sistema completo; o
  // computador, só depois de "Usar só o Campo neste computador"
  const entrada = lerEntrada() ?? (deMao ? 'campo' : 'completo');
  const noAparelho = entrada === 'campo' && farms.length > 0 && tarefas.length > 0;
  const inicio = ehPerfilDeCampo(can) || noAparelho ? destinoDoCampo(tarefas) : '/painel';
  return <Navigate to={inicio} replace />;
}

// ── AppContent ────────────────────────────────────────────────────────────────

function AppContent() {
  const { loading, isAuthenticated, user } = useAuth();
  useAdiantarEntrada(user?.id);
  // o sistema só é guardado no aparelho (uso sem internet) de quem entra, não de quem visita o site
  React.useEffect(() => {
    if (isAuthenticated) {
      void initPwaUpdate();
    }
  }, [isAuthenticated]);

  if (loading) {
    return <TelaDeEspera />;
  }

  return (
    <Router>
      <AppRoutes />
    </Router>
  );
}

// ── AppRoutes (inside Router — can use useNavigate) ───────────────────────────

function AppRoutes() {
  const { isAuthenticated, user } = useAuth();
  const uid = user?.id;
  React.useEffect(() => {
    if (uid) {
      anotarUsuario(uid);
    }
  }, [uid]);
  useMetaDaRotaPublica(!isAuthenticated);
  const { toggleTheme } = useTheme();
  const navigate = useNavigate();
  const [isPaletteOpen, setIsPaletteOpen] = React.useState(false);

  // Listen for open-command-palette event dispatched by the Header search bar
  React.useEffect(() => {
    const handleOpenPalette = () => setIsPaletteOpen(true);
    window.addEventListener('open-command-palette', handleOpenPalette);
    return () => window.removeEventListener('open-command-palette', handleOpenPalette);
  }, []);

  // Global keyboard shortcuts
  useGlobalShortcuts(
    [
      { key: 'k', action: () => setIsPaletteOpen((prev) => !prev), requireModifier: true },
      { key: '1', action: () => navigate('/painel'), alt: true },
      { key: '2', action: () => navigate('/rebanho/dashboard'), alt: true },
      { key: '3', action: () => navigate('/financeiro/intelligence'), alt: true },
      { key: '4', action: () => navigate('/estoque/dashboard'), alt: true },
      { key: '5', action: () => navigate('/frota/dashboard'), alt: true },
      { key: '6', action: () => navigate('/compras/dashboard'), alt: true },
      { key: '7', action: () => navigate('/vendas/dashboard'), alt: true },
      { key: '8', action: () => navigate('/mercado/indicadores'), alt: true },
      { key: '9', action: () => navigate('/admin/intelligence'), alt: true },
      { key: 'n', action: () => navigate('/rebanho/animal'), alt: true },
      { key: 'p', action: () => navigate('/financeiro/pagar'), alt: true },
      { key: 't', action: () => toggleTheme(), alt: true },
    ],
    isAuthenticated
  );

  // Document click listener to close export dropdown menus
  React.useEffect(() => {
    const handleDocumentClick = (e: MouseEvent) => {
      document.querySelectorAll('.export-menu.active').forEach((menu) => {
        const container = menu.closest('.export-dropdown-container');
        if (!container?.contains(e.target as Node)) {
          menu.classList.remove('active');
        }
      });
    };

    window.addEventListener('click', handleDocumentClick);
    return () => {
      window.removeEventListener('click', handleDocumentClick);
    };
  }, []);

  return (
    <>
      <CommandPalette isOpen={isPaletteOpen} onClose={() => setIsPaletteOpen(false)} />
      <React.Suspense fallback={<TelaDeEspera />}>
        <Routes>
          {/* ── Auth routes ────────────────────────────────────────────── */}
          <Route
            path="/login"
            element={!isAuthenticated ? <Login /> : <Navigate to="/" replace />}
          />
          <Route path="/definir-senha" element={<DefinirSenha />} />
          <Route
            path="/termos"
            element={
              <React.Suspense fallback={<TelaDeEspera />}>
                <TermosDeUso />
              </React.Suspense>
            }
          />
          <Route
            path="/privacidade"
            element={
              <React.Suspense fallback={<TelaDeEspera />}>
                <PoliticaPrivacidade />
              </React.Suspense>
            }
          />
          <Route
            path="/cadastro"
            element={
              <React.Suspense
                fallback={
                  <LoadingSkeleton
                    variant="form"
                    fullScreen={true}
                    message="Carregando cadastro..."
                  />
                }
              >
                <TenantRegistration />
              </React.Suspense>
            }
          />
          <Route
            path="/onboarding"
            element={
              isAuthenticated ? (
                <React.Suspense
                  fallback={
                    <LoadingSkeleton
                      variant="form"
                      fullScreen={true}
                      message="Preparando onboarding..."
                    />
                  }
                >
                  <OnboardingWizard />
                </React.Suspense>
              ) : (
                <Navigate to="/login" replace />
              )
            }
          />
          <Route
            path="/mfa-enroll"
            element={
              isAuthenticated ? (
                <React.Suspense
                  fallback={
                    <LoadingSkeleton variant="form" fullScreen={true} message="Carregando MFA..." />
                  }
                >
                  <MFAEnroll />
                </React.Suspense>
              ) : (
                <Navigate to="/login" replace />
              )
            }
          />
          <Route
            path="/escolher-organizacao"
            element={
              isAuthenticated ? (
                <MFAGuard>
                  <EscolherOrganizacao />
                </MFAGuard>
              ) : (
                <Navigate to="/login" replace />
              )
            }
          />
          <Route
            path="/select-role"
            element={
              isAuthenticated ? (
                <MFAGuard>
                  <React.Suspense
                    fallback={
                      <LoadingSkeleton
                        variant="card"
                        fullScreen={true}
                        message="Carregando seleção de perfil..."
                      />
                    }
                  >
                    <RoleSelector />
                  </React.Suspense>
                </MFAGuard>
              ) : (
                <Navigate to="/login" replace />
              )
            }
          />

          {/* ── SaaS Admin ─────────────────────────────────────────────── */}
          <Route
            path="/saas/*"
            element={
              isAuthenticated ? (
                <MFAGuard>
                  <SuperAdminGuard>
                    <React.Suspense fallback={<TelaDeEspera />}>
                      <SaaSLayout>
                        <SaaSAdminPanel />
                      </SaaSLayout>
                    </React.Suspense>
                  </SuperAdminGuard>
                </MFAGuard>
              ) : (
                <IrParaLogin />
              )
            }
          />

          {/* ── Main app (with Layout) ──────────────────────────────────── */}
          <Route
            path="/"
            element={
              isAuthenticated ? (
                <MFAGuard>
                  <ContaGuard>
                    <OnboardingGuard>
                      <TrialExpirationGuard>
                        <Layout />
                      </TrialExpirationGuard>
                    </OnboardingGuard>
                  </ContaGuard>
                </MFAGuard>
              ) : (
                <Outlet />
              )
            }
          >
            <Route index element={<RootIndex />} />

            <Route element={isAuthenticated ? <Outlet /> : <IrParaLogin />}>
              {/* Domain route modules */}
              {adminRoutes}
              {aprovacoesRoute}
              {perfilRoute}
              {mercadoRoutes}
              {bovinoculturaRoutes}
              {harasRoutes}
              {enderecoAntigoDoRebanho}
              {financeiroRoutes}
              {frotaRoutes}
              {estoqueRoutes}
              {comprasRoutes}
              {vendasRoutes}

              {/* Reports */}
              <Route
                path="relatorios"
                element={
                  <React.Suspense
                    fallback={<EsperaDaTela modelo="painel" message="Carregando relatórios..." />}
                  >
                    <Reports />
                  </React.Suspense>
                }
              />

              {/* Executive Dashboard */}
              <Route
                path="painel"
                element={
                  <React.Suspense
                    fallback={<EsperaDaTela modelo="painel" message="Carregando painel..." />}
                  >
                    <ExecutiveDashboard />
                  </React.Suspense>
                }
              />
            </Route>

            <Route path="*" element={<NaoEncontrada />} />
          </Route>
        </Routes>
      </React.Suspense>
    </>
  );
}

import { createPortal } from 'react-dom';

// ── App root ──────────────────────────────────────────────────────────────────

export function App() {
  return (
    <ThemeProvider>
      <AuthProvider>
        <OfflineJobsProvider>
          <TenantProvider>
            <CepeaProvider>
              <ConfirmProvider>
                <ScaleProvider>
                  <SystemSettingsProvider>
                    <ErrorBoundary>
                      {createPortal(
                        <Toaster
                          position="bottom-left"
                          containerClassName="avisos-do-sistema"
                          containerStyle={{ zIndex: 2147483647, left: 20, bottom: 20 }}
                          toastOptions={{
                            duration: 4000,
                            style: {
                              background: '#ffffff',
                              color: '#0f172a',
                              border: '1px solid #e2e8f0',
                              borderRadius: '8px',
                              fontSize: '14px',
                              fontWeight: 600,
                              boxShadow:
                                '0 10px 25px -5px rgba(0, 0, 0, 0.3), 0 8px 10px -6px rgba(0, 0, 0, 0.2)',
                            },
                            success: {
                              iconTheme: { primary: '#10b981', secondary: 'white' },
                              style: { borderLeft: '4px solid #10b981' },
                            },
                            error: {
                              iconTheme: { primary: '#ef4444', secondary: 'white' },
                              style: { borderLeft: '4px solid #ef4444' },
                            },
                          }}
                        />,
                        document.body
                      )}
                      <AppContent />
                    </ErrorBoundary>
                  </SystemSettingsProvider>
                </ScaleProvider>
              </ConfirmProvider>
            </CepeaProvider>
          </TenantProvider>
        </OfflineJobsProvider>
      </AuthProvider>
    </ThemeProvider>
  );
}

export default App;
