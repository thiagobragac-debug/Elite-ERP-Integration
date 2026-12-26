import { act, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const m = vi.hoisted(() => ({
  inseridos: [] as { tabela: string; linhas: any }[],
  soltar: [] as (() => void)[],
}));

vi.mock('../../../lib/supabase', () => {
  const consulta = (tabela: string) => {
    const q: any = {};
    for (const metodo of ['select', 'eq', 'neq', 'is', 'in', 'order', 'limit', 'range', 'not']) {
      q[metodo] = () => q;
    }
    q.maybeSingle = () => Promise.resolve({ data: null, error: null });
    q.single = q.maybeSingle;
    q.insert = (linhas: any) => {
      m.inseridos.push({ tabela, linhas });
      return new Promise((ok) => {
        m.soltar.push(() => ok({ data: null, error: null }));
      });
    };
    q.then = (ok: any, erro: any) => Promise.resolve({ data: [], error: null }).then(ok, erro);
    return q;
  };
  return {
    supabase: {
      from: consulta,
      rpc: () => Promise.resolve({ data: null, error: null }),
    },
  };
});
vi.mock('../../../contexts/TenantContext', () => ({ useTenant: () => ({ activeTenantId: 't1' }) }));
vi.mock('../../../contexts/ConfirmContext', () => ({
  useConfirm: () => ({ confirm: () => Promise.resolve(true) }),
}));
vi.mock('../../../hooks/useMercado', () => ({ useFonteMercado: () => ({ data: null }) }));
vi.mock('../../../components/AjustesHedgeNoFinanceiro', () => ({
  AjustesHedgeNoFinanceiro: () => null,
}));

import { ContractExecutionModal } from './ContractExecutionModal';

const contrato = (moeda: 'BRL' | 'USD') => ({
  id: 'c1',
  numero_contrato: 'CTR-1',
  status: 'active',
  aprovacao: 'APROVADO',
  valor_total: 1000,
  mecanismo_preco: 'to_fix',
  quantidade: 500,
  unidade: '@',
  moeda,
  objeto: {
    produto: 'Boi gordo',
    quantidade: 500,
    unidade: '@',
    preco: 0,
    moeda,
    mecanismo: 'to_fix',
  },
});

const abrir = async (moeda: 'BRL' | 'USD') => {
  const Tela = ContractExecutionModal as any;
  await act(async () => {
    render(
      <Tela
        contrato={contrato(moeda)}
        isOpen
        podeEscrever
        podeExcluir
        onClose={() => {}}
        onAlterado={() => {}}
      />
    );
  });
};

describe('execução do contrato', () => {
  beforeEach(() => {
    m.inseridos.length = 0;
    m.soltar.length = 0;
  });

  it('T-08: três toques em Fixar gravam uma fixação só', async () => {
    await abrir('BRL');
    fireEvent.change(screen.getAllByPlaceholderText('Qtd (@)')[0], { target: { value: '100' } });
    fireEvent.change(screen.getByPlaceholderText('Preço (R$)'), { target: { value: '300' } });
    const botao = screen.getByRole('button', { name: 'Fixar' });
    await act(async () => {
      fireEvent.click(botao);
      fireEvent.click(botao);
      fireEvent.click(botao);
    });
    expect(m.inseridos.filter((i) => i.tabela === 'contratos_fixacoes')).toHaveLength(1);
    expect(m.inseridos[0].linhas.id).toMatch(/^[0-9a-f-]{36}$/);
    await act(async () => m.soltar.forEach((s) => s()));
    await waitFor(() => expect(screen.getByRole('button', { name: 'Fixar' })).toBeEnabled());
  });

  it('T-07: contrato em dólar pede e mostra os valores em dólar', async () => {
    await abrir('USD');
    expect(screen.getByPlaceholderText('Preço (US$)')).toBeInTheDocument();
    expect(screen.queryByPlaceholderText('Preço (R$)')).toBeNull();
    expect(document.body.textContent).toMatch(/Contrato: US\$ 1\.000,00/);
  });
});
