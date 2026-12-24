import '@testing-library/jest-dom';
import { render, screen } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { ModoCampo } from './ModoCampo';

const conta = vi.hoisted(() => ({ tenant: null as string | null, role: 'SAAS_ADMIN' }));
const massa = vi.hoisted(() => ({ props: null as any }));

vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({
    activeTenantId: conta.tenant,
    activeFarmId: conta.tenant ? 'f1' : null,
    isGlobalMode: false,
    applyFarmFilter: (q: unknown) => q,
  }),
}));
vi.mock('../../contexts/TenantContext', () => ({
  useTenantProfile: () => ({ userProfile: { role: conta.role } }),
}));
vi.mock('../../contexts/OfflineJobsContext', () => ({
  useOfflineJobs: () => ({ jobs: [], pendingCount: 0, rejectedCount: 0, syncing: false }),
}));
vi.mock('../../components/Modals/BatchWeightModal', () => ({
  BatchWeightModal: (p: any) => {
    massa.props = p;
    return p.isOpen ? <div>painel de pesagem</div> : null;
  },
}));
vi.mock('../../components/Forms/PastureRelocateForm', () => ({ PastureRelocateForm: () => null }));
vi.mock('./components/AnimalBaixaModal', () => ({ AnimalBaixaModal: () => null }));

const abrir = () =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <MemoryRouter>
        <ModoCampo />
      </MemoryRouter>
    </QueryClientProvider>
  );

describe('Modo Campo', () => {
  beforeEach(() => {
    conta.tenant = null;
    conta.role = 'SAAS_ADMIN';
  });

  it.each([
    ['SAAS_ADMIN', /acesse um cliente/],
    ['ADMIN', /Cadastre a fazenda/],
  ])('sem fazenda, %s vê o motivo em vez de tela em branco', (role, texto) => {
    conta.role = role;
    abrir();
    expect(screen.getByText('Nenhuma fazenda aberta')).toBeInTheDocument();
    expect(screen.getByText(texto)).toBeInTheDocument();
  });

  it('gravação parcial não fecha a pesagem: o resumo do que foi recusado fica na tela', async () => {
    conta.tenant = 't1';
    abrir();
    screen.getByRole('button', { name: 'Pesar' }).click();
    expect(await screen.findByText('painel de pesagem')).toBeInTheDocument();
    massa.props.onSaveSuccess();
    expect(screen.getByText('painel de pesagem')).toBeInTheDocument();
  });
});
