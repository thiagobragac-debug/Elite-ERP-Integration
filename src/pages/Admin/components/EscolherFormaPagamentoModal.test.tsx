import React from 'react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { render, screen } from '@testing-library/react';

const { rpc } = vi.hoisted(() => ({ rpc: vi.fn() }));
vi.mock('../../../lib/supabase', () => ({ supabase: { rpc } }));

import { EscolherFormaPagamentoModal } from './EscolherFormaPagamentoModal';

const abrir = () =>
  render(
    <EscolherFormaPagamentoModal
      isOpen
      titulo="Plano Recria"
      valor={129.03}
      carregando={false}
      onEscolher={vi.fn()}
      onClose={vi.fn()}
    />
  );

beforeEach(() => rpc.mockReset());

describe('EscolherFormaPagamentoModal (meios ligados pelo dono)', () => {
  it('mostra só os meios que o dono deixou ligados', async () => {
    rpc.mockResolvedValue({ data: { pix: true, boleto: false, cartao: true }, error: null });
    abrir();
    expect(await screen.findByText('Pix')).toBeTruthy();
    expect(screen.queryByText('Boleto')).toBeNull();
    expect(screen.getByText('Cartão de crédito')).toBeTruthy();
  });

  it('se a consulta falhar, mostra todos (a trava de verdade fica na Edge Function)', async () => {
    rpc.mockResolvedValue({ data: null, error: { message: 'falhou' } });
    abrir();
    expect(await screen.findByText('Boleto')).toBeTruthy();
    expect(screen.getByText('Pix')).toBeTruthy();
    expect(screen.getByText('Cartão de crédito')).toBeTruthy();
  });

  it('com todos desligados, avisa em vez de mostrar uma lista vazia', async () => {
    rpc.mockResolvedValue({ data: { pix: false, boleto: false, cartao: false }, error: null });
    abrir();
    expect(await screen.findByText(/Nenhuma forma de pagamento está disponível/)).toBeTruthy();
  });
});
