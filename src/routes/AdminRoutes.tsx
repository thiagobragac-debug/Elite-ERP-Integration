import React from 'react';
import { Route, Outlet, Navigate } from 'react-router-dom';
import { LoadingSkeleton } from '../components/Feedback/LoadingSkeleton';
import { PermissionGuard } from '../components/Guards/PermissionGuard';
import { ApprovalGuard } from '../components/Guards/ApprovalGuard';
import { ModuleErrorBoundary } from '../components/Feedback/ModuleErrorBoundary';

const UserManagement = React.lazy(() =>
  import('../pages/Admin/UserManagement').then((m) => ({ default: m.UserManagement }))
);
const ProfilePage = React.lazy(() =>
  import('../pages/Admin/ProfilePage').then((m) => ({ default: m.ProfilePage }))
);
const CompanyManagement = React.lazy(() =>
  import('../pages/Admin/CompanyManagement').then((m) => ({ default: m.CompanyManagement }))
);
const AdminIntelligenceHub = React.lazy(() =>
  import('../pages/Admin/AdminIntelligenceHub').then((m) => ({ default: m.AdminIntelligenceHub }))
);
const FiscalSettings = React.lazy(() =>
  import('../pages/Admin/FiscalSettings').then((m) => ({ default: m.FiscalSettings }))
);
const ModuleSettings = React.lazy(() =>
  import('../pages/Admin/ModuleSettings').then((m) => ({ default: m.ModuleSettings }))
);
const TenantBilling = React.lazy(() =>
  import('../pages/Admin/TenantBilling').then((m) => ({ default: m.TenantBilling }))
);
const Integracoes = React.lazy(() => import('../pages/Admin/Integracoes'));
const ContabilidadeExport = React.lazy(() => import('../pages/Admin/ContabilidadeExport'));
const AuditLog = React.lazy(() =>
  import('../pages/Admin/AuditLog').then((m) => ({ default: m.AuditLog }))
);
const ApprovalCenter = React.lazy(() =>
  import('../pages/Admin/ApprovalCenter').then((m) => ({ default: m.ApprovalCenter }))
);
const SentryErrorTest = React.lazy(() =>
  import('../pages/Admin/SentryErrorTest').then((m) => ({ default: m.default }))
);

export const aprovacoesRoute = (
  <Route
    path="aprovacoes"
    element={
      <ApprovalGuard>
        <ModuleErrorBoundary moduleName="Aprovações">
          <React.Suspense
            fallback={
              <LoadingSkeleton
                variant="table"
                fullScreen={true}
                message="Carregando aprovações..."
              />
            }
          >
            <ApprovalCenter />
          </React.Suspense>
        </ModuleErrorBoundary>
      </ApprovalGuard>
    }
  />
);

// Meu Perfil (dados da própria pessoa, senha, verificação em duas etapas, Meus dados da LGPD) é de todo usuário
// logado, não da área de Administração: por isso fica fora do guarda de 'admin' e é irmã de 'admin'.
export const perfilRoute = (
  <Route
    path="admin/perfil"
    element={
      <ModuleErrorBoundary moduleName="Meu Perfil">
        <React.Suspense
          fallback={
            <LoadingSkeleton variant="form" fullScreen={true} message="Carregando perfil..." />
          }
        >
          <ProfilePage />
        </React.Suspense>
      </ModuleErrorBoundary>
    }
  />
);

export const adminRoutes = (
  <Route
    path="admin"
    element={
      <PermissionGuard permission="admin">
        <ModuleErrorBoundary moduleName="Administração">
          <Outlet />
        </ModuleErrorBoundary>
      </PermissionGuard>
    }
  >
    <Route index element={<Navigate to="/admin/configuracoes" replace />} />
    <Route
      path="usuarios"
      element={
        <PermissionGuard permission="admin_users">
          <React.Suspense
            fallback={
              <LoadingSkeleton variant="table" fullScreen={true} message="Carregando usuários..." />
            }
          >
            <UserManagement />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="config"
      element={
        <PermissionGuard permission="admin_config">
          <React.Suspense
            fallback={
              <LoadingSkeleton
                variant="form"
                fullScreen={true}
                message="Carregando configurações..."
              />
            }
          >
            <CompanyManagement />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="intelligence"
      element={
        <PermissionGuard permission="admin_users" anyOf={['admin_users', 'admin_config']}>
          <React.Suspense
            fallback={
              <LoadingSkeleton
                variant="card"
                fullScreen={true}
                message="Carregando hub de inteligência..."
              />
            }
          >
            <AdminIntelligenceHub />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="configuracoes"
      element={
        <PermissionGuard permission="admin_config">
          <React.Suspense
            fallback={
              <LoadingSkeleton
                variant="form"
                fullScreen={true}
                message="Carregando configurações de módulos..."
              />
            }
          >
            <ModuleSettings />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="configuracao-fiscal"
      element={
        <PermissionGuard permission="admin_config">
          <React.Suspense
            fallback={
              <LoadingSkeleton
                variant="form"
                fullScreen={true}
                message="Carregando configuração fiscal..."
              />
            }
          >
            <FiscalSettings />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="assinatura"
      element={
        <PermissionGuard permission="admin_billing">
          <React.Suspense
            fallback={
              <LoadingSkeleton
                variant="card"
                fullScreen={true}
                message="Carregando assinatura..."
              />
            }
          >
            <TenantBilling />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="auditoria"
      element={
        <PermissionGuard permission="admin_audit">
          <React.Suspense
            fallback={
              <LoadingSkeleton
                variant="table"
                fullScreen={true}
                message="Carregando auditoria..."
              />
            }
          >
            <AuditLog />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="integracoes"
      element={
        <PermissionGuard permission="admin_config">
          <React.Suspense
            fallback={<LoadingSkeleton variant="table" fullScreen={true} message="Carregando…" />}
          >
            <Integracoes />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="contabilidade"
      element={
        <PermissionGuard permission="financeiro">
          <React.Suspense
            fallback={<LoadingSkeleton variant="table" fullScreen={true} message="Carregando…" />}
          >
            <ContabilidadeExport />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    {/* A Central saiu de /admin: quem só aprova (sem acesso à Administração) precisa chegar a ela. */}
    <Route path="aprovacoes" element={<Navigate to="/aprovacoes" replace />} />
    {/* Tela de teste do Sentry: só em desenvolvimento (ADM-14); em produção cai no 404. */}
    {import.meta.env.DEV && (
      <Route
        path="sentry-test"
        element={
          <React.Suspense
            fallback={
              <LoadingSkeleton
                variant="card"
                fullScreen={true}
                message="Carregando teste de erros..."
              />
            }
          >
            <SentryErrorTest />
          </React.Suspense>
        }
      />
    )}
  </Route>
);
