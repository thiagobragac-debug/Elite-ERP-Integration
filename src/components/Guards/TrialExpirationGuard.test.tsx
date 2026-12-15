import { describe, it, expect, vi, beforeEach } from 'vitest';
import { render, screen, fireEvent } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { TrialExpirationGuard } from './TrialExpirationGuard';

const core = { isTrialExpired: true, loading: false, tenant: { nome: 'Fazenda Teste' } };
const perfil = { userProfile: { role: 'ADMIN' } };

vi.mock('../../contexts/TenantContext', () => ({
  useTenantCore: () => core,
  useTenantProfile: () => perfil,
}));
vi.mock('../../contexts/SystemSettingsContext', () => ({
  useSystemSettings: () => ({ settings: { system_name: 'Tauze ERP' } }),
}));
const navigate = vi.fn();
vi.mock('react-router-dom', async () => {
  const actual = await vi.importActual<typeof import('react-router-dom')>('react-router-dom');
  return { ...actual, useNavigate: () => navigate };
});

const renderGuard = (rota: string) =>
  render(
    <MemoryRouter initialEntries={[rota]}>
      <TrialExpirationGuard>
        <div>conteudo do sistema</div>
      </TrialExpirationGuard>
    </MemoryRouter>
  );

describe('TrialExpirationGuard (SAAS-05)', () => {
  beforeEach(() => {
    core.isTrialExpired = true;
    perfil.userProfile.role = 'ADMIN';
    navigate.mockClear();
  });

  it('teste vencido: muro em qualquer rota e "Ver planos" abre a assinatura', () => {
    renderGuard('/painel');
    expect(screen.queryByText('conteudo do sistema')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: /ver planos/i }));
    expect(navigate).toHaveBeenCalledWith('/admin/assinatura');
  });

  it('teste vencido: assinatura e perfil continuam abertos', () => {
    renderGuard('/admin/assinatura');
    expect(screen.getByText('conteudo do sistema')).toBeTruthy();
  });

  it('"Só consultar meus dados" fecha o muro', () => {
    renderGuard('/painel');
    fireEvent.click(screen.getByRole('button', { name: /só consultar meus dados/i }));
    expect(screen.getByText('conteudo do sistema')).toBeTruthy();
  });

  it('dono do SaaS em sessão de suporte não vê o muro', () => {
    perfil.userProfile.role = 'SAAS_ADMIN';
    renderGuard('/painel');
    expect(screen.getByText('conteudo do sistema')).toBeTruthy();
  });

  it('teste em curso: segue normal', () => {
    core.isTrialExpired = false;
    renderGuard('/painel');
    expect(screen.getByText('conteudo do sistema')).toBeTruthy();
  });
});
