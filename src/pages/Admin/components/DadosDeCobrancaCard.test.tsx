import React from 'react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { fireEvent, render, screen, waitFor } from '@testing-library/react';

const { rpc, maybeSingle, invoke } = vi.hoisted(() => ({
  rpc: vi.fn(),
  maybeSingle: vi.fn(),
  invoke: vi.fn(),
}));

vi.mock('../../../lib/supabase', () => ({
  supabase: {
    from: () => ({ select: () => ({ eq: () => ({ maybeSingle }) }) }),
    rpc,
    functions: { invoke },
  },
}));
vi.mock('react-hot-toast', () => ({ default: { success: vi.fn(), error: vi.fn() } }));

import { DadosDeCobrancaCard } from './DadosDeCobrancaCard';

beforeEach(() => {
  rpc.mockReset();
  invoke.mockReset();
  invoke.mockResolvedValue({ data: {}, error: null });
  maybeSingle.mockReset();
});

describe('DadosDeCobrancaCard (SAAS-14)', () => {
  it('sem CPF/CNPJ salvo: avisa, abre o formulário e diz ao pai que falta o documento', async () => {
    maybeSingle.mockResolvedValue({ data: { document: null, email: null, settings: {} } });
    const aoCarregar = vi.fn();
    render(<DadosDeCobrancaCard tenantId="t1" aoCarregar={aoCarregar} />);
    expect(await screen.findByText(/Falta o CPF ou CNPJ/)).toBeTruthy();
    expect(screen.getByLabelText(/CPF ou CNPJ/)).toBeTruthy();
    expect(aoCarregar).toHaveBeenCalledWith(false);
  });

  it('com CPF/CNPJ válido salvo: fica recolhido e diz ao pai que está tudo certo', async () => {
    maybeSingle.mockResolvedValue({
      data: { document: '52998224725', email: 'a@b.com', settings: {} },
    });
    const aoCarregar = vi.fn();
    render(<DadosDeCobrancaCard tenantId="t1" aoCarregar={aoCarregar} />);
    expect(await screen.findByText('CPF/CNPJ informado')).toBeTruthy();
    expect(screen.queryByLabelText(/CPF ou CNPJ/)).toBeNull();
    expect(aoCarregar).toHaveBeenCalledWith(true);
  });

  it('documento inválido não chama o servidor e mostra o motivo', async () => {
    maybeSingle.mockResolvedValue({ data: { document: null, email: null, settings: {} } });
    render(<DadosDeCobrancaCard tenantId="t1" />);
    const campo = await screen.findByLabelText(/CPF ou CNPJ/);
    fireEvent.change(campo, { target: { value: '111.111.111-11' } });
    fireEvent.click(screen.getByRole('button', { name: /Salvar dados de cobrança/ }));
    expect(await screen.findByText('Informe um CPF ou CNPJ válido.')).toBeTruthy();
    expect(rpc).not.toHaveBeenCalled();
  });

  it('documento válido: salva pela RPC só com dígitos, recolhe e avisa o pai', async () => {
    maybeSingle.mockResolvedValue({ data: { document: null, email: null, settings: {} } });
    rpc.mockResolvedValue({ data: {}, error: null });
    const aoCarregar = vi.fn();
    render(<DadosDeCobrancaCard tenantId="t1" aoCarregar={aoCarregar} />);
    const campo = await screen.findByLabelText(/CPF ou CNPJ/);
    fireEvent.change(campo, { target: { value: '529.982.247-25' } });
    fireEvent.click(screen.getByRole('button', { name: /Salvar dados de cobrança/ }));
    await waitFor(() => expect(rpc).toHaveBeenCalledTimes(1));
    expect(rpc).toHaveBeenCalledWith(
      'tenant_atualizar_dados_cobranca',
      expect.objectContaining({ p_document: '52998224725', p_tenant: 't1', p_endereco: null })
    );
    await waitFor(() => expect(aoCarregar).toHaveBeenLastCalledWith(true));
    expect(await screen.findByText('CPF/CNPJ informado')).toBeTruthy();
  });

  it('erro do servidor não recolhe nem avisa o pai que deu certo', async () => {
    maybeSingle.mockResolvedValue({ data: { document: null, email: null, settings: {} } });
    rpc.mockResolvedValue({ data: null, error: { message: 'Informe um CPF ou CNPJ válido.' } });
    const aoCarregar = vi.fn();
    render(<DadosDeCobrancaCard tenantId="t1" aoCarregar={aoCarregar} />);
    const campo = await screen.findByLabelText(/CPF ou CNPJ/);
    fireEvent.change(campo, { target: { value: '529.982.247-25' } });
    fireEvent.click(screen.getByRole('button', { name: /Salvar dados de cobrança/ }));
    await waitFor(() => expect(rpc).toHaveBeenCalled());
    expect(aoCarregar).not.toHaveBeenCalledWith(true);
    expect(screen.getByLabelText(/CPF ou CNPJ/)).toBeTruthy();
  });

  it('celular com DDD vai na RPC (dentro de p_endereco) e celular inválido não salva', async () => {
    maybeSingle.mockResolvedValue({ data: { document: null, email: null, settings: {} } });
    rpc.mockResolvedValue({ data: {}, error: null });
    render(<DadosDeCobrancaCard tenantId="t1" />);
    fireEvent.change(await screen.findByLabelText(/CPF ou CNPJ/), {
      target: { value: '529.982.247-25' },
    });
    fireEvent.change(screen.getByLabelText(/Celular com DDD/), { target: { value: '123' } });
    fireEvent.click(screen.getByRole('button', { name: /Salvar dados de cobrança/ }));
    expect(await screen.findByText('Informe o celular com DDD (11 dígitos).')).toBeTruthy();
    expect(rpc).not.toHaveBeenCalled();
    fireEvent.change(screen.getByLabelText(/Celular com DDD/), {
      target: { value: '(62) 99999-8888' },
    });
    fireEvent.click(screen.getByRole('button', { name: /Salvar dados de cobrança/ }));
    await waitFor(() => expect(rpc).toHaveBeenCalledTimes(1));
    expect(rpc).toHaveBeenCalledWith(
      'tenant_atualizar_dados_cobranca',
      expect.objectContaining({ p_endereco: { celular: '62999998888' } })
    );
    // depois de salvar, o celular segue para o cliente que já existe no gateway
    await waitFor(() =>
      expect(invoke).toHaveBeenCalledWith('saas-sync-cliente', { body: { tenant_id: 't1' } })
    );
  });
});
