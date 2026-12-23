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

import { EncerramentoDaContaCard } from './EncerramentoDaContaCard';

const linha = (extra: Record<string, unknown> = {}) => ({
  data: {
    nome: 'Fazenda Boa Vista',
    plano: 'Plano Cria',
    status: 'ativo',
    settings: {},
    exclusao_agendada_para: null,
    ...extra,
  },
});

const abrir = async () => {
  fireEvent.click(
    await screen.findByRole('button', { name: /Cancelar, exportar e encerrar a conta/ })
  );
};

beforeEach(() => {
  rpc.mockReset();
  maybeSingle.mockReset();
  invoke.mockReset();
});

describe('EncerramentoDaContaCard (SAAS-10)', () => {
  it('assinatura ativa: oferece exportar e cancelar; não oferece encerrar a conta', async () => {
    maybeSingle.mockResolvedValue(linha());
    render(<EncerramentoDaContaCard tenantId="t1" />);
    await abrir();
    expect(screen.getByRole('button', { name: /Exportar todos os meus dados/ })).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Cancelar assinatura' })).toBeTruthy();
    expect(screen.queryByRole('button', { name: /Encerrar conta e apagar dados/ })).toBeNull();
  });

  it('cancelar: mostra até quando o acesso vale e os 90 dias, e só cancela ao confirmar', async () => {
    maybeSingle.mockResolvedValue(linha());
    invoke.mockImplementation(async (_f: string, { body }: any) =>
      body.dry_run
        ? {
            data: {
              plano: 'Plano Cria',
              ja_cancelado: false,
              tem_assinatura_paga: true,
              acesso_ate: '2027-01-08T15:00:00Z',
              dados_guardados_ate: '2027-04-08T15:00:00Z',
              faturas_pendentes: 1,
              tem_recorrencia_no_gateway: true,
            },
            error: null,
          }
        : { data: { acesso_ate: '2027-01-08T15:00:00Z' }, error: null }
    );
    render(<EncerramentoDaContaCard tenantId="t1" />);
    await abrir();
    fireEvent.click(screen.getByRole('button', { name: 'Cancelar assinatura' }));
    expect(await screen.findByText(/até 08\/01\/2027/)).toBeTruthy();
    expect(screen.getByText(/90 dias/)).toBeTruthy();
    expect(invoke).toHaveBeenCalledTimes(1);
    expect(invoke.mock.calls[0][1].body).toMatchObject({ tenant_id: 't1', dry_run: true });

    fireEvent.click(screen.getAllByRole('button', { name: 'Cancelar a assinatura' }).pop()!);
    await waitFor(() => expect(invoke).toHaveBeenCalledTimes(2));
    expect(invoke.mock.calls[1][0]).toBe('saas-cancel-subscription');
    expect(invoke.mock.calls[1][1].body).toEqual({ tenant_id: 't1' });
  });

  it('cancelamento já feito: só informa até quando vale, sem botão de cancelar de novo', async () => {
    maybeSingle.mockResolvedValue(linha({ settings: { acesso_ate: '2027-01-08T15:00:00Z' } }));
    render(<EncerramentoDaContaCard tenantId="t1" />);
    await abrir();
    expect(
      screen.getAllByText(/usa o sistema normalmente até 08\/01\/2027/).length
    ).toBeGreaterThan(0);
    expect(screen.queryByRole('button', { name: 'Cancelar assinatura' })).toBeNull();
  });

  it('conta cancelada: só encerra digitando o nome da empresa, e a RPC recebe o nome digitado', async () => {
    maybeSingle.mockResolvedValue(linha({ status: 'cancelado' }));
    rpc.mockResolvedValue({
      data: { exclusao_agendada_para: '2027-02-01T12:00:00Z' },
      error: null,
    });
    render(<EncerramentoDaContaCard tenantId="t1" />);
    await abrir();
    fireEvent.click(screen.getByRole('button', { name: /Encerrar conta e apagar dados/ }));
    const agendar = screen.getByRole('button', {
      name: /Agendar exclusão em 30 dias/,
    }) as HTMLButtonElement;
    expect(agendar.disabled).toBe(true);
    fireEvent.change(screen.getByLabelText(/digite o nome da empresa/), {
      target: { value: 'Fazenda Boa' },
    });
    expect(agendar.disabled).toBe(true);
    fireEvent.change(screen.getByLabelText(/digite o nome da empresa/), {
      target: { value: 'fazenda boa vista' },
    });
    expect(agendar.disabled).toBe(false);
    fireEvent.click(agendar);
    await waitFor(() =>
      expect(rpc).toHaveBeenCalledWith('tenant_agendar_exclusao', { p_nome: 'fazenda boa vista' })
    );
  });

  it('exclusão agendada: mostra a data e deixa desistir', async () => {
    maybeSingle.mockResolvedValue(
      linha({ status: 'cancelado', exclusao_agendada_para: '2027-02-01T12:00:00Z' })
    );
    rpc.mockResolvedValue({ data: { cancelada: true }, error: null });
    render(<EncerramentoDaContaCard tenantId="t1" />);
    await abrir();
    expect(screen.getAllByText(/01\/02\/2027/).length).toBeGreaterThan(0);
    expect(screen.queryByRole('button', { name: /Encerrar conta e apagar dados/ })).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Desistir da exclusão' }));
    await waitFor(() => expect(rpc).toHaveBeenCalledWith('tenant_cancelar_exclusao'));
  });

  it('teste grátis: dá para encerrar a conta, com aviso de que o teste para (SAAS-08)', async () => {
    maybeSingle.mockResolvedValue(linha({ plano: 'Trial 14 dias' }));
    rpc.mockResolvedValue({
      data: { exclusao_agendada_para: '2027-01-22T12:00:00Z' },
      error: null,
    });
    render(<EncerramentoDaContaCard tenantId="t1" />);
    await abrir();
    expect(screen.getByText(/o teste grátis para e a conta fica só para consulta/)).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: /Encerrar conta e apagar dados/ }));
    fireEvent.change(screen.getByRole('textbox'), { target: { value: 'Fazenda Boa Vista' } });
    fireEvent.click(screen.getByRole('button', { name: /Agendar exclusão em 30 dias/ }));
    await waitFor(() =>
      expect(rpc).toHaveBeenCalledWith('tenant_agendar_exclusao', { p_nome: 'Fazenda Boa Vista' })
    );
  });

  it('teste grátis: não há assinatura para cancelar, mas a exportação existe', async () => {
    maybeSingle.mockResolvedValue(linha({ plano: 'Trial 14 dias' }));
    render(<EncerramentoDaContaCard tenantId="t1" />);
    await abrir();
    expect(screen.getByRole('button', { name: /Exportar todos os meus dados/ })).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Cancelar assinatura' })).toBeNull();
  });

  it('exportar chama a Edge tenant-export e mostra o resultado', async () => {
    maybeSingle.mockResolvedValue(linha());
    invoke.mockResolvedValue({
      data: {
        url: 'https://x/y.zip',
        expira_em: '2026-12-15T12:00:00Z',
        tabelas: 12,
        linhas: 3400,
        tamanho_bytes: 2048,
      },
      error: null,
    });
    render(<EncerramentoDaContaCard tenantId="t1" />);
    await abrir();
    fireEvent.click(screen.getByRole('button', { name: /Exportar todos os meus dados/ }));
    expect(await screen.findByText(/Arquivo pronto/)).toBeTruthy();
    expect(invoke).toHaveBeenCalledWith('tenant-export', { body: { tenant_id: 't1' } });
    expect(screen.getByText(/3\.400 linhas em 12 tabelas/)).toBeTruthy();
  });
});
