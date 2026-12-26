import '@testing-library/jest-dom';
import React from 'react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const h = vi.hoisted(() => ({
  respostas: {} as Record<string, unknown>,
  falha: null as string | null,
  pedidos: [] as { nome: string; args: any }[],
  envios: [] as any[],
  jobs: [] as unknown[],
  confirma: vi.fn(async () => true),
}));
vi.mock('../../lib/supabase', () => ({
  supabase: {
    rpc: async (nome: string, args: unknown) => {
      h.pedidos.push({ nome, args });
      if (nome === 'haras_ultrassom_salvar' && h.falha && !(args as any).p_dados.forcar) {
        return { data: null, error: { message: h.falha, code: 'P0001' } };
      }
      return { data: h.respostas[nome] ?? {}, error: null };
    },
  },
}));
vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({ activeTenantId: 't1', activeFarmId: 'f1' }),
}));
vi.mock('../../hooks/usePermissions', () => ({ usePermissions: () => ({ can: () => true }) }));
vi.mock('../../contexts/ConfirmContext', () => ({ useConfirm: () => ({ confirm: h.confirma }) }));
vi.mock('../../contexts/OfflineJobsContext', () => ({
  useOfflineJobs: () => ({ jobs: h.jobs }),
}));
vi.mock('../../lib/listaComCache', () => ({
  chaveListaCampo: (...p: unknown[]) => p.join(':'),
  listaComCache: async (_c: string, buscar: () => Promise<{ data: unknown[] }>) => ({
    data: (await buscar()).data,
    doCache: false,
    salvoEm: null,
  }),
}));
vi.mock('../../lib/offlineJobHandlers', () => ({
  novaChave: () => 'chave',
  enfileirarOuExecutar: async (kind: string, ctx: any) => {
    h.envios.push({ kind, ...ctx });
    return 'saved';
  },
}));

import { getTodayStr, somarDiasData } from '../../utils/date';
import { CampoControlar } from './CampoControlar';
import { ListasDaReproducao } from './ListasDaReproducao';
import { PaineisDaReproducao } from './PaineisDaReproducao';
import { IndicadoresDaReproducao } from './PecasDaReproducao';

const hoje = getTodayStr();
const dia = (n: number) => somarDiasData(hoje, n);
const egua = (id: string, muda: object = {}) => ({
  id,
  nome: id,
  brinco: id,
  chip: null,
  raca: null,
  tipo_id: 'cavalo',
  papel: 'matriz',
  controle_data: dia(-1),
  foliculo_mm: 38,
  edema: 'forte',
  ovulou: false,
  feito: 'nada',
  ovulacao: null,
  cobertura_data: null,
  garanhao_id: null,
  garanhao_nome: null,
  cria_muar: false,
  passo: 'controlar',
  passo_data: dia(1),
  passo_ate: null,
  ativa: true,
  ...muda,
});
const comTudo = (ui: React.ReactElement) =>
  render(
    <QueryClientProvider
      client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
    >
      <MemoryRouter>{ui}</MemoryRouter>
    </QueryClientProvider>
  );

beforeEach(() => {
  h.falha = null;
  h.pedidos = [];
  h.envios = [];
  h.jobs = [];
  h.confirma.mockClear();
  window.scrollTo = vi.fn();
  h.respostas = {
    haras_acompanhamento: {
      eguas: [
        egua('Amanhã'),
        egua('Aurora', { passo: 'inseminar', passo_data: hoje, garanhao_nome: 'Zíper' }),
        egua('Brisa', { passo_data: hoje }),
        egua('Coberta', { passo: 'ultrassom', passo_data: hoje, ovulacao: dia(-14) }),
        egua('Sumida', { passo: null, passo_data: null, ativa: false }),
      ],
      garanhoes: [
        { id: 'g1', nome: 'Trovão', tipo_id: 'cavalo' },
        { id: 'g2', nome: 'Pega', tipo_id: 'jumento' },
      ],
    },
    haras_prenhezes: [
      {
        ...egua('Prenhe'),
        ultimo_exame: dia(-5),
        gemeos: false,
        dia_zero: dia(-320),
        parto_previsto: dia(20),
        passo: 'parto',
        passo_data: dia(20),
      },
    ],
    haras_reproducao_resumo: {
      inicio: '2026-07-01',
      cobertas: 18,
      ciclos: 16,
      prenhes: 11,
      prenhezes: 11,
      serie: [],
    },
  };
});

describe('Reprodução do Haras', () => {
  it('os quatro números da reprodução', async () => {
    comTudo(<IndicadoresDaReproducao aba="ACOMPANHAMENTO" />);
    expect(await screen.findByText('de 4 em acompanhamento')).toBeInTheDocument();
    expect(screen.getByText('61%')).toBeInTheDocument();
    expect(screen.getByText('11 prenhes de 18 cobertas')).toBeInTheDocument();
    expect(screen.getByText('1,5')).toBeInTheDocument();
    expect(screen.getByText(/o primeiro em/)).toBeInTheDocument();
  });

  it('o botão da linha cumpre o próximo passo, e a parada só aparece marcada', async () => {
    const abrirPainel = vi.fn();
    const inseminar = vi.fn();
    comTudo(
      <ListasDaReproducao
        aba="ACOMPANHAMENTO"
        aoMudarAba={vi.fn()}
        busca=""
        aoBuscar={vi.fn()}
        podeLancar
        aoAbrirPainel={abrirPainel}
        aoInseminar={inseminar}
        aoRegistrarParto={vi.fn()}
      />
    );
    fireEvent.click((await screen.findAllByRole('button', { name: 'Inseminar' }))[0]);
    expect(inseminar).toHaveBeenCalledWith(expect.objectContaining({ id: 'Aurora' }));
    fireEvent.click(screen.getAllByRole('button', { name: 'Diagnosticar' })[0]);
    expect(abrirPainel).toHaveBeenCalledWith({ tipo: 'ultrassom', eguaId: 'Coberta' });
    expect(screen.queryByText('Sumida')).toBeNull();
    fireEvent.click(screen.getByLabelText('Paradas (1)'));
    expect(screen.getAllByText('Sumida').length).toBeGreaterThan(0);
  });

  it('aberta pelo painel do haras, já traz o lançamento daquela égua, uma vez só', async () => {
    const abrirPainel = vi.fn();
    const inseminar = vi.fn();
    const buscar = vi.fn();
    const lista = (
      em: string,
      podeLancar = true,
      aba: 'ACOMPANHAMENTO' | 'PRENHEZES' = 'ACOMPANHAMENTO'
    ) =>
      render(
        <QueryClientProvider
          client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
        >
          <MemoryRouter initialEntries={[em]}>
            <ListasDaReproducao
              aba={aba}
              aoMudarAba={vi.fn()}
              busca=""
              aoBuscar={buscar}
              podeLancar={podeLancar}
              aoAbrirPainel={abrirPainel}
              aoInseminar={inseminar}
              aoRegistrarParto={vi.fn()}
            />
          </MemoryRouter>
        </QueryClientProvider>
      );
    lista('/?egua=Aurora');
    await waitFor(() => expect(inseminar).toHaveBeenCalledTimes(1));
    expect(inseminar).toHaveBeenCalledWith(expect.objectContaining({ id: 'Aurora' }));
    lista('/?egua=Coberta');
    await waitFor(() =>
      expect(abrirPainel).toHaveBeenLastCalledWith({ tipo: 'ultrassom', eguaId: 'Coberta' })
    );
    lista('/?tab=PRENHEZES&egua=Prenhe', true, 'PRENHEZES');
    await waitFor(() =>
      expect(abrirPainel).toHaveBeenLastCalledWith({ tipo: 'ultrassom', eguaId: 'Prenhe' })
    );
    // quem só vê: a lista já vem com a égua, sem abrir lançamento
    abrirPainel.mockClear();
    lista('/?egua=Coberta', false);
    await waitFor(() => expect(buscar).toHaveBeenCalledWith('Coberta'));
    expect(abrirPainel).not.toHaveBeenCalled();
  });

  it('ultrassom fora da regra: pergunta antes de forçar', async () => {
    h.falha = 'Ainda não completou 14 dias. Só com lançar forçado.';
    const fechar = vi.fn();
    comTudo(
      <PaineisDaReproducao painel={{ tipo: 'ultrassom', eguaId: 'Coberta' }} aoFechar={fechar} />
    );
    expect(await screen.findByText(/Dia 14 da ovulação/)).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: 'Prenhe' }));
    fireEvent.click(screen.getByRole('button', { name: 'Gravar ultrassom' }));
    await waitFor(() => expect(fechar).toHaveBeenCalled());
    expect(h.confirma).toHaveBeenCalledTimes(1);
    const envios = h.pedidos.filter((p) => p.nome === 'haras_ultrassom_salvar');
    expect(envios.map((e) => e.args.p_dados.forcar)).toEqual([false, true]);
    expect(envios[1].args.p_dados).toMatchObject({
      animal_id: 'Coberta',
      prenhe: true,
      dias: null,
    });
  });
});

describe('Controlar égua no Campo', () => {
  const Tarefa = ({ voltar }: { voltar: () => void }) => {
    const [etapa, setEtapa] = React.useState(1);
    return (
      <CampoControlar
        tenantId="t1"
        fazendaId="f1"
        titulo="Controlar égua"
        semSinal={false}
        etapa={etapa}
        onEtapa={setEtapa}
        onVoltar={() => {
          voltar();
          setEtapa(1);
        }}
        onSalvo={vi.fn()}
      />
    );
  };

  it('passa de uma égua de hoje para a outra e volta quando acaba', async () => {
    const voltar = vi.fn();
    comTudo(<Tarefa voltar={voltar} />);
    expect(await screen.findByText('2 éguas para hoje')).toBeInTheDocument();
    const nomes = screen.getAllByRole('listitem').map((l) => l.textContent);
    expect(nomes[0]).toMatch(/^Aurora.*Inseminar hoje$/);
    expect(nomes[1]).toMatch(/^Brisa/);
    expect(nomes[4]).toMatch(/^Sumida/);

    fireEvent.click(screen.getByRole('button', { name: /^Aurora/ }));
    expect(screen.getByText('1 de 2')).toBeInTheDocument();
    expect(screen.getByText('Ontem: folículo 38 mm, útero com edema forte')).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: 'Aumentar o folículo' }));
    fireEvent.click(screen.getByRole('button', { name: 'Aumentar o folículo' }));
    fireEvent.click(screen.getByRole('button', { name: 'Inseminou' }));
    fireEvent.click(screen.getByRole('button', { name: 'Gravar e ir para a próxima' }));

    expect(await screen.findByText('2 de 2')).toBeInTheDocument();
    expect(h.envios[0]).toMatchObject({
      kind: 'haras_controle',
      payload: {
        dados: { animal_id: 'Aurora', foliculo_mm: 39, feito: 'inseminou', garanhao_nome: 'Zíper' },
      },
    });
    fireEvent.click(screen.getByRole('button', { name: 'Sim' }));
    fireEvent.click(screen.getByRole('button', { name: 'Gravar' }));
    await waitFor(() => expect(voltar).toHaveBeenCalled());
    expect(h.envios[1].payload.dados).toMatchObject({
      animal_id: 'Brisa',
      ovulou: true,
      foliculo_mm: null,
      garanhao_nome: null,
    });
  });

  it('controle guardado sem sinal conta como feito', async () => {
    h.jobs = [
      { kind: 'haras_controle', state: 'pending', payload: { dados: { animal_id: 'Aurora' } } },
    ];
    comTudo(<Tarefa voltar={vi.fn()} />);
    expect(await screen.findByText('1 égua para hoje')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: /^Aurora/ })).toHaveTextContent('Já controlada');
  });
});
