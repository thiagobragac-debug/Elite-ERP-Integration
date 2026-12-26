import { render, screen, fireEvent } from '@testing-library/react';
import '@testing-library/jest-dom';
import { MemoryRouter } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { PendenciasDeEnvio, PendenciasDeEnvioProvider } from '../OfflineSync/PendenciasDeEnvio';
import { BarraInferior } from './BarraInferior';
import { lerEntrada } from '../../lib/entradaDoAparelho';

const m = vi.hoisted(() => ({
  semSinal: false,
  jobs: [] as any[],
  frota: [] as any[],
  syncNow: vi.fn(),
  frotaEnviar: vi.fn(),
  descartar: vi.fn(),
  pode: (_m: string, _a?: string) => true as boolean,
}));
vi.mock('../../lib/conexao', () => ({
  useServidorLento: () => false,
  useSemSinal: () => m.semSinal,
  conferirSinal: vi.fn(async () => {}),
  fetchQueObservaOSinal: fetch,
}));
vi.mock('../../contexts/OfflineJobsContext', () => ({
  useOfflineJobs: () => ({ jobs: m.jobs, syncing: false, syncNow: m.syncNow }),
}));
vi.mock('../OfflineSync/useFilasDaFrota', () => ({
  useFilasDaFrota: () => ({ itens: m.frota, enviarTudo: m.frotaEnviar }),
}));
vi.mock('../../contexts/ConfirmContext', () => ({
  useConfirm: () => ({ confirm: async () => true }),
}));
vi.mock('../../contexts/TenantContext', () => ({ useTenantCore: () => ({ tenant: null }) }));
vi.mock('../../hooks/usePermissions', () => ({ usePermissions: () => ({ can: m.pode }) }));
vi.mock('../../contexts/ThemeContext', () => ({
  useTheme: () => ({ theme: 'dark', toggleTheme: vi.fn() }),
}));

const job = (p: object = {}) => ({
  id: 'j1',
  label: 'Baixa · 1 animal(is)',
  createdAt: '2026-12-20T10:00:00Z',
  attempts: 0,
  state: 'pending',
  ...p,
});
const daFrota = (p: object = {}) => ({
  id: 'f1',
  titulo: 'Abastecimento de Trator',
  feitoEm: '2026-12-20T09:00:00Z',
  tentativas: 1,
  recusado: false,
  reenviar: vi.fn(),
  descartar: m.descartar,
  ...p,
});

const abrir = (rota = '/painel', soCampo = false) =>
  render(
    <MemoryRouter initialEntries={[rota]}>
      <PendenciasDeEnvioProvider>
        <PendenciasDeEnvio />
        <BarraInferior onAbrirMenu={vi.fn()} menuAberto={false} soCampo={soCampo} />
      </PendenciasDeEnvioProvider>
    </MemoryRouter>
  );

describe('central única de pendências (UX-07)', () => {
  beforeEach(() => {
    m.semSinal = false;
    m.jobs = [];
    m.frota = [];
    m.pode = () => true;
    vi.clearAllMocks();
  });

  it('com sinal e nada guardado não mostra faixa', () => {
    abrir();
    expect(screen.queryByTestId('pendencias-envio')).not.toBeInTheDocument();
  });

  it('sem sinal, um aviso só e sem jargão', () => {
    m.semSinal = true;
    abrir();
    expect(screen.getAllByRole('status')).toHaveLength(1);
    expect(screen.getByRole('status')).toHaveTextContent(
      'Sem sinal. Os lançamentos de campo ficam guardados neste aparelho.'
    );
  });

  it('soma curral e máquinas na mesma lista, a mais antiga primeiro', () => {
    m.jobs = [job()];
    m.frota = [daFrota()];
    abrir();
    expect(screen.getByRole('status')).toHaveTextContent('2 lançamentos aguardando envio');
    fireEvent.click(screen.getByRole('button', { name: /Pendências de envio: 2/ }));
    const linhas = screen.getAllByRole('listitem').map((l) => l.textContent);
    expect(linhas[0]).toContain('Abastecimento de Trator');
    expect(linhas[1]).toContain('Baixa · 1 animal');
    fireEvent.click(screen.getByRole('button', { name: 'Enviar agora' }));
    expect(m.syncNow).toHaveBeenCalled();
    expect(m.frotaEnviar).toHaveBeenCalled();
  });

  it('recusado mostra o motivo e só some se a pessoa descartar', async () => {
    m.frota = [daFrota({ recusado: true, motivo: 'Tanque sem saldo' })];
    abrir();
    expect(screen.getByRole('status')).toHaveTextContent('1 recusado');
    fireEvent.click(screen.getByRole('button', { name: /Pendências de envio: 1/ }));
    expect(screen.getByText(/Tanque sem saldo/)).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: 'Descartar' }));
    await vi.waitFor(() => expect(m.descartar).toHaveBeenCalled());
  });

  it('no Modo Campo a faixa não repete o aviso que a tela já dá', () => {
    m.semSinal = true;
    abrir('/rebanho/campo');
    expect(screen.queryByRole('status')).not.toBeInTheDocument();
  });
});

describe('barra inferior do celular (UX-04)', () => {
  beforeEach(() => {
    m.jobs = [];
    m.frota = [];
    m.semSinal = false;
  });
  const capataz = (mod: string, acao = 'read') =>
    /^(bovinocultura|logistica|frota)/.test(mod) &&
    !/compras|romaneios|fretes/.test(mod) &&
    ['read', 'write'].includes(acao);

  const nomes = () =>
    [...screen.getByRole('navigation', { name: 'Atalhos' }).children].map((e) => e.textContent);

  it('capataz: Campo, Pendências e Menu, sem um segundo botão para lançar', () => {
    m.pode = capataz;
    abrir();
    expect(nomes()).toEqual(['Campo', 'Pendências', 'Menu']);
    expect(screen.getByRole('link', { name: 'Campo' })).toHaveAttribute('href', '/rebanho/campo');
  });

  it('com o Campo na tela inteira, "Sistema completo" é a saída e o aparelho lembra a escolha', () => {
    localStorage.clear();
    m.pode = () => true;
    // computador: o menu volta, e a pessoa continua no Campo
    const noComputador = abrir('/rebanho/campo', true);
    expect(screen.getByRole('link', { name: 'Sistema completo' })).toHaveAttribute(
      'href',
      '/rebanho/campo'
    );
    noComputador.unmount();
    const original = window.matchMedia;
    window.matchMedia = () =>
      ({
        matches: true,
        addEventListener: () => {},
        removeEventListener: () => {},
      }) as unknown as MediaQueryList;
    const { unmount } = abrir('/rebanho/campo', true);
    expect(nomes()).toEqual(['Campo', 'Pendências', 'Tela clara', 'Sistema completo']);
    const sair = screen.getByRole('link', { name: 'Sistema completo' });
    expect(sair).toHaveAttribute('href', '/painel');
    fireEvent.click(sair);
    expect(lerEntrada()).toBe('completo');
    unmount();
    m.pode = capataz;
    abrir('/rebanho/campo', true);
    expect(screen.getByRole('link', { name: 'Sistema completo' })).toHaveAttribute(
      'href',
      '/rebanho/animal'
    );
    window.matchMedia = original;
  });

  it('dono da fazenda continua com o Início', () => {
    m.pode = () => true;
    abrir();
    expect(nomes()).toEqual(['Início', 'Campo', 'Pendências', 'Menu']);
  });

  it('tratorista vai direto às tarefas de máquina', () => {
    m.pode = (mod) => mod.startsWith('frota');
    abrir();
    expect(screen.getByRole('link', { name: 'Campo' })).toHaveAttribute('href', '/frota/campo');
  });

  it('quem só cuida do financeiro ou só consulta o rebanho não vê Campo', () => {
    m.pode = (mod) => mod.startsWith('financeiro');
    const { unmount } = abrir();
    expect(nomes()).toEqual(['Início', 'Pendências', 'Menu']);
    unmount();
    m.pode = (mod, acao = 'read') => mod.startsWith('bovinocultura') && acao === 'read';
    abrir();
    expect(screen.queryByRole('link', { name: 'Campo' })).not.toBeInTheDocument();
  });
});
