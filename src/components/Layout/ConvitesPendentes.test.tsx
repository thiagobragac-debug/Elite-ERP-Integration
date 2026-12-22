import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { ConvitesPendentes } from './ConvitesPendentes';

const rpc = vi.fn();
vi.mock('../../lib/supabase', () => ({ supabase: { rpc: (...a: unknown[]) => rpc(...a) } }));
vi.mock('react-hot-toast', () => ({ default: { success: vi.fn(), error: vi.fn() } }));

describe('ConvitesPendentes', () => {
  beforeEach(() => rpc.mockReset());

  it('não mostra nada quando o servidor ainda não tem a função', async () => {
    rpc.mockResolvedValue({ data: null, error: { code: 'PGRST202' } });
    const { container } = render(<ConvitesPendentes ativo />);
    await waitFor(() => expect(rpc).toHaveBeenCalled());
    expect(container).toBeEmptyDOMElement();
  });

  it('só entra na organização quando a pessoa aceita', async () => {
    rpc.mockResolvedValueOnce({
      data: [{ id: 'c1', organizacao: 'Fazenda Boa Vista', papel: 'USER' }],
      error: null,
    });
    rpc.mockResolvedValueOnce({ error: null });
    render(<ConvitesPendentes ativo />);
    fireEvent.click(await screen.findByRole('button', { name: 'Aceitar' }));
    await waitFor(() => expect(screen.queryByText('Fazenda Boa Vista')).toBeNull());
    expect(rpc).toHaveBeenLastCalledWith('responder_convite', { p_id: 'c1', p_aceitar: true });
  });
});
