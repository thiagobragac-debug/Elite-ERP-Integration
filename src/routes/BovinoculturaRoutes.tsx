import React from 'react';
import { Navigate, Route, useLocation } from 'react-router-dom';
import { BovinoculturaShell } from '../pages/Bovinocultura/components/BovinoculturaShell';
import { PermissionGuard } from '../components/Guards/PermissionGuard';
import { ModuleErrorBoundary } from '../components/Feedback/ModuleErrorBoundary';
import { S } from './carregando';

const LivestockDashboard = React.lazy(() =>
  import('../pages/Bovinocultura/LivestockDashboard').then((m) => ({
    default: m.LivestockDashboard,
  }))
);
const AnimalManagement = React.lazy(() => import('../pages/Bovinocultura/AnimalManagement'));
const RomaneioManagement = React.lazy(() => import('../pages/Bovinocultura/RomaneioManagement'));
const AnimalDetail = React.lazy(() =>
  import('../pages/Bovinocultura/AnimalDetail').then((m) => ({ default: m.AnimalDetail }))
);
const RebanhoEvolucao = React.lazy(() => import('../pages/Bovinocultura/RebanhoEvolucao'));
const ModoCampo = React.lazy(() => import('../pages/Bovinocultura/ModoCampo'));
const RebanhoIndicadores = React.lazy(() => import('../pages/Bovinocultura/RebanhoIndicadores'));
const LotManagement = React.lazy(() => import('../pages/Bovinocultura/LotManagement'));
const PastureManagement = React.lazy(() => import('../pages/Bovinocultura/PastureManagement'));
const WeightManagement = React.lazy(() =>
  import('../pages/Bovinocultura/WeightManagement').then((m) => ({ default: m.WeightManagement }))
);
const ReproductionManagement = React.lazy(() =>
  import('../pages/Bovinocultura/ReproductionManagement').then((m) => ({
    default: m.ReproductionManagement,
  }))
);
const ProtocolDetail = React.lazy(() =>
  import('../pages/Bovinocultura/ProtocolDetail').then((m) => ({ default: m.ProtocolDetail }))
);
const NutritionManagement = React.lazy(() =>
  import('../pages/Bovinocultura/NutritionManagement').then((m) => ({
    default: m.NutritionManagement,
  }))
);
const HealthManagement = React.lazy(() =>
  import('../pages/Bovinocultura/HealthManagement').then((m) => ({ default: m.HealthManagement }))
);
const ConfinementManagement = React.lazy(() =>
  import('../pages/Bovinocultura/ConfinementManagement').then((m) => ({
    default: m.ConfinementManagement,
  }))
);
const PurchaseManagement = React.lazy(() =>
  import('../pages/Bovinocultura/PurchaseManagement').then((m) => ({
    default: m.PurchaseManagement,
  }))
);
/** O módulo já se chamou Bovinocultura: favoritos e avisos antigos continuam abrindo a tela certa. */
const EnderecoAntigo: React.FC = () => {
  const { pathname, search, hash } = useLocation();
  return <Navigate to={pathname.replace(/^\/bovinocultura/, '/rebanho') + search + hash} replace />;
};

export const enderecoAntigoDoRebanho = (
  <Route path="bovinocultura/*" element={<EnderecoAntigo />} />
);

export const bovinoculturaRoutes = (
  <Route
    path="rebanho"
    element={
      <PermissionGuard permission="bovinocultura">
        <ModuleErrorBoundary moduleName="Rebanho">
          <BovinoculturaShell />
        </ModuleErrorBoundary>
      </PermissionGuard>
    }
  >
    <Route index element={<Navigate to="/rebanho/dashboard" replace />} />
    <Route
      path="dashboard"
      element={
        <PermissionGuard permission="bovinocultura_dashboard">
          <React.Suspense fallback={S('Carregando dashboard...', 'card')}>
            <LivestockDashboard />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    {/* LIVE-44: endereços plurais comuns levam à tela certa em vez de cair no painel em silêncio */}
    <Route path="animais" element={<Navigate to="/rebanho/animal" replace />} />
    <Route
      path="animal"
      element={
        <PermissionGuard permission="bovinocultura_animais">
          <React.Suspense fallback={S('Carregando animais...')}>
            <AnimalManagement />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="evolucao"
      element={
        <PermissionGuard permission="bovinocultura_animais">
          <React.Suspense fallback={S('Carregando evolução do rebanho...')}>
            <RebanhoEvolucao />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="campo"
      element={
        <PermissionGuard permission="bovinocultura_animais">
          <React.Suspense fallback={S('Carregando o Modo Campo...')}>
            <ModoCampo />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="indicadores"
      element={
        <PermissionGuard permission="bovinocultura_dashboard">
          <React.Suspense fallback={S('Carregando indicadores do rebanho...')}>
            <RebanhoIndicadores />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="compras"
      element={
        <PermissionGuard permission="bovinocultura_compras">
          <React.Suspense fallback={S('Carregando compras...')}>
            <PurchaseManagement />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="romaneios"
      element={
        <PermissionGuard permission="bovinocultura_romaneios">
          <React.Suspense fallback={S('Carregando romaneios...')}>
            <RomaneioManagement />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="animal/:id"
      element={
        <PermissionGuard permission="bovinocultura_animais">
          <React.Suspense fallback={S('Carregando animal...', 'card')}>
            <AnimalDetail />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="lote"
      element={
        <PermissionGuard permission="bovinocultura_lotes">
          <React.Suspense fallback={S('Carregando lotes...')}>
            <LotManagement />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="pasto"
      element={
        <PermissionGuard permission="bovinocultura_pastos">
          <React.Suspense fallback={S('Carregando pastos...')}>
            <PastureManagement />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="pesagem"
      element={
        <PermissionGuard permission="bovinocultura_pesagem">
          <React.Suspense fallback={S('Carregando pesagens...')}>
            <WeightManagement />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="reproducao/protocolos/:id"
      element={
        <PermissionGuard permission="bovinocultura_reproducao">
          <React.Suspense fallback={S('Carregando protocolo...')}>
            <ProtocolDetail />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="reproducao"
      element={
        <PermissionGuard permission="bovinocultura_reproducao">
          <React.Suspense fallback={S('Carregando reprodução...')}>
            <ReproductionManagement />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="nutricao"
      element={
        <PermissionGuard permission="bovinocultura_nutricao">
          <React.Suspense fallback={S('Carregando nutrição...')}>
            <NutritionManagement />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="sanidade"
      element={
        <PermissionGuard permission="bovinocultura_sanidade">
          <React.Suspense fallback={S('Carregando sanidade...')}>
            <HealthManagement />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="confinamento"
      element={
        <PermissionGuard permission="bovinocultura_confinamento">
          <React.Suspense fallback={S('Carregando confinamento...')}>
            <ConfinementManagement />
          </React.Suspense>
        </PermissionGuard>
      }
    />
  </Route>
);
