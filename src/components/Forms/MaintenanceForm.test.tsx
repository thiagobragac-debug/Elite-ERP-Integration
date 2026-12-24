import { act, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

let pecas: () => Promise<{ data: unknown; error: unknown }>;
vi.mock('../../lib/supabase', () => ({
  supabase: {
    from: (tabela: string) => {
      const q: any = {
        select: () => q,
        eq: () => q,
        order: () => q,
        then: (ok: any, falha: any) =>
          (tabela === 'manutencao_frota_itens'
            ? pecas()
            : Promise.resolve({ data: [], error: null })
          ).then(ok, falha),
      };
      return q;
    },
  },
}));
vi.mock('../../contexts/TenantContext', () => ({ useTenant: () => ({ activeTenantId: 't' }) }));
vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({ applyFarmFilter: (q: unknown) => q }),
}));
vi.mock('./ConsumptionCart', () => ({ ConsumptionCart: () => null }));

import { MaintenanceForm } from './MaintenanceForm';

const os = {
  id: 'os1',
  maquina_id: 'm1',
  tipo: 'corretiva',
  descricao: 'vazamento',
  data_inicio: '2026-12-01',
  status: 'open',
  responsavel: 'ZE',
  valor_medidor: null,
  custo_pecas_externas: 0,
  custo_mao_obra: 0,
};
const peca = { id: 'p1', produto_id: 'x', deposito_id: 'd', quantidade: 2, custo_total: 20 };
const salvar = () => fireEvent.click(screen.getByRole('button', { name: /Salvar Alterações/ }));

describe('edição da ordem de serviço', () => {
  const onSubmit = vi.fn();
  beforeEach(() => {
    onSubmit.mockReset().mockResolvedValue(undefined);
  });

  it('não salva enquanto as peças não carregaram (salvar as apagaria)', async () => {
    pecas = async () => ({ data: null, error: { message: 'sem rede' } });
    render(
      <MaintenanceForm isOpen onClose={vi.fn()} actionId={1} onSubmit={onSubmit} initialData={os} />
    );
    await act(async () => {});
    salvar();
    await act(async () => {});
    expect(onSubmit).not.toHaveBeenCalled();
  });

  it('manda como a OS estava ao abrir e as peças que a pessoa viu; toque duplo envia uma vez', async () => {
    pecas = async () => ({ data: [peca], error: null });
    let terminar: () => void = () => {};
    onSubmit.mockImplementation(
      () =>
        new Promise<void>((r) => {
          terminar = r;
        })
    );
    render(
      <MaintenanceForm isOpen onClose={vi.fn()} actionId={1} onSubmit={onSubmit} initialData={os} />
    );
    await act(async () => {});
    // o mesmo botão, dois toques antes de a tela redesenhar
    const botao = screen.getByRole('button', { name: /Salvar Alterações/ });
    act(() => {
      botao.click();
      botao.click();
    });
    await waitFor(() => expect(onSubmit).toHaveBeenCalled());
    await act(async () => terminar());
    expect(onSubmit).toHaveBeenCalledTimes(1);
    expect(onSubmit.mock.calls[0][0]).toMatchObject({
      esperado: { status: 'open', descricao: 'vazamento', custo_mao_obra: 0, valor_medidor: null },
      itens_conhecidos: ['p1'],
      itens: [{ id: 'p1' }],
    });
  });
});
