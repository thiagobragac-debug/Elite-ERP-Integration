import '@testing-library/jest-dom';
import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { ModoCampo } from './ModoCampo';
import { chaveListaCampo } from '../../lib/listaComCache';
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
vi.mock('../../components/Campo/EsteAparelho', () => ({ EsteAparelho: () => null }));
vi.mock('../../components/OfflineSync/SituacaoDoPreparo', () => ({
  SituacaoDoPreparo: () => null,
}));
const manejo = vi.hoisted(() => ({ feitos: [] as any[][] }));
const envio = vi.hoisted(() => ({ feitos: [] as any[] }));
vi.mock('../../lib/offlineJobHandlers', async (orig) => ({
  ...(await orig<object>()),
  enfileirarOuExecutar: async (kind: string, ctx: any) => {
    envio.feitos.push({ kind, ...ctx });
    return 'saved';
  },
  salvarManejoSanitario: async (itens: any[]) => {
    manejo.feitos.push(itens);
    return 'saved';
  },
}));
const parto = vi.hoisted(() => ({ feitos: [] as any[] }));
vi.mock('../../lib/partoCampo', () => ({
  registrarPartoCampo: async (p: unknown) => {
    parto.feitos.push(p);
    return 'saved';
  },
}));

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
    envio.feitos = [];
    manejo.feitos = [];
    parto.feitos = [];
    localStorage.clear();
    aviso.erro.mockClear();
  });

  const abrirTarefa = async (tarefa: string, do20: object = {}) => {
    conta.tenant = 't1';
    listas.dados[CHAVES_CAMPO.animaisVivos('t1', 'f1')] = [
      { id: 'm1', brinco: '10', brinco_eletronico: '9820001', sexo: 'M', lote_id: 'l1' },
      { id: 'v1', brinco: '20', brinco_eletronico: '9820002', sexo: 'F', lote_id: 'l1', ...do20 },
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
  it('aberta por "O que fazer hoje": só os animais da linha, e todos num toque', async () => {
    conta.tenant = 't1';
    listas.dados[CHAVES_CAMPO.animaisVivos('t1', 'f1')] = [
      { id: 'v1', brinco: '20', sexo: 'F', lote_id: 'l1' },
      { id: 'v2', brinco: '30', sexo: 'F', lote_id: 'l1' },
    ];
    const hoje = { titulo: 'Aftosa', ids: ['v2'], item: { id: 'i1', nome: 'Aftosa' } };
    render(
      <QueryClientProvider client={new QueryClient()}>
        <MemoryRouter
          initialEntries={[{ pathname: '/campo', search: '?tarefa=tratar', state: { hoje } }]}
        >
          <ModoCampo />
        </MemoryRouter>
      </QueryClientProvider>
    );
    await screen.findByRole('button', { name: /Brinco 30/ });
    expect(screen.queryByRole('button', { name: /Brinco 20/ })).toBeNull();
    expect(screen.getByText('Aftosa: 1 animal na lista de hoje.')).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: 'Mostrar todos os animais' }));
    expect(await screen.findByRole('button', { name: /Brinco 20/ })).toBeInTheDocument();
  });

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

  it('"Morreu": toca no animal, toca na causa e registra', async () => {
    await abrirTarefa('morreu');
    fireEvent.click(screen.getByRole('button', { name: /Brinco 20/ }));
    fireEvent.click(await screen.findByRole('button', { name: 'Registrar morte' }));
    expect(aviso.erro).toHaveBeenLastCalledWith('Escolha a causa.');
    fireEvent.click(screen.getByRole('button', { name: 'Raio' }));
    fireEvent.click(screen.getByRole('button', { name: 'Registrar morte' }));
    await waitFor(() => expect(envio.feitos).toHaveLength(1));
    expect(envio.feitos[0]).toMatchObject({
      kind: 'baixar_animais',
      payload: { animalIds: ['v1'], tipo: 'MORTE', causa: 'Raio', valor: null, pesoKg: null },
    });
    expect(envio.feitos[0].payload.chave).toBe(envio.feitos[0].chave);
  });

  describe('Vacinar', () => {
    const chaveProdutos = chaveListaCampo(
      'carrinho_produtos',
      't1',
      'bovinocultura_sanidade',
      'consumption'
    );
    const tratarUm = async (brinco: RegExp) => {
      fireEvent.click(await screen.findByRole('button', { name: brinco }));
      fireEvent.click(screen.getByRole('button', { name: 'Continuar' }));
      await screen.findByRole('option', { name: 'Vacina Aftosa' });
    };

    it('o produto traz o resto, e no próximo animal já vem tudo preenchido', async () => {
      listas.dados[chaveProdutos] = [
        { id: 'p1', nome: 'Vacina Aftosa', unidade: 'ml', carencia_abate_dias: 21 },
        { id: 'p2', nome: 'Terramicina', unidade: 'ml', carencia_abate_dias: null },
      ];
      await abrirTarefa('tratar');
      await tratarUm(/Brinco 20/);
      fireEvent.change(screen.getByLabelText('Produto do estoque'), { target: { value: 'p1' } });
      expect(screen.getByText('Vacina, carência de 21 dias')).toBeInTheDocument();
      fireEvent.change(screen.getByLabelText(/^Dose/), { target: { value: '5 ml' } });
      fireEvent.click(screen.getByRole('button', { name: 'Registrar em 1 animal' }));
      await waitFor(() => expect(manejo.feitos).toHaveLength(1));
      // continua na tarefa, sem ninguém marcado
      expect(await screen.findByText('Nenhum escolhido')).toBeInTheDocument();
      await tratarUm(/Brinco 30/);
      fireEvent.click(screen.getByRole('button', { name: 'Registrar em 1 animal' }));
      await waitFor(() => expect(manejo.feitos).toHaveLength(2));
      expect(manejo.feitos.map((x) => x[0])).toMatchObject([
        {
          animal_id: 'v1',
          produto_id: 'p1',
          dose: '5 ml',
          tipo: 'vacina',
          carencia_abate_dias: 21,
        },
        {
          animal_id: 'v2',
          produto_id: 'p1',
          dose: '5 ml',
          tipo: 'vacina',
          carencia_abate_dias: 21,
        },
      ]);
    });

    it('sem produto diz isso, e voltar para marcar outro animal não perde o que foi preenchido', async () => {
      listas.dados[chaveProdutos] = [
        { id: 'p1', nome: 'Vacina Aftosa', unidade: 'ml', carencia_abate_dias: 21 },
      ];
      await abrirTarefa('tratar');
      await tratarUm(/Brinco 20/);
      fireEvent.click(screen.getByRole('button', { name: 'Registrar em 1 animal' }));
      expect(aviso.erro).toHaveBeenLastCalledWith('Escolha o produto.');
      fireEvent.change(screen.getByLabelText('Produto do estoque'), { target: { value: 'p1' } });
      fireEvent.change(screen.getByLabelText(/^Dose/), { target: { value: '-5 ml' } });
      fireEvent.click(screen.getByRole('button', { name: 'Registrar em 1 animal' }));
      expect(aviso.erro).toHaveBeenLastCalledWith(expect.stringMatching(/^A dose não pode/));
      expect(manejo.feitos).toHaveLength(0);
      fireEvent.change(screen.getByLabelText(/^Dose/), { target: { value: '5 ml' } });
      fireEvent.click(screen.getByRole('button', { name: 'Voltar' }));
      await tratarUm(/Brinco 30/);
      expect(screen.getByLabelText(/^Dose/)).toHaveValue('5 ml');
      expect(screen.getByRole('button', { name: 'Registrar em 2 animais' })).toBeInTheDocument();
    });

    it('trocar o produto apaga a dose do anterior, e sem carência no cadastro avisa', async () => {
      listas.dados[chaveProdutos] = [
        { id: 'p1', nome: 'Vacina Aftosa', unidade: 'ml', carencia_abate_dias: 21 },
        { id: 'p2', nome: 'Terramicina', unidade: 'ml', carencia_abate_dias: null },
      ];
      await abrirTarefa('tratar');
      await tratarUm(/Brinco 20/);
      fireEvent.change(screen.getByLabelText('Produto do estoque'), { target: { value: 'p1' } });
      fireEvent.change(screen.getByLabelText(/^Dose/), { target: { value: '5 ml' } });
      fireEvent.change(screen.getByLabelText('Produto do estoque'), { target: { value: 'p2' } });
      expect(screen.getByLabelText(/^Dose/)).toHaveValue('');
      expect(screen.getByText(/sem carência no cadastro/)).toBeVisible();
      expect(screen.getByLabelText('Carência de abate (dias)')).toBeVisible();
      expect(screen.getByLabelText('O que é')).toHaveValue('tratamento');
    });
  });

  it('"Mudar de lote": toca no lote e confirma; o lote onde já estão não é oferecido', async () => {
    await abrirTarefa('apartar');
    fireEvent.click(screen.getByRole('button', { name: /Brinco 20/ }));
    fireEvent.click(screen.getByRole('button', { name: 'Continuar' }));
    expect(await screen.findByRole('button', { name: /Matrizes.*já está aqui/ })).toBeDisabled();
    fireEvent.click(screen.getByRole('button', { name: 'Outro' }));
    fireEvent.click(screen.getByRole('button', { name: 'Mudar 1 animal para Outro' }));
    await waitFor(() => expect(envio.feitos).toHaveLength(1));
  });

  it('"Mudar de lote": quem está em quarentena aparece com o motivo e não é marcado', async () => {
    await abrirTarefa('apartar', { status: 'QUARENTENA' });
    expect(screen.getByRole('button', { name: /Brinco 20.*em quarentena/ })).toBeDisabled();
    bastao('9820002');
    expect(aviso.erro).toHaveBeenLastCalledWith(expect.stringMatching(/está em quarentena/));
    fireEvent.change(screen.getByLabelText('Filtrar por lote'), { target: { value: 'l1' } });
    fireEvent.click(screen.getByRole('button', { name: 'Marcar o animal deste lote' }));
    expect(screen.getByText('1 escolhido')).toBeInTheDocument();
  });

  it('"Nasceu": voltar troca a matriz, e brinco de outro animal da fazenda é recusado na hora', async () => {
    await abrirTarefa('nasceu');
    fireEvent.click(screen.getByRole('button', { name: /Brinco 20/ }));
    fireEvent.click(await screen.findByRole('button', { name: 'Voltar' }));
    fireEvent.click(await screen.findByRole('button', { name: /Brinco 30/ }));
    expect(await screen.findByText('Matriz 30')).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: 'Macho' }));
    fireEvent.change(screen.getByLabelText(/^Brinco \(/), { target: { value: ' 10 ' } });
    fireEvent.click(screen.getByRole('button', { name: 'Registrar nascimento' }));
    expect(aviso.erro).toHaveBeenLastCalledWith(expect.stringMatching(/brinco 10 já é de outro/));
    fireEvent.change(screen.getByLabelText(/^Brinco \(/), { target: { value: '11' } });
    fireEvent.click(screen.getByRole('button', { name: 'Registrar nascimento' }));
    await waitFor(() => expect(parto.feitos).toHaveLength(1));
  });

  it('"Morreu": peso fora da faixa é recusado na hora, não some nem vai errado', async () => {
    await abrirTarefa('morreu');
    fireEvent.click(screen.getByRole('button', { name: /Brinco 20/ }));
    fireEvent.click(await screen.findByRole('button', { name: 'Raio' }));
    for (const peso of ['-20', '30000']) {
      fireEvent.change(screen.getByLabelText('Peso estimado (kg)'), { target: { value: peso } });
      fireEvent.click(screen.getByRole('button', { name: 'Registrar morte' }));
      expect(aviso.erro).toHaveBeenLastCalledWith('O peso precisa ficar entre 1 e 1.500 kg.');
    }
    expect(envio.feitos).toHaveLength(0);
  });

  it('"Nasceu": um toque diz o sexo e que nasceu viva', async () => {
    await abrirTarefa('nasceu');
    fireEvent.click(screen.getByRole('button', { name: /Brinco 20/ }));
    fireEvent.click(await screen.findByRole('button', { name: 'Registrar nascimento' }));
    expect(aviso.erro).toHaveBeenLastCalledWith('Toque em Macho, Fêmea ou Morta.');
    fireEvent.click(screen.getByRole('button', { name: 'Fêmea' }));
    expect(screen.getByText('Hoje, sem ajuda no parto, uma cria')).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: 'Registrar nascimento' }));
    await waitFor(() => expect(parto.feitos).toHaveLength(1));
    expect(parto.feitos[0]).toMatchObject({
      mae: { id: 'v1' },
      crias: [{ vivo: true, sexo: 'Fêmea' }],
      comAjuda: false,
    });
  });

  describe('Mudar de pasto', () => {
    const abrirPastos = async () => {
      conta.tenant = 't1';
      const animal = (id: string, lote_id: string, pasto_id: string) => ({
        id,
        brinco: id,
        lote_id,
        pasto_id,
        peso_atual: 450,
      });
      listas.dados[CHAVES_CAMPO.animaisVivos('t1', 'f1')] = [
        animal('a1', 'l1', 'p1'),
        animal('a2', 'l1', 'p1'),
        animal('a3', 'l2', 'p1'),
        animal('a4', 'l3', 'p2'),
      ];
      listas.dados[CHAVES_CAMPO.lotes('t1', 'f1')] = [
        { id: 'l1', nome: 'Matrizes', pasto_id: 'p1' },
        { id: 'l2', nome: 'Bois', pasto_id: 'p9' },
      ];
      const hoje = new Date().toISOString().slice(0, 10);
      listas.dados[CHAVES_CAMPO.pastos('t1', 'f1')] = [
        { id: 'p1', nome: 'Brejo', fazenda_id: 'f1', status: 'grazing' },
        { id: 'p2', nome: 'Sede', fazenda_id: 'f1', status: 'grazing', area: 2, capacidade_ua: 1 },
        { id: 'p3', nome: 'Obra', fazenda_id: 'f1', status: 'em_reforma' },
        { id: 'p4', nome: 'Adubado', fazenda_id: 'f1', data_ultima_fertilizacao: hoje },
        { id: 'p5', nome: 'Longe', fazenda_id: 'f2', status: 'resting' },
      ];
      render(
        <QueryClientProvider client={new QueryClient()}>
          <MemoryRouter initialEntries={['/campo?tarefa=mover']}>
            <ModoCampo />
          </MemoryRouter>
        </QueryClientProvider>
      );
      fireEvent.click(await screen.findByRole('button', { name: /Brejo/ }));
      await screen.findByText(/Para qual pasto vão/);
    };

    it('não oferece pasto em reforma, em carência nem de outra fazenda', async () => {
      await abrirPastos();
      expect(screen.getByRole('button', { name: /Obra/ })).toBeDisabled();
      expect(screen.getByRole('button', { name: /Adubado.*carência/ })).toBeDisabled();
      expect(screen.queryByRole('button', { name: /Longe|Brejo/ })).toBeNull();
      expect(screen.getByRole('button', { name: /Sede/ })).toBeEnabled();
    });

    it('o lote inteiro leva o pasto do lote junto; o pasto inteiro vai por animal', async () => {
      await abrirPastos();
      fireEvent.click(screen.getByRole('button', { name: /Sede/ }));
      expect(await screen.findByText(/passar da capacidade/)).toBeInTheDocument();
      fireEvent.change(screen.getByLabelText('Quem vai?'), { target: { value: 'l1' } });
      fireEvent.click(screen.getByRole('button', { name: 'Mudar 2 animais' }));
      await waitFor(() => expect(envio.feitos).toHaveLength(1));
      expect(envio.feitos[0]).toMatchObject({
        kind: 'mover_pasto_lote',
        payload: {
          loteId: 'l1',
          pastoDestino: 'p2',
          motivo: 'Rotação de Pastejo',
          origemDescanso: false,
        },
      });
    });

    it('todos os animais do pasto, de lotes diferentes', async () => {
      await abrirPastos();
      fireEvent.click(screen.getByRole('button', { name: /Sede/ }));
      fireEvent.click(await screen.findByRole('button', { name: 'Mudar 3 animais' }));
      await waitFor(() => expect(envio.feitos).toHaveLength(1));
      expect(envio.feitos[0]).toMatchObject({
        kind: 'mover_pasto_animais',
        payload: {
          animalIds: ['a1', 'a2', 'a3'],
          pastoOrigem: 'p1',
          pastoDestino: 'p2',
          origemDescanso: true,
        },
      });
    });
  });

  it('o início mostra as dez tarefas numa tela', () => {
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
