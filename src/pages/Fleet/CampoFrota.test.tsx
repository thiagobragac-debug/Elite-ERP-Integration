import { beforeEach, describe, expect, it, vi } from 'vitest';
import { act, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { MemoryRouter } from 'react-router-dom';

const saveEntry = vi.fn();
const corrigirGuardado = vi.fn(async (..._a: unknown[]) => 'enviado');
const enviarAbastecimento = vi.fn(async (..._a: unknown[]) => undefined);
let guardados: any[] = [];
let lerCodigo: (c: string) => void = () => {};
const maquinas = [
  { id: 'c1', nome: 'Caminhão', tipo_medidor: 'Odômetro', quilometragem_atual: 185_000 },
  { id: 't1', nome: 'Trator', tipo_medidor: 'Horímetro', horimetro_atual: 4650 },
];
vi.mock('../../lib/supabase', () => ({
  supabase: {
    from: vi.fn(),
    rpc: vi.fn(async () => ({ data: null, error: null })),
    auth: {
      getSession: async () => ({ data: { session: {} } }),
      onAuthStateChange: () => ({ data: { subscription: { unsubscribe: vi.fn() } } }),
    },
  },
}));
vi.mock('./utils/filasFrota', async (original) => ({
  ...(await original<typeof import('./utils/filasFrota')>()),
  enviarAbastecimento: (...a: unknown[]) => enviarAbastecimento(...a),
}));
vi.mock('../../lib/listaComCache', () => ({
  listaComCache: vi.fn(async (chave: string) => ({
    data: chave.startsWith('campo_tanques')
      ? [{ id: 'tq', nome: 'Tanque' }]
      : chave.startsWith('campo_produtos_tanque')
        ? [{ produto_id: 'd', quantidade: 0, produtos: { nome: 'Diesel', custo_medio: 6 } }]
        : [],
  })),
  chaveListaCampo: (...a: unknown[]) => a.join(':'),
}));
vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({ activeTenantId: 't', activeFarmId: 'f', applyFarmFilter: (q: any) => q }),
}));
vi.mock('../../contexts/TenantContext', () => ({
  useTenantCore: () => ({ tenant: null }),
  useTenantProfile: () => ({ userProfile: { full_name: 'João da Silva' } }),
}));
vi.mock('../../hooks/usePermissions', () => ({ usePermissions: () => ({ can: () => true }) }));
vi.mock('./hooks/useFleetControls', () => ({
  useMaquinasOpcoes: () => ({ motorizadas: maquinas }),
}));
vi.mock('./hooks/useOperators', () => ({ useOperators: () => ({ operadores: [] }) }));
vi.mock('./hooks/useUsageLog', () => ({
  useUsageLog: () => ({
    saveEntry,
    isSaving: false,
    opcoes: { lotes: [], pastos: [] },
    corrigirGuardado,
    fila: { itens: guardados, reenviarUm: vi.fn(), enviarTudo: vi.fn(), descartar: vi.fn() },
  }),
}));
vi.mock('../../contexts/ConfirmContext', () => ({ useConfirm: () => ({ confirm: vi.fn() }) }));
vi.mock('./components/DefeitoCampo', () => ({ DefeitoCampo: () => null }));
vi.mock('../../components/Forms/LeitorCodigoBarras', () => ({
  LeitorCodigoBarras: ({ onCodigo }: { onCodigo: (c: string) => void }) => {
    lerCodigo = onCodigo;
    return null;
  },
}));

import { CampoFrota } from './CampoFrota';
import { getTodayStr } from '../../utils/date';

const abrir = (maquina: string) =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <MemoryRouter initialEntries={[`/campo?maquina=${maquina}`]}>
        <CampoFrota />
      </MemoryRouter>
    </QueryClientProvider>
  );

describe('Frota no campo (FRO-01)', () => {
  beforeEach(() => {
    saveEntry.mockReset();
    corrigirGuardado.mockClear();
    enviarAbastecimento.mockClear();
    guardados = [];
    localStorage.clear();
  });

  it('caminhão pede hodômetro em km; trator pede horímetro em horas', () => {
    const { unmount } = abrir('c1');
    fireEvent.click(screen.getByRole('button', { name: /Abastecer/ }));
    expect(screen.getByText(/Hodômetro \(km\), última leitura: 185\.000/)).toBeInTheDocument();
    expect(screen.queryByText(/Horímetro/)).toBeNull();
    unmount();
    abrir('t1');
    fireEvent.click(screen.getByRole('button', { name: /Abastecer/ }));
    expect(screen.getByText(/Horímetro \(h\)/)).toBeInTheDocument();
  });

  it('viagem de 450 km é aceita pelo hodômetro de saída e chegada', async () => {
    abrir('c1');
    fireEvent.click(screen.getByRole('button', { name: /Apontar uso/ }));
    fireEvent.change(screen.getByLabelText('Hodômetro na saída'), { target: { value: '185.000' } });
    fireEvent.change(screen.getByLabelText('Hodômetro na chegada'), {
      target: { value: '185.450' },
    });
    fireEvent.click(screen.getByRole('button', { name: 'Salvar' }));
    await waitFor(() => expect(saveEntry).toHaveBeenCalled());
    expect(saveEntry.mock.calls[0][0]).toMatchObject({
      maquina_id: 'c1',
      uso: 450,
      medidor_inicial: 185_000,
      medidor_final: 185_450,
    });
  });

  it('QR de outra máquina limpa os números digitados; a mesma máquina não', () => {
    abrir('t1');
    fireEvent.click(screen.getByRole('button', { name: /Abastecer/ }));
    const litros = () => screen.getByLabelText('Litros') as HTMLInputElement;
    fireEvent.change(litros(), { target: { value: '80' } });
    act(() => lerCodigo('Trator'));
    expect(litros().value).toBe('80');
    act(() => lerCodigo('Caminhão'));
    expect(litros().value).toBe('');
  });

  it('horas digitadas antes de escolher o caminhão não viram quilômetros', () => {
    abrir('');
    fireEvent.click(screen.getByRole('button', { name: /Apontar uso/ }));
    fireEvent.change(screen.getByLabelText('Horas trabalhadas'), { target: { value: '6' } });
    act(() => lerCodigo('Caminhão'));
    expect((screen.getByLabelText('Ou só os quilômetros rodados') as HTMLInputElement).value).toBe(
      ''
    );
  });

  it('máquina que o aparelho não conhece é avisada e não grava', async () => {
    abrir('outra');
    fireEvent.click(screen.getByRole('button', { name: /Abastecer/ }));
    expect(screen.getByRole('alert').textContent).toMatch(/não está guardada neste aparelho/);
    fireEvent.click(screen.getByRole('button', { name: 'Salvar' }));
    await act(async () => {});
    expect(enviarAbastecimento).not.toHaveBeenCalled();
  });

  it('tanque zerado no sistema deixa lançar, no dia escolhido', async () => {
    localStorage.setItem('frota_campo_tanque', 'tq');
    abrir('t1');
    fireEvent.click(screen.getByRole('button', { name: /Abastecer/ }));
    expect(await screen.findByText(/este tanque está zerado/)).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: 'Ontem' }));
    fireEvent.change(screen.getByLabelText('Litros'), { target: { value: '1.250,00' } });
    fireEvent.change(screen.getByLabelText(/Horímetro \(h\)/), { target: { value: '4660' } });
    fireEvent.click(screen.getByRole('button', { name: 'Salvar' }));
    await waitFor(() => expect(enviarAbastecimento).toHaveBeenCalledTimes(1));
    const { payload } = enviarAbastecimento.mock.calls[0][0] as any;
    expect(payload.itens).toMatchObject([{ produto_id: 'd', deposito_id: 'tq', quantidade: 1250 }]);
    expect(payload.data < getTodayStr()).toBe(true);
  });

  it('o único tanque e o nome da conta já vêm preenchidos: bastam litros e leitura', async () => {
    abrir('t1');
    fireEvent.click(screen.getByRole('button', { name: /Abastecer/ }));
    expect(await screen.findByText('Hoje, Tanque, João da Silva')).toBeInTheDocument();
    await screen.findByText(/tanque está zerado/);
    fireEvent.change(screen.getByLabelText('Litros'), { target: { value: '80' } });
    fireEvent.change(screen.getByLabelText(/Horímetro \(h\)/), { target: { value: '4660' } });
    fireEvent.click(screen.getByRole('button', { name: 'Salvar' }));
    await waitFor(() => expect(enviarAbastecimento).toHaveBeenCalled());
    expect(enviarAbastecimento.mock.calls[0][0]).toMatchObject({
      payload: { responsavel: 'João da Silva', itens: [{ deposito_id: 'tq', quantidade: 80 }] },
    });
    // a próxima vez oferece a máquina a um toque
    fireEvent.click(await screen.findByRole('button', { name: /Abastecer/ }));
    expect(screen.getByRole('group', { name: 'Últimas usadas' })).toBeInTheDocument();
  });

  it('corrigir um apontamento recusado reabre o formulário e mantém o id e os campos do escritório', async () => {
    guardados = [
      {
        id: 'ap1',
        guardadoEm: '2026-12-20T10:00:00Z',
        situacao: 'RECUSADO',
        ultimoErro: 'Período fechado.',
        registro: {
          id: 'ap1',
          maquina_id: 't1',
          data: '2026-11-30',
          uso: 6,
          atividade: 'Colheita',
          operador: 'ZE',
          implemento_id: 'imp',
        },
      },
    ];
    abrir('');
    fireEvent.click(screen.getByRole('button', { name: /Corrigir e reenviar/ }));
    expect((screen.getByLabelText('Horas trabalhadas') as HTMLInputElement).value).toBe('6');
    fireEvent.click(screen.getByRole('button', { name: 'Hoje' }));
    fireEvent.click(screen.getByRole('button', { name: 'Salvar' }));
    await waitFor(() => expect(corrigirGuardado).toHaveBeenCalled());
    expect(corrigirGuardado.mock.calls[0]).toMatchObject([
      'ap1',
      { data: getTodayStr(), uso: 6, atividade: 'Colheita', implemento_id: 'imp' },
    ]);
    expect(saveEntry).not.toHaveBeenCalled();
  });

  it('trator não aceita mais de 24 horas num dia', () => {
    abrir('t1');
    fireEvent.click(screen.getByRole('button', { name: /Apontar uso/ }));
    fireEvent.change(screen.getByLabelText('Horas trabalhadas'), { target: { value: '30' } });
    fireEvent.click(screen.getByRole('button', { name: 'Salvar' }));
    expect(saveEntry).not.toHaveBeenCalled();
  });
});
