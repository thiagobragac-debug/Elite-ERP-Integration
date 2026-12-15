import { render, screen, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const { rpc } = vi.hoisted(() => ({ rpc: vi.fn() }));
vi.mock('../../../lib/supabase', () => ({ supabase: { rpc } }));

import { UsoDoEstoqueCard } from './UsoDoEstoqueCard';

beforeEach(() => rpc.mockReset());

describe('UsoDoEstoqueCard', () => {
  it('mostra uso x limite e o aviso a 90%', async () => {
    rpc.mockResolvedValue({
      data: {
        plano: 'Plano Cria',
        depositos: { usados: 3, limite: 3, aviso: true },
        produtos: { usados: 10, limite: 300, aviso: false },
      },
      error: null,
    });
    render(<UsoDoEstoqueCard tenantId="t1" />);
    expect(await screen.findByText(/limite atingido/)).toBeTruthy();
    expect(rpc).toHaveBeenCalledWith('fn_saas_uso_estoque', { p_tenant: 't1' });
    expect(screen.getByText('10 de 300')).toBeTruthy();
  });

  it('não mostra nada quando o plano não limita', async () => {
    rpc.mockResolvedValue({
      data: { depositos: { usados: 1, limite: 0 }, produtos: { usados: 1, limite: 0 } },
      error: null,
    });
    const { container } = render(<UsoDoEstoqueCard tenantId="t1" />);
    await waitFor(() => expect(rpc).toHaveBeenCalled());
    expect(container.innerHTML).toBe('');
  });

  it('erro da função (ainda não publicada) não quebra a tela', async () => {
    rpc.mockResolvedValue({ data: null, error: { message: 'function does not exist' } });
    const { container } = render(<UsoDoEstoqueCard tenantId="t1" />);
    await waitFor(() => expect(rpc).toHaveBeenCalled());
    expect(container.innerHTML).toBe('');
  });
});
