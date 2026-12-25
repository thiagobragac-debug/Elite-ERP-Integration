import '@testing-library/jest-dom';
import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { ModoCampo } from './ModoCampo';
import { CHAVES_CAMPO } from '../../lib/modoCampo';

const aviso = vi.hoisted(() => ({ erro: vi.fn() }));
vi.mock('react-hot-toast', () => ({
  default: Object.assign(vi.fn(), { error: aviso.erro, success: vi.fn() }),
}));
const fila = vi.hoisted(() => ({ jobs: [] as unknown[] }));
const listas = vi.hoisted(() => ({ dados: {} as Record<string, unknown[]>, buscas: [] as any[] }));
vi.mock('../../lib/listaComCache', async (orig) => ({
  ...(await orig<object>()),
  // devolve a cópia do aparelho e registra o que a tela pediria ao servidor para guardar nela
  listaComCache: async (chave: string, buscar: () => Promise<unknown>) => {
    listas.buscas.push({ chave, buscar });
    return { data: listas.dados[chave] ?? [], doCache: false, salvoEm: null };
  },
}));
const colunas = vi.hoisted(() => ({ por: {} as Record<string, string> }));
vi.mock('../../lib/supabase', () => ({
  supabase: {
    from: (tabela: string) => {
      const q: any = new Proxy(
        {},
        {
          get: (_t, p) =>
            p === 'then'
              ? (ok: (v: unknown) => unknown) => Promise.resolve({ data: [], error: null }).then(ok)
              : (...a: unknown[]) => {
                  if (p === 'select') {
                    colunas.por[tabela] = String(a[0]);
                  }
                  return q;
                },
        }
      );
      return q;
    },
  },
}));

const conta = vi.hoisted(() => ({ tenant: null as string | null, role: 'SAAS_ADMIN' }));
const acesso = vi.hoisted(() => ({ pode: (_m: string, _a?: string) => true as boolean }));

vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({
    activeTenantId: conta.tenant,
    activeFarmId: conta.tenant ? 'f1' : null,
    isGlobalMode: false,
    applyFarmFilter: (q: unknown) => q,
  }),
}));
vi.mock('../../contexts/TenantContext', () => ({
  useTenantProfile: () => ({ userProfile: { role: conta.role } }),
  useTenantCore: () => ({ tenant: null }),
}));
vi.mock('../../hooks/usePermissions', () => ({ usePermissions: () => ({ can: acesso.pode }) }));
vi.mock('../../contexts/OfflineJobsContext', () => ({
  useOfflineJobs: () => ({ jobs: fila.jobs, pendingCount: 0, rejectedCount: 0, syncing: false }),
}));
vi.mock('./components/CampoPesar', () => ({ CampoPesar: () => <div>pesar um a um</div> }));
vi.mock('../../components/Forms/PastureRelocateForm', () => ({ PastureRelocateForm: () => null }));
vi.mock('../../components/OfflineSync/SituacaoDoPreparo', () => ({
  SituacaoDoPreparo: () => null,
}));
vi.mock('./components/AnimalBaixaModal', () => ({ AnimalBaixaModal: () => null }));

const abrir = () =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <MemoryRouter>
        <ModoCampo />
      </MemoryRouter>
    </QueryClientProvider>
  );

describe('Modo Campo', () => {
  beforeEach(() => {
    conta.tenant = null;
    conta.role = 'SAAS_ADMIN';
    acesso.pode = () => true;
    fila.jobs = [];
    listas.dados = {};
    listas.buscas = [];
    aviso.erro.mockClear();
  });

  const abrirTarefa = async (tarefa: string) => {
    conta.tenant = 't1';
    listas.dados[CHAVES_CAMPO.animaisVivos('t1', 'f1')] = [
      { id: 'm1', brinco: '10', brinco_eletronico: '9820001', sexo: 'M', lote_id: 'l1' },
      { id: 'v1', brinco: '20', brinco_eletronico: '9820002', sexo: 'F', lote_id: 'l1' },
      { id: 'v2', brinco: '30', brinco_eletronico: '9820003', sexo: 'F', lote_id: 'l2' },
    ];
    listas.dados[CHAVES_CAMPO.lotes('t1', 'f1')] = [
      { id: 'l1', nome: 'Matrizes' },
      { id: 'l2', nome: 'Outro' },
    ];
    render(
      <QueryClientProvider client={new QueryClient()}>
        <MemoryRouter initialEntries={[`/campo?tarefa=${tarefa}`]}>
          <ModoCampo />
        </MemoryRouter>
      </QueryClientProvider>
    );
    await screen.findByRole('button', { name: /Brinco 20/ });
  };
  const bastao = (chip: string) => {
    const campo = screen.getByLabelText('Brinco do animal');
    fireEvent.change(campo, { target: { value: chip } });
    fireEvent.keyDown(campo, { key: 'Enter' });
  };

  it('"Nasceu": o bastão não aceita o chip de um macho como mãe', async () => {
    await abrirTarefa('nasceu');
    bastao('9820001');
    expect(screen.getByText('Qual matriz pariu?')).toBeInTheDocument();
    expect(aviso.erro).toHaveBeenCalledWith(expect.stringMatching(/não pode ser a mãe/));
    bastao('9820002');
    await waitFor(() => expect(screen.queryByText('Qual matriz pariu?')).toBeNull());
  });

  it('o bastão respeita o lote escolhido e quem já teve baixa neste aparelho', async () => {
    fila.jobs = [{ kind: 'baixar_animais', state: 'pending', payload: { animalIds: ['m1'] } }];
    await abrirTarefa('tratar');
    bastao('9820001');
    expect(aviso.erro).toHaveBeenLastCalledWith(expect.stringMatching(/já teve a baixa/));
    fireEvent.change(screen.getByLabelText('Filtrar por lote'), { target: { value: 'l1' } });
    bastao('9820003');
    expect(aviso.erro).toHaveBeenLastCalledWith(expect.stringMatching(/outro lote/));
    expect(screen.getByText('Nenhum escolhido')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Continuar' })).toBeDisabled();
    bastao('9820002');
    expect(await screen.findByText('1 escolhido')).toBeInTheDocument();
  });

  it('abrir uma tarefa não apaga o pasto dos lotes guardado pelo preparo do campo', async () => {
    await abrirTarefa('morreu');
    const lotes = listas.buscas.find((b) => b.chave === CHAVES_CAMPO.lotes('t1', 'f1'));
    await lotes.buscar();
    expect(colunas.por.lotes.split(',').map((c) => c.trim())).toEqual(
      expect.arrayContaining(['id', 'nome', 'pasto_id', 'fazenda_id'])
    );
  });

  it.each([
    ['SAAS_ADMIN', /acesse um cliente/],
    ['ADMIN', /Cadastre a fazenda/],
  ])('sem fazenda, %s vê o motivo em vez de tela em branco', (role, texto) => {
    conta.role = role;
    abrir();
    expect(screen.getByText('Nenhuma fazenda aberta')).toBeInTheDocument();
    expect(screen.getByText(texto)).toBeInTheDocument();
  });

  it('escolher e registrar são telas separadas, e voltar não perde os escolhidos', async () => {
    await abrirTarefa('tratar');
    expect(screen.queryByText('Produto do estoque')).toBeNull();
    fireEvent.change(screen.getByLabelText('Filtrar por lote'), { target: { value: 'l1' } });
    fireEvent.click(screen.getByRole('button', { name: 'Marcar os 2 deste lote' }));
    expect(screen.getByText('2 escolhidos')).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: 'Continuar' }));
    expect(await screen.findByLabelText('Produto do estoque')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Registrar em 2 animais' })).toBeInTheDocument();
    expect(screen.queryByLabelText('Brinco do animal')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Voltar' }));
    expect(await screen.findByText('2 escolhidos')).toBeInTheDocument();
  });

  it('trocar de tarefa começa sem os animais da anterior', async () => {
    await abrirTarefa('apartar');
    fireEvent.click(screen.getByRole('button', { name: /Brinco 20/ }));
    expect(screen.getByText('1 escolhido')).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: 'Voltar' }));
    fireEvent.click(await screen.findByRole('link', { name: 'Vacinar ou tratar' }));
    expect(await screen.findByText('Nenhum escolhido')).toBeInTheDocument();
  });

  it('o início mostra as dez tarefas numa tela, agrupadas', () => {
    conta.tenant = 't1';
    abrir();
    expect(screen.getAllByRole('link').map((l) => l.textContent)).toEqual([
      'Pesar',
      'Vacinar ou tratar',
      'Mudar de lote',
      'Mudar de pasto',
      'Nasceu',
      'Morreu',
      'Trato',
      'Cocho',
      'Abastecer',
      'Uso e defeito',
    ]);
    expect(screen.getAllByRole('heading', { level: 2 }).map((h) => h.textContent)).toEqual([
      'No curral',
      'No pasto',
      'Trato e máquina',
    ]);
  });

  it('o início só mostra o que a pessoa pode lançar', () => {
    conta.tenant = 't1';
    acesso.pode = (m) => ['bovinocultura_animais', 'bovinocultura_pesagem'].includes(m);
    const { unmount } = abrir();
    expect(screen.getAllByRole('link').map((l) => l.textContent)).toEqual([
      'Pesar',
      'Nasceu',
      'Morreu',
    ]);
    unmount();
    acesso.pode = (_m, a = 'read') => a === 'read';
    abrir();
    expect(screen.queryByRole('link')).toBeNull();
    expect(screen.getByText(/só de consulta/)).toBeInTheDocument();
  });

  it('Pesar abre a pesagem de um animal por vez', async () => {
    conta.tenant = 't1';
    abrir();
    fireEvent.click(screen.getByRole('link', { name: 'Pesar' }));
    expect(await screen.findByText('pesar um a um')).toBeInTheDocument();
  });
});
