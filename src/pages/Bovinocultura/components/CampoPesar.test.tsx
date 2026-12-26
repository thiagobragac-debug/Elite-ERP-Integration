import '@testing-library/jest-dom';
import { fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { hojeBrasilia } from '../../../utils/date';
import { CampoPesar } from './CampoPesar';

const m = vi.hoisted(() => ({
  linhas: [] as any[],
  cache: {} as Record<string, any>,
  jobs: [] as any[],
  semSinal: false,
  salvar: vi.fn(),
  mudar: vi.fn(),
  confirmar: vi.fn(),
  erro: vi.fn(),
  descartar: vi.fn(),
  atualizar: vi.fn(),
  balanca: {} as any,
}));
vi.mock('react-hot-toast', () => ({
  default: Object.assign(vi.fn(), { error: m.erro, success: vi.fn() }),
}));
vi.mock('../../../lib/supabase', () => {
  const q: any = new Proxy(
    {},
    {
      get: (_t, p) =>
        p === 'then'
          ? (ok: (v: unknown) => unknown) =>
              Promise.resolve({ data: [{ id: 'p1' }], error: null }).then(ok)
          : (...a: unknown[]) => {
              if (p === 'update') {
                m.atualizar(a[0]);
              }
              return q;
            },
    }
  );
  return { supabase: { from: () => q } };
});
vi.mock('../../../lib/conexao', () => ({
  semSinalAgora: () => m.semSinal,
  lerComSinal: (f: () => Promise<unknown>) =>
    m.semSinal ? Promise.reject(new Error('sem rede')) : f(),
}));
vi.mock('../../../lib/offlineCache', () => ({
  cacheGet: async (k: string) => m.cache[k] ?? null,
  cacheSet: async () => {},
  fmtSalvoEm: () => '24/12, 06:12',
}));
vi.mock('../../../lib/pesagemCampo', () => ({
  buscarAnimaisPesaveis: async (_e: unknown, lote: string) =>
    m.linhas.filter((l) => !lote || l.lote_id === lote),
  montarLinhasPesagem: async (_t: string, a: unknown[]) => ({ linhas: a, invalidos: 0 }),
  buscarAnimalPelaLeitura: async (_e: unknown, t: string) => m.linhas.filter((l) => l.brinco === t),
  chaveCachePesagemAnimais: (_e: unknown, lote: string) => `lista:${lote}`,
}));
vi.mock('../../../lib/offlineJobHandlers', () => ({ salvarPesagens: m.salvar }));
vi.mock('../../../lib/offlineJobs', () => ({ discardJob: m.descartar }));
vi.mock('../../../lib/apartarCampo', () => ({ mudarDeLote: m.mudar }));
vi.mock('../../../contexts/ConfirmContext', () => ({
  useConfirm: () => ({ confirm: m.confirmar }),
}));
vi.mock('../../../contexts/OfflineJobsContext', () => ({
  useOfflineJobs: () => ({ jobs: m.jobs }),
}));
vi.mock('../../../contexts/ScaleContext', () => ({ useScale: () => ({ state: m.balanca }) }));
vi.mock('../../../hooks/useParametrosPecuaria', () => ({
  useParametrosPecuaria: () => ({ pesoBoiGordo: 480, quebraJejumPct: 4 }),
}));
vi.mock('./ScaleConfigModal', () => ({ ScaleConfigModal: () => null }));

const hoje = hojeBrasilia();
const diasAtras = (n: number) =>
  new Date(new Date(`${hoje}T12:00:00Z`).getTime() - n * 86_400_000).toISOString().slice(0, 10);
const animal = (brinco: string, p: object = {}) => ({
  animal_id: `a${brinco}`,
  fazenda_id: 'f1',
  brinco,
  lote_id: 'l1',
  raca: 'Nelore',
  sexo: 'F',
  categoria: 'Novilha',
  lastWeight: 286,
  lastDate: diasAtras(34),
  lastEmJejum: false,
  entrada: '2025-01-01',
  newWeight: '',
  ...p,
});
const onVoltar = vi.fn();
const tela = (etapa = 1) => (
  <MemoryRouter>
    <CampoPesar
      tenantId="t1"
      farmId="f1"
      isGlobalMode={false}
      lotes={[
        { id: 'l1', nome: 'Recria' },
        { id: 'l2', nome: 'Engorda' },
      ]}
      etapa={etapa}
      onAbrir={vi.fn()}
      onVoltar={onVoltar}
      onSalvo={vi.fn()}
    />
  </MemoryRouter>
);
const ler = (brinco: string) => {
  const campo = screen.getByLabelText('Brinco ou chip');
  fireEvent.change(campo, { target: { value: brinco } });
  fireEvent.submit(campo);
};
const pesar = (kg: string) => {
  const campo = screen.getByLabelText('Peso (kg)');
  fireEvent.change(campo, { target: { value: kg } });
  fireEvent.submit(campo);
};

describe('Campo: pesar um animal por vez', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    localStorage.clear();
    m.linhas = [animal('101'), animal('102'), animal('205', { lote_id: 'l2' })];
    m.cache = {};
    m.jobs = [];
    m.semSinal = false;
    m.salvar.mockResolvedValue('saved');
    m.mudar.mockResolvedValue('saved');
    m.confirmar.mockResolvedValue(true);
    m.balanca = { status: 'DISCONNECTED', stableSeq: 0, stableWeight: null, currentWeight: null };
  });

  it('tela larga: a lista de quem falta dá lugar ao peso, e volta depois de salvar', async () => {
    render(tela());
    const lado = () => screen.findByRole('complementary', { name: 'Animais que faltam pesar' });
    expect(within(await lado()).getByText('Por pesar: 3')).toBeInTheDocument();
    fireEvent.change(screen.getByLabelText('Brinco ou chip'), { target: { value: '20' } });
    expect(within(await lado()).getAllByRole('button')).toHaveLength(1);
    fireEvent.click(within(await lado()).getByRole('button', { name: /205/ }));
    expect(screen.queryByRole('complementary')).toBeNull();
    pesar('300');
    expect(within(await lado()).getByText('Por pesar: 2')).toBeInTheDocument();
    expect(within(await lado()).queryByRole('button', { name: /205/ })).toBeNull();
  });

  it('voltar do aparelho fecha o animal aberto; sem animal aberto, sai da tarefa', async () => {
    const { rerender } = render(tela());
    await screen.findByText('0 de 3 pesados');
    ler('101');
    await screen.findByLabelText('Peso (kg)');
    rerender(tela(2));
    rerender(tela(1));
    expect(await screen.findByLabelText('Brinco ou chip')).toBeInTheDocument();
    expect(onVoltar).not.toHaveBeenCalled();
    ler('102');
    await screen.findByLabelText('Peso (kg)');
    rerender(tela(2));
    pesar('300');
    await screen.findByText('1 de 3 pesados');
    expect(onVoltar).not.toHaveBeenCalled();
    rerender(tela(1));
    expect(onVoltar).toHaveBeenCalledTimes(1);
  });

  it('com um peso digitado, os já lançados não abrem: o toque sem querer perderia o peso', async () => {
    render(tela());
    await screen.findByText('0 de 3 pesados');
    ler('101');
    await screen.findByLabelText('Peso (kg)');
    pesar('312');
    await screen.findByText('1 de 3 pesados');
    ler('102');
    const corrigir = await screen.findByRole('button', { name: 'Corrigir' });
    expect(corrigir).toBeEnabled();
    fireEvent.change(await screen.findByLabelText('Peso (kg)'), { target: { value: '300' } });
    expect(corrigir).toBeDisabled();
    fireEvent.submit(screen.getByLabelText('Peso (kg)'));
    expect(await screen.findByText(/Último lançado: brinco 102/)).toBeInTheDocument();
    expect(screen.getAllByRole('button', { name: 'Corrigir' })).toHaveLength(2);
  });

  it('lê o brinco, mostra o ganho, grava e já espera o próximo', async () => {
    render(tela());
    expect(await screen.findByText('0 de 3 pesados')).toBeInTheDocument();
    ler('101');
    expect(await screen.findByText(/último 286 kg/)).toBeInTheDocument();
    fireEvent.change(screen.getByLabelText('Peso (kg)'), { target: { value: '312' } });
    expect(screen.getByText('+26 kg, 0,76 kg por dia')).toBeInTheDocument();
    pesar('312');
    expect(await screen.findByText('1 de 3 pesados')).toBeInTheDocument();
    expect(m.salvar.mock.calls[0][0]).toEqual([
      expect.objectContaining({
        tenant_id: 't1',
        fazenda_id: 'f1',
        animal_id: 'a101',
        peso: 312,
        data_pesagem: hoje,
        tipo: 'ROTINA',
        em_jejum: false,
        origem: 'MANUAL',
      }),
    ]);
    expect(screen.getByText(/Último lançado: brinco 101/)).toBeInTheDocument();
    expect(screen.getByLabelText('Brinco ou chip')).toHaveValue('');
  });

  it('recusa peso fora da faixa e só grava diferença grande depois de confirmar', async () => {
    render(tela());
    await screen.findByText('0 de 3 pesados');
    ler('101');
    await screen.findByLabelText('Peso (kg)');
    pesar('3120');
    expect(m.erro).toHaveBeenCalledWith(expect.stringMatching(/fora do esperado/));
    m.confirmar.mockResolvedValue(false);
    pesar('180');
    await waitFor(() => expect(m.confirmar).toHaveBeenCalled());
    expect(m.salvar).not.toHaveBeenCalled();
  });

  it('se o servidor recusa, o animal e o peso continuam na tela', async () => {
    m.salvar.mockRejectedValue(new Error('Já existe outra pesagem na mesma data'));
    render(tela());
    await screen.findByText('0 de 3 pesados');
    ler('101');
    await screen.findByLabelText('Peso (kg)');
    pesar('312');
    await waitFor(() =>
      expect(m.erro).toHaveBeenCalledWith(
        expect.stringMatching(/não foi gravado: Já existe outra/),
        expect.anything()
      )
    );
    expect(screen.getByLabelText('Peso (kg)')).toHaveValue('312');
    expect(screen.queryByText(/Último lançado/)).toBeNull();
  });

  it('corrige o último já enviado comparando com o peso anterior de verdade', async () => {
    render(tela());
    await screen.findByText('0 de 3 pesados');
    ler('101');
    await screen.findByLabelText('Peso (kg)');
    pesar('321');
    fireEvent.click(await screen.findByRole('button', { name: 'Corrigir' }));
    fireEvent.change(screen.getByLabelText('Peso (kg)'), { target: { value: '312' } });
    expect(screen.getByText('+26 kg, 0,76 kg por dia')).toBeInTheDocument();
    pesar('312');
    await waitFor(() => expect(m.atualizar).toHaveBeenCalledWith({ peso: 312 }));
    expect(m.salvar).toHaveBeenCalledTimes(1);
    expect(await screen.findByText('312 kg')).toBeInTheDocument();
    expect(screen.getByText('1 de 3 pesados')).toBeInTheDocument();
  });

  it('peso guardado sem sinal conta como pesado e a correção troca o guardado', async () => {
    m.semSinal = true;
    m.salvar.mockResolvedValue('queued');
    m.cache['lista:'] = { data: m.linhas, savedAt: '2026-12-24T09:12:00Z' };
    const linha = { tenant_id: 't1', animal_id: 'a101', peso: 321, data_pesagem: hoje };
    m.jobs = [{ id: 'j1', kind: 'pesagens_insert', label: 'x', payload: { rows: [linha] } }];
    render(tela());
    expect(await screen.findByText('1 de 3 pesados')).toBeInTheDocument();
    expect(await screen.findByText(/lista guardada em/)).toBeInTheDocument();
    ler('101');
    fireEvent.click(await screen.findByRole('button', { name: 'Corrigir' }));
    pesar('312');
    await waitFor(() => expect(m.descartar).toHaveBeenCalledWith('j1'));
    expect(m.salvar.mock.calls[0][0]).toEqual([{ ...linha, peso: 312 }]);
    expect(m.atualizar).not.toHaveBeenCalled();
  });

  it('acha o animal de outro lote e avisa de onde ele é', async () => {
    render(tela());
    await screen.findByText('0 de 3 pesados');
    fireEvent.change(screen.getByLabelText('Lote'), { target: { value: 'l1' } });
    expect(await screen.findByText('Recria, 0 de 2 pesados')).toBeInTheDocument();
    ler('205');
    expect(await screen.findByText(/é do lote Engorda/)).toBeInTheDocument();
  });

  it('data que não existe segura os Ajustes: não vira hoje sem avisar', async () => {
    render(tela());
    await screen.findByText('0 de 3 pesados');
    fireEvent.click(screen.getByRole('button', { name: 'Ajustes' }));
    const data = screen.getAllByLabelText(/^Data/)[0];
    fireEvent.change(data, { target: { value: '31/02/2026' } });
    fireEvent.blur(data);
    fireEvent.click(screen.getByRole('button', { name: 'Pronto' }));
    expect(m.erro).toHaveBeenCalledWith(expect.stringMatching(/data não existe/));
    expect(screen.getByText('Ajustes da pesagem')).toBeInTheDocument();
    fireEvent.change(data, { target: { value: '10/02/2026' } });
    fireEvent.blur(data);
    fireEvent.click(screen.getByRole('button', { name: 'Pronto' }));
    expect(await screen.findByText(/10\/02\/2026, sem jejum/)).toBeInTheDocument();
  });

  it('aparta pela faixa de peso dos Ajustes, que continuam ao voltar para a tela', async () => {
    const { unmount } = render(tela());
    await screen.findByText('0 de 3 pesados');
    fireEvent.click(screen.getByRole('button', { name: 'Ajustes' }));
    fireEvent.click(screen.getByRole('button', { name: 'Adicionar faixa de peso' }));
    fireEvent.change(screen.getByLabelText('De (kg)'), { target: { value: '300' } });
    fireEvent.click(screen.getByRole('button', { name: 'Pronto' }));
    expect(m.erro).toHaveBeenCalledWith(expect.stringMatching(/Complete a apartação/));
    fireEvent.change(screen.getByLabelText('Vai para o lote'), { target: { value: 'l2' } });
    fireEvent.click(screen.getByRole('button', { name: 'Pronto' }));
    unmount();
    render(tela());
    expect(await screen.findByText(/com apartação/)).toBeInTheDocument();
    await screen.findByText('0 de 3 pesados');
    ler('101');
    await screen.findByLabelText('Peso (kg)');
    pesar('312');
    expect(await screen.findByText(/foi para Engorda/)).toBeInTheDocument();
    expect(m.mudar).toHaveBeenCalledWith(
      expect.objectContaining({
        animais: [{ id: 'a101', lote_id: 'l1' }],
        destino: { id: 'l2', nome: 'Engorda' },
      })
    );
  });

  it('o peso da balança entra no animal aberto, e não vale para o próximo', async () => {
    const parada = { status: 'CONNECTED', stableSeq: 0, stableWeight: null, currentWeight: null };
    Object.assign(m, { balanca: parada });
    const { rerender } = render(tela());
    await screen.findByText('0 de 3 pesados');
    ler('101');
    await screen.findByLabelText('Peso (kg)');
    Object.assign(m, {
      balanca: { ...parada, stableSeq: 1, stableWeight: 312, currentWeight: 312 },
    });
    rerender(tela());
    await waitFor(() => expect(screen.getByLabelText('Peso (kg)')).toHaveValue('312'));
    fireEvent.submit(screen.getByLabelText('Peso (kg)'));
    await screen.findByText('1 de 3 pesados');
    expect(m.salvar.mock.calls[0][0][0].origem).toBe('BALANCA');
    ler('102');
    expect(await screen.findByLabelText('Peso (kg)')).toHaveValue('');
  });
});
