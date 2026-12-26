import React from 'react';
import { Navigate, Route } from 'react-router-dom';
import { PermissionGuard } from '../components/Guards/PermissionGuard';
import { ModuleErrorBoundary } from '../components/Feedback/ModuleErrorBoundary';
import { HarasShell } from '../pages/Haras/HarasShell';
import { S } from './carregando';

const AnimalManagement = React.lazy(() => import('../pages/Bovinocultura/AnimalManagement'));
const AnimalDetail = React.lazy(() =>
  import('../pages/Bovinocultura/AnimalDetail').then((m) => ({ default: m.AnimalDetail }))
);
const ReproductionManagement = React.lazy(() =>
  import('../pages/Bovinocultura/ReproductionManagement').then((m) => ({
    default: m.ReproductionManagement,
  }))
);
const HealthManagement = React.lazy(() =>
  import('../pages/Bovinocultura/HealthManagement').then((m) => ({ default: m.HealthManagement }))
);
const LidaECriacao = React.lazy(() =>
  import('../pages/Haras/LidaECriacao').then((m) => ({ default: m.LidaECriacao }))
);
const PainelDoHaras = React.lazy(() =>
  import('../pages/Haras/PainelDoHaras').then((m) => ({ default: m.PainelDoHaras }))
);
const Potros = React.lazy(() =>
  import('../pages/Haras/Potros').then((m) => ({ default: m.Potros }))
);
const Registros = React.lazy(() =>
  import('../pages/Haras/Registros').then((m) => ({ default: m.Registros }))
);

const tela = (permissao: string, carregando: string, conteudo: React.ReactNode) => (
  <PermissionGuard permission={permissao}>
    <React.Suspense fallback={S(carregando)}>{conteudo}</React.Suspense>
  </PermissionGuard>
);

/** Módulo Haras: as telas de animais do Rebanho, abertas só nos cavalos, mais o que é próprio dele. */
export const harasRoutes = (
  <Route
    path="haras"
    element={
      <PermissionGuard permission="haras">
        <ModuleErrorBoundary moduleName="Haras">
          <HarasShell />
        </ModuleErrorBoundary>
      </PermissionGuard>
    }
  >
    <Route index element={<Navigate to="/haras/painel" replace />} />
    <Route
      path="painel"
      element={
        <PermissionGuard
          permission="haras"
          anyOf={['bovinocultura_reproducao', 'bovinocultura_animais']}
        >
          <React.Suspense fallback={S('Carregando painel...')}>
            <PainelDoHaras />
          </React.Suspense>
        </PermissionGuard>
      }
    />
    <Route
      path="plantel"
      element={tela('bovinocultura_animais', 'Carregando plantel...', <AnimalManagement />)}
    />
    <Route
      path="animal/:id"
      element={tela('bovinocultura_animais', 'Carregando animal...', <AnimalDetail />)}
    />
    <Route
      path="separar"
      element={tela('bovinocultura_animais', 'Carregando cavalos...', <LidaECriacao />)}
    />
    <Route
      path="reproducao"
      element={tela(
        'bovinocultura_reproducao',
        'Carregando reprodução...',
        <ReproductionManagement />
      )}
    />
    <Route
      path="potros"
      element={tela('bovinocultura_animais', 'Carregando potros...', <Potros />)}
    />
    <Route
      path="registros"
      element={tela('bovinocultura_animais', 'Carregando registros...', <Registros />)}
    />
    <Route
      path="saude"
      element={tela('bovinocultura_sanidade', 'Carregando saúde...', <HealthManagement />)}
    />
  </Route>
);
