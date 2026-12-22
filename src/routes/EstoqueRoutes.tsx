import React from 'react';
import { Route, Outlet } from 'react-router-dom';
import { LoadingSkeleton } from '../components/Feedback/LoadingSkeleton';
import { PermissionGuard } from '../components/Guards/PermissionGuard';
import { ModuleErrorBoundary } from '../components/Feedback/ModuleErrorBoundary';

const InventoryDashboard = React.lazy(() =>
  import('../pages/Inventory/InventoryDashboard').then((m) => ({ default: m.InventoryDashboard }))
);
const InventoryManagement = React.lazy(() =>
  import('../pages/Inventory/InventoryManagement').then((m) => ({ default: m.InventoryManagement }))
);
const SaldoInicialEstoque = React.lazy(() =>
  import('../pages/Inventory/SaldoInicialEstoque').then((m) => ({
    default: m.SaldoInicialEstoque,
  }))
);
const WarehouseManagement = React.lazy(() =>
  import('../pages/Inventory/WarehouseManagement').then((m) => ({ default: m.WarehouseManagement }))
);
const MovementManagement = React.lazy(() =>
  import('../pages/Inventory/MovementManagement').then((m) => ({ default: m.MovementManagement }))
);
const AuditManagement = React.lazy(() =>
  import('../pages/Inventory/AuditManagement').then((m) => ({ default: m.AuditManagement }))
);

const LotesValidades = React.lazy(() =>
  import('../pages/Inventory/LotesValidades').then((m) => ({ default: m.LotesValidades }))
);

const RequisicoesMateriais = React.lazy(() =>
  import('../pages/Inventory/RequisicoesMateriais').then((m) => ({
    default: m.RequisicoesMateriais,
  }))
);

const RecebimentoCompras = React.lazy(() =>
  import('../pages/Inventory/RecebimentoCompras').then((m) => ({ default: m.RecebimentoCompras }))
);

const FichaItem = React.lazy(() =>
  import('../pages/Inventory/FichaItem').then((m) => ({ default: m.FichaItem }))
);
const PosicaoEstoque = React.lazy(() =>
  import('../pages/Inventory/PosicaoEstoque').then((m) => ({ default: m.PosicaoEstoque }))
);
const RastreabilidadeLote = React.lazy(() =>
  import('../pages/Inventory/RastreabilidadeLote').then((m) => ({
    default: m.RastreabilidadeLote,
  }))
);

const S = (msg: string, variant: 'card' | 'table' | 'form' | 'chart' = 'table') => (
  <LoadingSkeleton variant={variant} fullScreen={true} message={msg} />
);

export const estoqueRoutes = (
  <Route
    path="estoque"
    element={
      <PermissionGuard permission="logistica">
        <ModuleErrorBoundary moduleName="Estoque">
          <Outlet />
        </ModuleErrorBoundary>
      </PermissionGuard>
    }
  >
    <Route
      path="dashboard"
      element={
        <React.Suspense fallback={S('Carregando dashboard de estoque...', 'card')}>
          <InventoryDashboard />
        </React.Suspense>
      }
    />
    <Route
      path="requisicoes"
      element={
        <React.Suspense fallback={S('Carregando requisições...', 'form')}>
          <RequisicoesMateriais />
        </React.Suspense>
      }
    />
    <Route
      path="recebimento"
      element={
        <React.Suspense fallback={S('Carregando recebimentos...', 'form')}>
          <RecebimentoCompras />
        </React.Suspense>
      }
    />
    <Route
      path="insumo"
      element={
        <PermissionGuard permission="logistica_armazens">
          <React.Suspense fallback={S('Carregando insumos...')}>
            <InventoryManagement />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="saldo-inicial"
      element={
        <PermissionGuard permission="logistica_armazens">
          <React.Suspense fallback={S('Carregando saldo inicial...', 'form')}>
            <SaldoInicialEstoque />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="deposito"
      element={
        <PermissionGuard permission="logistica_armazens">
          <React.Suspense fallback={S('Carregando depósitos...')}>
            <WarehouseManagement />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="movimentacao"
      element={
        <React.Suspense fallback={S('Carregando movimentações...')}>
          <MovementManagement />
        </React.Suspense>
      }
    />
    <Route
      path="lotes"
      element={
        <React.Suspense fallback={S('Carregando lotes e validades...')}>
          <LotesValidades />
        </React.Suspense>
      }
    />
    <Route
      path="ficha"
      element={
        <React.Suspense fallback={S('Carregando ficha do item...')}>
          <FichaItem />
        </React.Suspense>
      }
    />
    <Route
      path="posicao"
      element={
        <React.Suspense fallback={S('Carregando posição de estoque...')}>
          <PosicaoEstoque />
        </React.Suspense>
      }
    />
    <Route
      path="rastreabilidade"
      element={
        <React.Suspense fallback={S('Carregando rastreabilidade...')}>
          <RastreabilidadeLote />
        </React.Suspense>
      }
    />
    <Route
      path="inventario"
      element={
        <React.Suspense fallback={S('Carregando inventário...')}>
          <AuditManagement />
        </React.Suspense>
      }
    />
  </Route>
);
