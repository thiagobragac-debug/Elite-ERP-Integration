import '@testing-library/jest-dom';
import React from 'react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { act, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const h = vi.hoisted(() => ({
  respostas: {} as Record<string, unknown>,
  aviso: null as string | null,
  pedidos: [] as { nome: string; args: any }[],
  envios: [] as any[],
  confirma: vi.fn(async () => true),
}));
vi.mock('../../lib/supabase', () => {
  const consulta: any = {
    then: (ok: any) => ok({ data: [{ id: 'dep1', nome: 'Botijão 1' }], error: null }),
  };
  for (const m of ['select', 'eq', 'is', 'order']) {
    consulta[m] = () => consulta;
  }
  return {
    supabase: {
      from: () => consulta,
      rpc: async (nome: string, args: any) => {
        h.pedidos.push({ nome, args });
        if (h.aviso && args?.p_dados && !args.p_dados.confirmado) {
          return { data: null, error: { message: h.aviso, code: 'P0001' } };
        }
        return { data: h.respostas[nome] ?? {}, error: null };
      },
    },
  };
});
vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({ activeTenantId: 't1', activeFarmId: 'f1' }),
}));
vi.mock('../../hooks/usePermissions', () => ({ usePermissions: () => ({ can: () => true }) }));
vi.mock('../../contexts/ConfirmContext', () => ({ useConfirm: () => ({ confirm: h.confirma }) }));
vi.mock('../../components/Forms/CampoTecnico', () => ({ CampoTecnico: () => null }));
vi.mock('../../lib/listaComCache', () => ({ chaveListaCampo: () => '', listaComCache: vi.fn() }));
vi.mock('../../lib/offlineJobHandlers', () => ({
  novaChave: () => 'chave',
  enfileirarOuExecutar: async (kind: string, ctx: any) => {
    h.envios.push({ kind, ...ctx });
    return 'saved';
  },
}));

import { getTodayStr, somarDiasData } from '../../utils/date';
import type { EmbriaoDaEstacao } from '../../utils/haras';
import { erroDoHaras } from './erroDoHaras';
import { linhasDoLaudo } from './laudoDaTransferencia';
import { ListaDeEmbrioes } from './ListaDeEmbrioes';
import { ListaDoSemen } from './ListaDoSemen';
import { PaineisDaReproducao } from './PaineisDaReproducao';
import { IndicadoresDaReproducao } from './PecasDaReproducao';

const hoje = getTodayStr();
const dia = (n: number) => somarDiasData(hoje, n);
const embriao = (codigo: string, muda: Partial<EmbriaoDaEstacao> = {}): EmbriaoDaEstacao => ({
  id: codigo,
  coleta_id: `c-${codigo}`,
  codigo,
  coletado_em: dia(-1),
  coleta_vet: 'Dra. Ana',
  doadora_id: 'd1',
  doadora_nome: 'Pérola',
  doadora_registro: 'P-1',
  garanhao_nome: 'Trovão',
  garanhao_registro: null,
  congelado_em: null,
  transferido_em: null,
  transferencia_vet: null,
  receptora_id: null,
  receptora_nome: null,
  receptora_registro: null,
  ultrassom_em: null,
  parto_previsto: null,
  situacao: 'disponivel',
  ...muda,
});
const transferido = {
  transferido_em: dia(-1),
  receptora_id: 'r1',
  receptora_nome: 'Lua',
  receptora_registro: 'L-1',
  transferencia_vet: 'Dra. Ana',
  ultrassom_em: dia(6),
};
const receptora = (id: string, ovulou: number | null, muda: object = {}) => ({
  id,
  nome: id,
  data_nascimento: dia(-2600),
  prenhe: false,
  ovulacao: ovulou === null ? null : dia(-ovulou),
  cobertura_data: null,
  ...muda,
});
const semen = {
  id: 's1',
  nome: 'Sêmen Trovão',
  estocavel: true,
  garanhao_id: 'g1',
  garanhao_nome: 'Trovão',
  doses: 3,
  depositos: [{ id: 'dep1', nome: 'Botijão 1', doses: 3 }],
  usos: 4,
  com_resultado: 2,
  acertos: 1,
};
const comTudo = (ui: React.ReactElement) =>
  render(
    <QueryClientProvider
      client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
    >
      <MemoryRouter>{ui}</MemoryRouter>
    </QueryClientProvider>
  );
/** O painel trava o segundo clique enquanto o primeiro não termina. */
const enviar = async (botao: string) => {
  fireEvent.click(screen.getByRole('button', { name: botao }));
  await act(
    () =>
      new Promise<void>((r) => {
        setTimeout(r, 420);
      })
  );
};
const pedido = (nome: string) => h.pedidos.filter((p) => p.nome === nome).map((p) => p.args);

beforeEach(() => {
  h.aviso = null;
  h.pedidos = [];
  h.envios = [];
  h.confirma.mockClear();
  h.confirma.mockResolvedValue(true);
  h.respostas = {
    haras_acompanhamento: {
      eguas: [
        {
          id: 'Safira',
          nome: 'Safira',
          brinco: 'S',
          tipo_id: 'cavalo',
          papel: 'doadora',
          ovulacao: dia(-7),
          cobertura_data: dia(-8),
          garanhao_id: 'g1',
          garanhao_nome: 'Trovão',
          passo: 'coletar',
          passo_data: hoje,
          passo_ate: dia(1),
          ativa: true,
        },
      ],
      garanhoes: [{ id: 'g1', nome: 'Trovão', tipo_id: 'cavalo' }],
      semens: [
        {
          produto_id: 's1',
          nome: 'Sêmen Trovão',
          garanhao_id: 'g1',
          garanhao_nome: 'Trovão',
          deposito_id: 'dep1',
          deposito: 'Botijão 1',
          doses: 3,
        },
      ],
    },
    haras_embrioes: {
      embrioes: [
        embriao('E-26-01'),
        embriao('E-26-02', { situacao: 'aguardando', ...transferido }),
        embriao('E-26-03', { situacao: 'descartado' }),
        embriao('', { id: null, codigo: null, coleta_id: 'c-nada', situacao: 'sem_embriao' }),
      ],
      receptoras: [
        receptora('Passou', 12),
        receptora('Pronta', 6),
        receptora('Cheia', 6, { prenhe: true }),
      ],
      resumo: {
        coletas: 6,
        com_embriao: 4,
        transferidos: 3,
        congelados: 1,
        examinados: 3,
        confirmados: 2,
      },
      serie: [{ mes: '2026-12', coletas: 6 }],
    },
    haras_semen: [
      semen,
      {
        ...semen,
        id: 's2',
        nome: 'Sêmen X',
        garanhao_nome: null,
        garanhao_id: null,
        doses: 0,
        depositos: [],
        usos: 0,
        com_resultado: 0,
        acertos: 0,
      },
    ],
    haras_coleta_salvar: { codigos: ['E-26-04'] },
  };
});

const lista = (abrir = vi.fn()) => {
  comTudo(
    <ListaDeEmbrioes
      aoMudarAba={vi.fn()}
      busca=""
      aoBuscar={vi.fn()}
      podeLancar
      aoAbrirPainel={abrir}
    />
  );
  return abrir;
};

describe('Embriões do Haras', () => {
  it('os quatro números', async () => {
    comTudo(<IndicadoresDaReproducao aba="EMBRIOES" />);
    expect(await screen.findByText('4 com embrião')).toBeInTheDocument();
    expect(screen.getByText('1 embrião congelado')).toBeInTheDocument();
    expect(screen.getByText('67%')).toBeInTheDocument();
    expect(screen.getByText('2 de 3 com ultrassom')).toBeInTheDocument();
    expect(screen.getByText('de 3 no plantel')).toBeInTheDocument();
  });

  it('a doadora no dia da coleta entra na lista sozinha, e cada linha tem a sua ação', async () => {
    const abrir = lista();
    fireEvent.click((await screen.findAllByRole('button', { name: 'Coletar' }))[0]);
    expect(abrir).toHaveBeenCalledWith({ tipo: 'coleta', eguaId: 'Safira' });
    fireEvent.click((await screen.findAllByRole('button', { name: 'Transferir' }))[0]);
    expect(abrir).toHaveBeenCalledWith({ tipo: 'transferencia', embriaoId: 'E-26-01' });
    expect(screen.getAllByRole('button', { name: /^Laudo/ }).length).toBeGreaterThan(0);

    fireEvent.click(screen.getAllByRole('button', { name: 'Congelar: E-26-01' })[0]);
    await waitFor(() =>
      expect(pedido('haras_embriao_acao')).toEqual([{ p_id: 'E-26-01', p_acao: 'congelar' }])
    );
    expect(h.confirma).not.toHaveBeenCalled();
  });

  it('excluir a coleta e desfazer a transferência perguntam antes', async () => {
    h.confirma.mockResolvedValueOnce(false);
    lista();
    fireEvent.click((await screen.findAllByRole('button', { name: /^Desfazer a transf/ }))[0]);
    await waitFor(() => expect(h.confirma).toHaveBeenCalledTimes(1));
    expect(pedido('haras_embriao_acao')).toEqual([]);
    fireEvent.click(screen.getAllByRole('button', { name: 'Excluir a coleta: Pérola' })[0]);
    await waitFor(() =>
      expect(pedido('haras_embriao_acao')).toEqual([{ p_id: 'c-nada', p_acao: 'excluir_coleta' }])
    );
  });

  it('coleta: garanhão da cobertura já vem, e o aviso do servidor só passa confirmado', async () => {
    h.aviso = 'CONFIRMAR: Safira ovulou há 5 dias; a coleta costuma ser no 7º ou no 8º dia.';
    const fechar = vi.fn();
    comTudo(
      <PaineisDaReproducao painel={{ tipo: 'coleta', eguaId: undefined }} aoFechar={fechar} />
    );
    await screen.findByRole('option', { name: 'Safira' });
    fireEvent.change(screen.getByLabelText('Doadora'), { target: { value: 'Safira' } });
    expect(screen.getByText(/Dia 7 da ovulação/)).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: '2' }));
    fireEvent.click(screen.getByRole('button', { name: 'Gravar coleta' }));
    await waitFor(() => expect(fechar).toHaveBeenCalled());
    expect(h.confirma).toHaveBeenCalledWith(
      expect.objectContaining({ description: expect.stringMatching(/^Safira ovulou/) })
    );
    const envios = pedido('haras_coleta_salvar');
    expect(envios.map((e) => [e.p_chave, e.p_dados.confirmado])).toEqual([
      ['chave', false],
      ['chave', true],
    ]);
    expect(envios[1].p_dados).toMatchObject({
      doadora_id: 'Safira',
      embrioes: 2,
      garanhao_id: 'g1',
      congelar: false,
    });
  });

  it('transferência: a receptora pronta vem primeiro e a prenhe não pode ser escolhida', async () => {
    const fechar = vi.fn();
    const cliente = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={cliente}>
        <MemoryRouter>
          <PaineisDaReproducao
            painel={{ tipo: 'transferencia', embriaoId: 'E-26-01' }}
            aoFechar={fechar}
          />
        </MemoryRouter>
      </QueryClientProvider>
    );
    const opcoes = await screen.findAllByRole('radio');
    expect(opcoes.map((o) => (o as HTMLInputElement).value)).toEqual(['Pronta', 'Passou', 'Cheia']);
    expect(opcoes[2]).toBeDisabled();
    expect(screen.getByText('Indicada')).toBeInTheDocument();
    fireEvent.click(opcoes[0]);
    fireEvent.click(screen.getByRole('button', { name: 'Gravar transferência' }));
    await waitFor(() => expect(fechar).toHaveBeenCalled());
    expect(pedido('haras_embriao_transferir')[0].p_dados).toMatchObject({
      embriao_id: 'E-26-01',
      receptora_id: 'Pronta',
      data: hoje,
    });
  });

  it('laudo: o que falta sai como linha para preencher', () => {
    const [ficha, coleta, transferencia] = linhasDoLaudo(
      embriao('E-26-02', { ...transferido, congelado_em: dia(-1), transferencia_vet: null })
    );
    expect(ficha[1].map((l) => l[1])).toEqual(['E-26-02', 'Congelado', expect.any(String)]);
    expect(coleta[1][1]).toEqual(['Doadora', 'Pérola, registro ou identificação P-1']);
    expect(coleta[1][2]).toEqual(['Garanhão', 'Trovão']);
    expect(transferencia[1][2][1]).toMatch(/^_+$/);
  });
});

describe('Sêmen do Haras', () => {
  it('recusa do estoque chega sem código técnico', () => {
    const p = (message: string) => erroDoHaras({ message, code: 'P0001' });
    expect(
      p('SALDO_RETROATIVO: em 17/12/2026 o saldo deste produto no depósito é 0. Confira a data.')
    ).toBe('Em 17/12/2026 o saldo deste produto no depósito é 0. Confira a data.');
    expect(
      p('NEGATIVE_STOCK_PREVENTION: x. Saldo atual: 2.0000 y. Quantidade solicitada: 3')
    ).not.toMatch(/NEGATIVE/);
    expect(p('A égua já está prenhe.')).toBe('A égua já está prenhe.');
    expect(p('relation "x" does not exist')).toBe('Não foi possível concluir. Tente de novo.');
  });

  it('números e lista por garanhão', async () => {
    comTudo(
      <>
        <IndicadoresDaReproducao aba="SEMEN" />
        <ListaDoSemen
          aoMudarAba={vi.fn()}
          busca=""
          aoBuscar={vi.fn()}
          podeGuardar
          aoAbrirPainel={vi.fn()}
        />
      </>
    );
    expect(await screen.findByText('de 1 garanhão')).toBeInTheDocument();
    expect(screen.getByText('50%')).toBeInTheDocument();
    expect(screen.getAllByText('3 doses').length).toBeGreaterThan(0);
    expect(screen.getAllByText('Acabou').length).toBeGreaterThan(0);
    expect(screen.getAllByRole('button', { name: 'Informar garanhão' }).length).toBeGreaterThan(0);
  });

  it('guardar doses exige o valor e escolhe sozinho o único depósito', async () => {
    const fechar = vi.fn();
    comTudo(<PaineisDaReproducao painel={{ tipo: 'semen' }} aoFechar={fechar} />);
    await screen.findByRole('option', { name: 'Botijão 1' });
    fireEvent.change(await screen.findByLabelText('Garanhão'), { target: { value: 'g1' } });
    fireEvent.change(screen.getByLabelText('Doses'), { target: { value: '10' } });
    await enviar('Gravar');
    expect(pedido('haras_semen_guardar')).toEqual([]);
    fireEvent.change(screen.getByLabelText(/Valor de cada dose/), {
      target: { value: '1.150,50' },
    });
    await enviar('Gravar');
    await waitFor(() => expect(fechar).toHaveBeenCalled());
    expect(pedido('haras_semen_guardar')[0].p_dados).toMatchObject({
      garanhao_id: 'g1',
      doses: 10,
      valor_dose: 1150.5,
      deposito_id: 'dep1',
    });
  });

  it('inseminou: diz se o sêmen é fresco ou do estoque, e a dose vai junto', async () => {
    const fechar = vi.fn();
    comTudo(<PaineisDaReproducao painel={{ tipo: 'controle' }} aoFechar={fechar} />);
    await screen.findByRole('option', { name: 'Safira' });
    fireEvent.change(screen.getByLabelText('Égua'), { target: { value: 'Safira' } });
    fireEvent.click(screen.getByRole('button', { name: 'Inseminou' }));
    await enviar('Gravar controle');
    expect(h.envios).toEqual([]);
    fireEvent.change(screen.getByLabelText('Sêmen usado'), { target: { value: 's1|dep1' } });
    fireEvent.change(screen.getByLabelText('Doses usadas'), { target: { value: '4' } });
    await enviar('Gravar controle');
    expect(h.envios).toEqual([]);
    fireEvent.change(screen.getByLabelText('Doses usadas'), { target: { value: '2' } });
    await enviar('Gravar controle');
    await waitFor(() => expect(fechar).toHaveBeenCalled());
    expect(h.envios[0].payload.dados).toMatchObject({
      semen_produto_id: 's1',
      semen_deposito_id: 'dep1',
      semen_doses: 2,
    });
  });
});
