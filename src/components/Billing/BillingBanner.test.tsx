import { describe, it, expect, vi } from 'vitest';
import { render, screen, fireEvent } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { BillingBanner } from './BillingBanner';

const navigate = vi.fn();
vi.mock('react-router-dom', async () => {
  const actual = await vi.importActual<typeof import('react-router-dom')>('react-router-dom');
  return { ...actual, useNavigate: () => navigate };
});
vi.mock('../../contexts/AuthContext', () => ({ useAuth: () => ({ logout: vi.fn() }) }));
vi.mock('../../contexts/SystemSettingsContext', () => ({
  useSystemSettings: () => ({
    settings: { landing_whatsapp: '', landing_contact_email: 'financeiro@exemplo.com' },
  }),
}));

const renderBanner = (props: React.ComponentProps<typeof BillingBanner>) =>
  render(
    <MemoryRouter>
      <BillingBanner {...props} />
    </MemoryRouter>
  );

describe('BillingBanner (SAAS-06)', () => {
  it('bloqueio: o botão de regularizar abre as faturas', () => {
    renderBanner({ status: 'lock' });
    fireEvent.click(screen.getByRole('button', { name: /ver faturas e regularizar/i }));
    expect(navigate).toHaveBeenCalledWith('/admin/assinatura?tab=invoices');
  });

  it('bloqueio manual não fala em mensalidade em atraso', () => {
    renderBanner({ status: 'lock', motivo: 'manual' });
    expect(screen.getByText(/suspenso pela administração da plataforma/i)).toBeTruthy();
    expect(screen.queryByText(/mensalidade da sua assinatura está em atraso/i)).toBeNull();
  });

  it('assinatura cancelada (SAAS-10): avisa que é só consulta e leva a escolher um plano', () => {
    renderBanner({ status: 'cancelled' });
    expect(screen.getByText(/Assinatura cancelada/i)).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: /voltar a assinar/i }));
    expect(navigate).toHaveBeenCalledWith('/admin/assinatura');
  });

  it('modo consulta mostra os dias de atraso e leva ao pagamento', () => {
    renderBanner({ status: 'readonly', daysOverdue: 9 });
    expect(screen.getByText(/9 dias de atraso/i)).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: /pagar agora/i }));
    expect(navigate).toHaveBeenCalledWith('/admin/assinatura?tab=invoices');
  });

  it('aviso de vencida: 1 dia no singular', () => {
    renderBanner({ status: 'warning', daysOverdue: 1 });
    expect(screen.getByText(/venceu há 1 dia\./i)).toBeTruthy();
  });
});
