import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { SEGUEM_CRIACAO } from '../../../hooks/report-handlers';
import { CATALOGO_RELATORIOS } from '../catalogo';
import { ReportViewer } from './ReportViewer';

const m = vi.hoisted(() => ({
  estado: {} as any,
  chamadas: [] as any[],
  refresh: vi.fn(),
  especies: ['bovino'],
}));
vi.mock('../../../hooks/useCriacao', () => ({
  useCriacao: () => ({
    especies: m.especies,
    escolhida: 'ovino',
    especieId: m.especies.length > 1 ? 'ovino' : null,
  }),
}));
vi.mock('../../../contexts/TenantContext', () => ({
  useTenant: () => ({ activeFarmId: null, activeTenantId: 't', userProfile: null }),
}));
vi.mock('../../../hooks/useReportData', () => ({
  LIMITE_EXPORTACAO: 10000,
  avisoExportacaoCortada: 'cortado',
  fetchReportForExport: vi.fn(),
  useReportData: (_id: string, o: any) => {
    m.chamadas.push(o);
    return {
      data: [],
      stats: [],
      columns: [],
      totalCount: 0,
      meta: {},
      ...m.estado,
      refresh: m.refresh,
    };
  },
}));

const abrir = (id: string, periodo?: string) =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <ReportViewer
        report={CATALOGO_RELATORIOS.find((r) => r.id === id)!}
        periodo={periodo}
        onClose={vi.fn()}
      />
    </QueryClientProvider>
  );
const cartao = { label: 'Total em aberto', value: 'R$ 10,00', trend: 'neutral' };

describe('visualizador de relatórios (REL-02, REL-03)', () => {
  beforeEach(() => {
    m.estado = {};
    m.chamadas = [];
    m.especies = ['bovino'];
    m.refresh.mockClear();
  });
  it('falha mostra que não carregou, sem cartões, e não deixa gerar arquivo', () => {
    m.estado = { error: 'sem conexão', stats: [cartao] };
    abrir('contas-pagar');
    expect(screen.getByRole('alert')).toHaveTextContent(
      'Não foi possível carregar este relatório.'
    );
    expect(screen.queryByText('R$ 10,00')).toBeNull();
    expect(screen.getByLabelText('Baixar em PDF')).toBeDisabled();
    fireEvent.click(screen.getByText('Tentar de novo'));
    expect(m.refresh).toHaveBeenCalled();
  });
  it('a busca vai para a consulta, e o resumo geral some quando não descreve as linhas', async () => {
    m.estado = { stats: [cartao] };
    abrir('contas-pagar');
    expect(screen.getByText('Total em aberto')).toBeInTheDocument();
    fireEvent.change(screen.getByRole('searchbox'), { target: { value: 'milho' } });
    await waitFor(() => expect(m.chamadas.at(-1).filters).toEqual({ search: 'milho' }));
    expect(screen.queryByText('Total em aberto')).toBeNull();
  });
  it('mostra o período escolhido e deixa trocar', async () => {
    abrir('contas-pagar', 'custom:2026-01-01:2026-01-31');
    expect(screen.getByText('Período: 01/01/2026 a 31/01/2026')).toBeInTheDocument();
    fireEvent.change(screen.getByLabelText('Período'), { target: { value: 'todos' } });
    await waitFor(() => expect(m.chamadas.at(-1).filters).toEqual({}));
  });
  it('relatório de posição pede uma data; sem período, avisa que é a de hoje', () => {
    abrir('inventario-categoria', 'custom:2026-01-01:2026-01-31');
    expect(m.chamadas.at(-1).filters.dateEnd).toBe('2026-01-31');
    expect(screen.getByText('Posição em')).toBeInTheDocument();
  });
  it('só pergunta a criação na fazenda com mais de uma, e abre na que está em uso', async () => {
    const id = [...SEGUEM_CRIACAO].find((r) => CATALOGO_RELATORIOS.some((c) => c.id === r))!;
    const { unmount } = abrir(id);
    expect(screen.queryByLabelText('Criação')).toBeNull();
    expect(m.chamadas.at(-1).filters).not.toHaveProperty('especieId');
    unmount();
    m.especies = ['bovino', 'ovino'];
    m.estado = { stats: [cartao] };
    abrir(id);
    expect(screen.getByLabelText('Criação')).toHaveValue('ovino');
    expect(m.chamadas.at(-1).filters.especieId).toBe('ovino');
    expect(screen.getByText('Total em aberto')).toBeInTheDocument();
    fireEvent.change(screen.getByLabelText('Criação'), { target: { value: '' } });
    await waitFor(() => expect(m.chamadas.at(-1).filters.especieId).toBe(''));
  });
});
