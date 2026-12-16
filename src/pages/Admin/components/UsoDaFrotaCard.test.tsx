import { render, screen, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const { rpc } = vi.hoisted(() => ({ rpc: vi.fn() }));
vi.mock('../../../lib/supabase', () => ({ supabase: { rpc } }));

import { UsoDaFrotaCard } from './UsoDaFrotaCard';

beforeEach(() => rpc.mockReset());

describe('UsoDaFrotaCard', () => {
  it('mostra uso x limite e avisa no limite', async () => {
    rpc.mockResolvedValue({
      data: { plano: 'X', maquinas: { usados: 5, limite: 5 } },
      error: null,
    });
    render(<UsoDaFrotaCard tenantId="t1" />);
    expect(await screen.findByText(/Limite atingido/)).toBeTruthy();
    expect(rpc).toHaveBeenCalledWith('fn_saas_uso_frota', { p_tenant: 't1' });
    expect(screen.getByText('5 de 5')).toBeTruthy();
  });

  it('não mostra nada quando o plano não limita', async () => {
    rpc.mockResolvedValue({ data: { maquinas: { usados: 9, limite: 0 } }, error: null });
    const { container } = render(<UsoDaFrotaCard tenantId="t1" />);
    await waitFor(() => expect(rpc).toHaveBeenCalled());
    expect(container.innerHTML).toBe('');
  });

  it('erro da função não quebra a tela', async () => {
    rpc.mockResolvedValue({ data: null, error: { message: 'function does not exist' } });
    const { container } = render(<UsoDaFrotaCard tenantId="t1" />);
    await waitFor(() => expect(rpc).toHaveBeenCalled());
    expect(container.innerHTML).toBe('');
  });
});
