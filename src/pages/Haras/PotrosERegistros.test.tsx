import '@testing-library/jest-dom';
import React from 'react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { MemoryRouter, useLocation } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const h = vi.hoisted(() => ({
  respostas: {} as Record<string, any>,
  tabelas: {} as Record<string, any[]>,
  pedidos: [] as { nome: string; args: any }[],
  filtros: [] as any[],
  erro: null as string | null,
  escreve: true,
  confirma: vi.fn(async () => true),
}));
vi.mock('../../lib/supabase', () => ({
  supabase: {
    from: (tabela: string) => {
      const c: any = { then: (ok: any) => ok({ data: h.tabelas[tabela] ?? [], error: null }) };
      for (const m of ['select', 'eq', 'neq', 'is', 'in', 'gte', 'order', 'limit', 'range']) {
        c[m] = (...a: any[]) => {
          h.filtros.push([tabela, m, ...a]);
          return c;
        };
      }
      return c;
    },
    rpc: async (nome: string, args: any) => {
      h.pedidos.push({ nome, args });
      return h.erro && !['haras_potros', 'haras_registros'].includes(nome)
        ? { data: null, error: { message: h.erro, code: 'P0001' } }
        : { data: h.respostas[nome] ?? null, error: null };
    },
  },
}));
vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({ activeTenantId: 't1', activeFarmId: 'f1', especieId: 'equino' }),
}));
vi.mock('../../contexts/TenantContext', () => ({
  useTenantFarm: () => ({ activeTenantId: 't1' }),
}));
vi.mock('../../hooks/usePermissions', () => ({
  usePermissions: () => ({ can: (_: string, acao: string) => acao !== 'write' || h.escreve }),
}));
vi.mock('../../contexts/ConfirmContext', () => ({ useConfirm: () => ({ confirm: h.confirma }) }));
vi.mock('../../components/Charts/TauzeMainChart', () => ({ TauzeMainChart: () => <i>gráfico</i> }));
vi.mock('../../lib/listaComCache', () => ({ chaveListaCampo: () => '', listaComCache: vi.fn() }));
vi.mock('../../lib/offlineJobHandlers', () => ({
  novaChave: () => 'chave',
  chamarRpcOuGuardar: vi.fn(),
  enfileirarOuExecutar: vi.fn(),
}));

import { getTodayStr, somarDiasData } from '../../utils/date';
import type { EmbriaoDaEstacao } from '../../utils/haras';
import { linhasDoLaudoDaColeta } from './laudoDaTransferencia';
import { Potros } from './Potros';
import { Registros } from './Registros';

const hoje = getTodayStr();
const dia = (n: number) => somarDiasData(hoje, n);
const Onde = () => <output>{useLocation().pathname + useLocation().search}</output>;
const abrir = (tela: React.ReactElement, em = '/') =>
  render(
    <QueryClientProvider
      client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
    >
      <MemoryRouter initialEntries={[em]}>
        {tela}
        <Onde />
      </MemoryRouter>
    </QueryClientProvider>
  );
const gravados = () =>
  h.pedidos.filter((p) => !['haras_potros', 'haras_registros', 'haras_embrioes'].includes(p.nome));

const potro = (id: string, etapa: string, x = {}) => ({
  id,
  nome: `Potro ${id}`,
  brinco: id,
  sexo: 'M',
  raca: 'Quarto de Milha',
  fazenda_id: 'f1',
  data_nascimento: dia(-200),
  pai_nome: 'Relâmpago',
  mae_nome: 'Aurora',
  etapa,
  data_desmama: null,
  desmama_prevista: etapa === 'ao_pe' ? dia(20) : null,
  peso_atual: null,
  data_ultima_pesagem: null,
  doma: null,
  registro: 'registrado',
  registro_prazo: null,
  ...x,
});
const pendente = (tipo: string, id: string, x = {}) => ({
  tipo,
  animal_id: id,
  evento_id: null,
  embriao_id: null,
  nome: `Animal ${id}`,
  registro: null,
  dono: null,
  raca: 'Quarto de Milha',
  associacao: 'ABQM',
  dia: dia(-150),
  garanhao: null,
  embrioes: null,
  gestacao: null,
  prazo: dia(30),
  so_dono: false,
  perde: false,
  ...x,
});
const regra = (raca: string, x = {}) => ({
  raca,
  no_plantel: true,
  da_conta: false,
  pronta: true,
  associacao: 'ABQM',
  cobertura_como: 'dias',
  cobertura_dias: 120,
  cobertura_limite_1: null,
  cobertura_limite_2: null,
  nascimento_como: 'dias',
  nascimento_prazo: 180,
  congelado_meses: 6,
  so_dono: false,
  perde: false,
  fonte: 'Regulamento',
  ...x,
});

beforeEach(() => {
  h.pedidos = [];
  h.filtros = [];
  h.erro = null;
  h.escreve = true;
  h.confirma.mockClear();
  h.tabelas = {};
  h.respostas = {
    haras_potros: {
      potros: [
        ...[1, 2, 3, 4, 5, 6].map((n) => potro(`n${n}`, 'ao_pe')),
        potro('d1', 'desmamado', { registro: 'falta', registro_prazo: dia(5) }),
        potro('m1', 'doma', {
          doma: { inicio: dia(-10), previsao: null, fim: null, domador: 'Zé', observacao: null },
        }),
      ],
      serie: [{ mes: '2026-12', potros: 8 }],
    },
    haras_registros: {
      pendencias: [
        pendente('nascimento', 'a1'),
        pendente('cobertura', 'c1', { evento_id: 'e1' }),
        pendente('cobertura', 'c2', { evento_id: 'e2' }),
        pendente('nascimento', 'x1', { raca: 'Crioulo', associacao: null, prazo: null }),
      ],
      enviados: [
        {
          id: 'v1',
          tipo: 'nascimento',
          animal_id: 'z1',
          nome: 'Trovoada',
          associacao: 'ABQM',
          prazo: dia(-5),
          enviado_em: dia(-10),
          dispensado: false,
          protocolo: '88',
          observacao: null,
          embrioes: null,
          dia: dia(-100),
          registro: null,
        },
      ],
      regras: [
        regra('Quarto de Milha'),
        regra('Crioulo', {
          associacao: null,
          pronta: false,
          cobertura_como: null,
          cobertura_dias: null,
          nascimento_como: null,
          nascimento_prazo: null,
          fonte: null,
        }),
      ],
      resumo: { precisam: 30, em_dia: 26, com_dna: 22 },
    },
  };
});

describe('Potros', () => {
  it('uma coluna por etapa, com "Ver mais"', async () => {
    abrir(<Potros />);
    const coluna = await screen.findByRole('region', { name: 'Ao pé da mãe' });
    expect(within(coluna).getAllByRole('article')).toHaveLength(4);
    fireEvent.click(within(coluna).getByRole('button', { name: 'Ver mais 2' }));
    expect(within(coluna).getAllByRole('article')).toHaveLength(6);
    expect(
      within(screen.getByRole('region', { name: 'Prontos' })).getByText(/Nenhum potro pronto/)
    ).toBeInTheDocument();
    expect(screen.getByText('Registro: 5 dias')).toBeInTheDocument();
  });

  it('começa a doma e avisa o banco', async () => {
    abrir(<Potros />);
    fireEvent.click(await screen.findByRole('button', { name: 'Começar doma: Potro d1' }));
    fireEvent.change(screen.getByLabelText('Domador (opcional)'), { target: { value: 'Tonho' } });
    fireEvent.click(screen.getByRole('button', { name: 'Gravar' }));
    await waitFor(() => expect(gravados()).toHaveLength(1));
    expect(gravados()[0]).toMatchObject({
      nome: 'haras_doma_salvar',
      args: { p_animal: 'd1', p_dados: { inicio: hoje, fim: '', domador: 'Tonho' } },
    });
    await waitFor(() => expect(screen.queryByLabelText('Domador (opcional)')).toBeNull());
  });

  it('a recusa do banco mantém o painel aberto', async () => {
    h.erro = 'Potro d1 ainda está ao pé da mãe. Lance a desmama antes da doma.';
    abrir(<Potros />);
    fireEvent.click(await screen.findByRole('button', { name: 'Começar doma: Potro d1' }));
    fireEvent.click(screen.getByRole('button', { name: 'Gravar' }));
    await waitFor(() => expect(gravados()).toHaveLength(1));
    expect(screen.getByLabelText('Domador (opcional)')).toBeInTheDocument();
  });

  it('tirar a doma pede confirmação', async () => {
    abrir(<Potros />);
    fireEvent.click(await screen.findByRole('button', { name: 'Atualizar doma: Potro m1' }));
    fireEvent.click(screen.getByRole('button', { name: 'Tirar a doma' }));
    await waitFor(() => expect(gravados()).toHaveLength(1));
    expect(h.confirma).toHaveBeenCalled();
    expect(gravados()[0].args).toEqual({ p_animal: 'm1', p_dados: null });
  });

  it('desmamar abre o painel da desmama só daquele potro', async () => {
    abrir(<Potros />);
    fireEvent.click(await screen.findByRole('button', { name: 'Desmamar: Potro n1' }));
    expect(await screen.findByText('Desmamar Potro n1')).toBeInTheDocument();
    await waitFor(() => expect(h.filtros).toContainEqual(['animais', 'eq', 'id', 'n1']));
  });

  it('registrar nascimento leva ao parto, na Reprodução', async () => {
    abrir(<Potros />);
    fireEvent.click(screen.getByRole('button', { name: 'Registrar nascimento' }));
    expect(screen.getByRole('status')).toHaveTextContent('/haras/reproducao?novo=parto');
  });

  it('quem só vê não tem botão de lançar', async () => {
    h.escreve = false;
    abrir(<Potros />);
    await screen.findByRole('region', { name: 'Em doma' });
    expect(screen.queryByRole('button', { name: /doma: /i })).toBeNull();
    expect(screen.queryByRole('button', { name: 'Registrar nascimento' })).toBeNull();
  });

  it('curva: gráfico com duas pesagens', async () => {
    h.tabelas.pesagens = [
      { id: 'w2', data_pesagem: dia(-1), peso: '150' },
      { id: 'w1', data_pesagem: dia(-31), peso: '120' },
    ];
    abrir(<Potros />, '/?tab=CURVA');
    expect(await screen.findByText('gráfico')).toBeInTheDocument();
    expect(screen.getByText('1,00 kg')).toBeInTheDocument();
  });
});

describe('Registros', () => {
  it('junta as coberturas, diz a raça sem prazo e conta os cartões', async () => {
    abrir(<Registros />);
    expect(await screen.findByText('2 éguas')).toBeInTheDocument();
    expect(screen.getByText(/Sem prazo e sem aviso: Crioulo/)).toBeInTheDocument();
    expect(screen.getAllByText('de 30 que precisam de registro')).toHaveLength(2);
  });

  it('marca só as éguas escolhidas', async () => {
    abrir(<Registros />);
    fireEvent.click(await screen.findByRole('button', { name: 'Ver lista' }));
    fireEvent.click(screen.getAllByRole('checkbox')[0]);
    fireEvent.change(screen.getByLabelText('Protocolo (opcional)'), { target: { value: 'A-1' } });
    const enviar = screen.getAllByRole('button', { name: 'Marcar envio' });
    fireEvent.click(enviar[enviar.length - 1]);
    await waitFor(() => expect(gravados()).toHaveLength(1));
    expect(gravados()[0]).toEqual({
      nome: 'haras_registro_enviar',
      args: {
        p_itens: [{ tipo: 'cobertura', animal_id: 'c2', evento_id: 'e2', embriao_id: null }],
        p_dados: { enviado_em: hoje, dispensado: false, protocolo: 'A-1', observacao: '' },
      },
    });
  });

  it('desfaz um envio depois de confirmar', async () => {
    abrir(<Registros />, '/?tab=ENVIADOS');
    expect(await screen.findByText('Esperando o número')).toBeInTheDocument();
    fireEvent.click(screen.getByTitle('Desfazer o envio'));
    await waitFor(() =>
      expect(gravados()).toEqual([{ nome: 'haras_registro_desfazer', args: { p_id: 'v1' } }])
    );
  });

  it('preenche os prazos de uma raça, por semestre', async () => {
    abrir(<Registros />, '/?tab=PRAZOS');
    fireEvent.click(await screen.findByTitle('Preencher prazos'));
    fireEvent.change(screen.getByLabelText('Associação'), { target: { value: 'ABCCC' } });
    fireEvent.change(screen.getByLabelText('Comunicação de cobertura'), {
      target: { value: 'semestre' },
    });
    fireEvent.click(screen.getByRole('button', { name: 'Gravar prazos' }));
    expect(gravados()).toEqual([]); // faltam os dias
    // o painel segura o segundo clique por 0,4 s
    await new Promise((ok) => {
      setTimeout(ok, 500);
    });
    fireEvent.change(screen.getByLabelText(/jan\. a jun\./), { target: { value: '15/8' } });
    fireEvent.change(screen.getByLabelText(/jul\. a dez\./), { target: { value: '15/02' } });
    fireEvent.click(screen.getByRole('button', { name: 'Gravar prazos' }));
    await waitFor(() => expect(gravados()).toHaveLength(1));
    expect(gravados()[0].args).toMatchObject({
      p_raca: 'Crioulo',
      p_dados: {
        associacao: 'ABCCC',
        cobertura_como: 'semestre',
        cobertura_limite_1: '08-15',
        cobertura_limite_2: '02-15',
        nascimento_como: null,
        nascimento_prazo: null,
      },
    });
  });

  it('documentos de todo o plantel, sem as fotos', async () => {
    h.tabelas.animais_arquivos = [
      {
        id: 'q1',
        tipo: 'dna',
        nome: 'laudo.pdf',
        animal_id: 'z1',
        data_documento: null,
        created_at: `${hoje}T10:00:00Z`,
        animais: { nome: 'Trovoada', brinco: '7' },
      },
    ];
    abrir(<Registros />, '/?tab=DOCUMENTOS');
    expect(await screen.findByText('laudo.pdf')).toBeInTheDocument();
    expect(screen.getByRole('link', { name: 'Trovoada' })).toHaveAttribute(
      'href',
      '/haras/animal/z1'
    );
    expect(h.filtros).toContainEqual(['animais_arquivos', 'neq', 'tipo', 'foto']);
    expect(h.filtros).toContainEqual(['animais_arquivos', 'eq', 'animais.fazenda_id', 'f1']);
  });
});

it('laudo da coleta: todos os embriões e o dia da cobertura', () => {
  const e = (codigo: string) =>
    ({
      codigo,
      coletado_em: '2026-09-28',
      congelado_em: '2026-09-29',
      doadora_nome: 'Pérola',
      doadora_registro: 'P6',
      garanhao_nome: 'Trovão',
      garanhao_registro: null,
      coleta_vet: null,
    }) as EmbriaoDaEstacao;
  const [embrioes, coleta] = linhasDoLaudoDaColeta([e('E-1'), e('E-2')], '2026-09-21');
  expect(embrioes[1]).toEqual([
    ['E-1', 'congelado em 29/09/2026'],
    ['E-2', 'congelado em 29/09/2026'],
  ]);
  expect(coleta[1][0]).toEqual(['Data da cobertura', '21/09/2026']);
});
