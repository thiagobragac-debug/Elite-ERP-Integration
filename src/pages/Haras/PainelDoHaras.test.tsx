import '@testing-library/jest-dom';
import React from 'react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { MemoryRouter, useLocation } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const h = vi.hoisted(() => ({
  respostas: {} as Record<string, any>,
  erros: {} as Record<string, any>,
  pedidos: [] as string[],
  negado: [] as string[],
  soLe: false,
  vacinas: vi.fn(),
}));
vi.mock('../../lib/supabase', () => ({
  supabase: {
    rpc: async (nome: string) => {
      h.pedidos.push(nome);
      return h.erros[nome]
        ? { data: null, error: { message: h.erros[nome] } }
        : { data: h.respostas[nome] ?? null, error: null };
    },
  },
}));
vi.mock('../../lib/harasControle', () => ({
  buscarAcompanhamento: async () => {
    h.pedidos.push('acompanhamento');
    return { data: [h.respostas.acompanhamento], error: null };
  },
}));
vi.mock('../../lib/hojeNoCampo', () => ({ buscarVacinas: h.vacinas }));
vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({
    activeTenantId: 't1',
    activeFarmId: 'f1',
    applyFarmFilter: (q: any) => q,
  }),
}));
vi.mock('../../hooks/usePermissions', () => ({
  usePermissions: () => ({
    can: (m: string, acao: string) => !h.negado.includes(m) && !(h.soLe && acao === 'write'),
  }),
}));

import { getTodayStr, somarDiasData } from '../../utils/date';
import { PainelDoHaras } from './PainelDoHaras';

const hoje = getTodayStr();
const dia = (n: number) => somarDiasData(hoje, n);
const Onde = () => <output>{useLocation().pathname + useLocation().search}</output>;
const abrir = () =>
  render(
    <QueryClientProvider
      client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
    >
      <MemoryRouter>
        <PainelDoHaras />
        <Onde />
      </MemoryRouter>
    </QueryClientProvider>
  );
const egua = (nome: string, muda = {}) => ({
  id: nome,
  nome,
  brinco: nome,
  papel: 'matriz',
  controle_data: dia(-1),
  foliculo_mm: 41,
  edema: null,
  ovulou: false,
  feito: 'nada',
  ovulacao: null,
  cobertura_data: null,
  passo: 'inseminar',
  passo_data: hoje,
  passo_ate: null,
  ativa: true,
  ...muda,
});
const quadro = async (titulo: string) =>
  within((await screen.findByRole('heading', { name: titulo })).closest('section') as HTMLElement);

beforeEach(() => {
  h.erros = {};
  h.pedidos = [];
  h.negado = [];
  h.soLe = false;
  h.vacinas.mockReset().mockResolvedValue({
    data: [
      {
        item_id: 'i1',
        nome: 'Casqueamento e ferrageamento',
        produto_id: null,
        animais: [{ id: '1' }, { id: '2' }, { id: '3' }, { id: '4' }],
        venceu: dia(-2),
        agendada: null,
      },
    ],
  });
  h.respostas = {
    acompanhamento: {
      eguas: [egua('Aurora'), egua('Dama', { passo: 'controlar', passo_data: dia(2) })],
      garanhoes: [],
    },
    haras_prenhezes: [
      {
        ...egua('Brisa do Lago'),
        garanhao_nome: 'Zaino da Serra',
        doadora_nome: null,
        cria_muar: false,
        dia_zero: dia(-330),
        parto_previsto: dia(9),
        passo: 'parto',
        passo_data: dia(9),
      },
    ],
    haras_reproducao_resumo: {
      inicio: '2026-07-01',
      cobertas: 18,
      ciclos: 20,
      prenhes: 11,
      prenhezes: 11,
      serie: [],
    },
    haras_registros: {
      pendencias: [
        {
          tipo: 'nascimento',
          animal_id: 'j',
          evento_id: null,
          embriao_id: null,
          nome: 'Jasmim',
          raca: 'Quarto de Milha',
          associacao: 'ABQM',
          dia: dia(-170),
          prazo: dia(7),
        },
      ],
      enviados: [],
      regras: [],
      resumo: {},
    },
    sanidade_listar_filtrado: {
      rows: [
        {
          id: 's1',
          titulo: 'Dentista',
          data_manejo: hoje,
          calendario_item_id: null,
          animais: { nome: 'Duque', brinco: 'D1' },
        },
        // o agendamento do calendário já aparece na linha do item
        { id: 's2', titulo: 'Casco', data_manejo: hoje, calendario_item_id: 'i1' },
      ],
    },
  };
});

describe('Painel do haras', () => {
  it('junta os quatro números, as tarefas, os partos e os prazos', async () => {
    abrir();
    expect(await screen.findByText('de 18 cobertas na estação')).toBeInTheDocument();
    expect(screen.getByText('de 2 em acompanhamento')).toBeInTheDocument();
    const tarefas = await quadro('Fazer hoje');
    expect(
      tarefas
        .getAllByRole('row')
        .slice(1)
        .map((l) => l.querySelector('strong')?.textContent)
    ).toEqual(['4 cavalos', 'Aurora', 'Duque']);
    expect((await quadro('Próximos partos')).getByText('cria de Zaino da Serra')).toBeVisible();
    expect((await quadro('Prazos da associação')).getByText('Jasmim')).toBeVisible();
    expect(h.vacinas).toHaveBeenCalledWith(expect.objectContaining({ especieId: 'equino' }));
  });

  it('"Abrir" leva ao lançamento daquela égua, e "Novo animal" ao cadastro', async () => {
    abrir();
    expect(
      await screen.findByRole('link', { name: 'Abrir Aurora: Inseminar hoje' })
    ).toHaveAttribute('href', '/haras/reproducao?egua=Aurora');
    fireEvent.click(screen.getByRole('button', { name: 'Novo animal' }));
    expect(screen.getByText('/haras/plantel?novo=animal')).toBeInTheDocument();
  });

  it('muitas tarefas: mostra dez e o botão traz o resto', async () => {
    h.respostas.acompanhamento.eguas = Array.from({ length: 14 }, (_, i) => egua(`Égua ${i}`));
    abrir();
    const tarefas = await quadro('Fazer hoje');
    const botao = await tarefas.findByRole('button', { name: 'Mostrar todas (16)' });
    expect(tarefas.getAllByRole('row')).toHaveLength(11);
    fireEvent.click(botao);
    expect(tarefas.getAllByRole('row')).toHaveLength(17);
  });

  it('sem permissão de reprodução: não pergunta ao banco e diz por que não há número', async () => {
    h.negado = ['bovinocultura_reproducao', 'bovinocultura_sanidade'];
    h.soLe = true;
    abrir();
    expect(await screen.findAllByText('Seu perfil não vê esta parte')).toHaveLength(3);
    expect(screen.queryByRole('heading', { name: 'Próximos partos' })).toBeNull();
    expect(screen.queryByRole('button', { name: 'Novo animal' })).toBeNull();
    expect((await quadro('Prazos da associação')).getByText('Jasmim')).toBeVisible();
    expect(h.pedidos).toEqual(['haras_registros']);
    expect(h.vacinas).not.toHaveBeenCalled();
  });

  it('consulta que falha avisa; não vira lista vazia', async () => {
    h.erros = { haras_prenhezes: 'caiu', haras_registros: 'caiu' };
    abrir();
    expect(
      await screen.findByText('Não foi possível carregar as tarefas de hoje')
    ).toBeInTheDocument();
    expect(screen.getByText('Não foi possível carregar os partos')).toBeInTheDocument();
    expect(screen.getByText('Não foi possível carregar os prazos')).toBeInTheDocument();
    h.erros = {};
    fireEvent.click(screen.getAllByRole('button', { name: 'Tentar de novo' })[0]);
    await waitFor(() => expect(screen.getByText('Brisa do Lago')).toBeVisible());
  });
});
