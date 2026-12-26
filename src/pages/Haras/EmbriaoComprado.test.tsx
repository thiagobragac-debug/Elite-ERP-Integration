import '@testing-library/jest-dom';
import React from 'react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const h = vi.hoisted(() => ({
  respostas: {} as Record<string, any>,
  tabelas: {} as Record<string, any[]>,
  pedidos: [] as { nome: string; args: any }[],
  enviados: [] as string[],
  apagados: [] as string[],
  falhaNoEnvio: false,
  recusa: {} as Record<string, string>,
  nega: [] as string[],
  fazenda: 'f1' as string | null,
  confirma: vi.fn(async () => true),
  avisos: { success: vi.fn(), error: vi.fn() },
}));
vi.mock('react-hot-toast', () => ({ default: h.avisos }));
vi.mock('../../lib/supabase', () => ({
  supabase: {
    from: (tabela: string) => {
      const c: any = { then: (ok: any) => ok({ data: h.tabelas[tabela] ?? [], error: null }) };
      for (const m of ['select', 'eq', 'neq', 'is', 'in', 'order', 'limit', 'range']) {
        c[m] = () => c;
      }
      return c;
    },
    rpc: async (nome: string, args: any) => {
      h.pedidos.push({ nome, args });
      return h.recusa[nome]
        ? { data: null, error: { message: h.recusa[nome], code: 'P0001' } }
        : { data: h.respostas[nome] ?? null, error: null };
    },
    storage: {
      from: () => ({
        upload: async (caminho: string) => {
          h.enviados.push(caminho);
          return { error: h.falhaNoEnvio ? { message: 'sem sinal' } : null };
        },
        remove: async (caminhos: string[]) => {
          h.apagados.push(...caminhos);
          return { error: null };
        },
        createSignedUrl: async () => ({ data: { signedUrl: 'https://arquivo' }, error: null }),
      }),
    },
  },
}));
vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({ activeTenantId: 't1', activeFarmId: h.fazenda }),
}));
vi.mock('../../contexts/TenantContext', () => ({
  useTenantFarm: () => ({
    activeTenantId: 't1',
    activeFarmId: h.fazenda,
    farms: [
      { id: 'f1', name: 'Haras Exemplo' },
      { id: 'f2', name: 'Fazenda de Cima' },
    ],
  }),
}));
vi.mock('../../hooks/useParametrosPecuaria', () => ({
  useParametrosPecuaria: () => ({ diasGestacao: () => 340 }),
}));
vi.mock('../../hooks/usePermissions', () => ({
  usePermissions: () => ({ can: (modulo: string) => !h.nega.includes(modulo) }),
}));
vi.mock('../../contexts/ConfirmContext', () => ({ useConfirm: () => ({ confirm: h.confirma }) }));
vi.mock('../../components/Forms/CampoTecnico', () => ({ CampoTecnico: () => null }));
vi.mock('../../lib/listaComCache', () => ({ chaveListaCampo: () => '', listaComCache: vi.fn() }));
vi.mock('../../lib/offlineJobHandlers', () => ({
  novaChave: () => 'chave',
  enfileirarOuExecutar: vi.fn(),
}));

import { formatDateBR, getTodayStr, somarDiasData } from '../../utils/date';
import { somarMesesData, type CompraDoEmbriao, type EmbriaoDaEstacao } from '../../utils/haras';
import {
  contasDosPrazos,
  linhasPendentes,
  quemEnvia,
  type Pendencia,
} from '../../utils/harasRegistros';
import { linhasDoLaudo } from './laudoDaTransferencia';
import { ListaDeEmbrioes } from './ListaDeEmbrioes';
import { OrigemDoPotro } from './OrigemDoPotro';
import { PaineisDaReproducao, type PainelDaReproducao } from './PaineisDaReproducao';
import { Registros } from './Registros';

const hoje = getTodayStr();
const dia = (n: number) => somarDiasData(hoje, n);
const compra = (muda: Partial<CompraDoEmbriao> = {}): CompraDoEmbriao => ({
  id: 'k1',
  modo: 'congelado',
  comprado_em: dia(-8),
  fornecedor: 'Haras Boa Vista',
  raca: 'Quarto de Milha',
  guardado_em: null,
  cobertura_em: null,
  nota_nome: null,
  nota_caminho: null,
  laudo_nome: null,
  laudo_caminho: null,
  valor: 9000,
  ...muda,
});
const embriao = (codigo: string, muda: Partial<EmbriaoDaEstacao> = {}): EmbriaoDaEstacao => ({
  id: codigo,
  coleta_id: null,
  codigo,
  coletado_em: dia(-20),
  coleta_vet: null,
  doadora_id: null,
  doadora_nome: 'Dama',
  doadora_registro: 'P1',
  garanhao_nome: 'Faísca',
  garanhao_registro: null,
  congelado_em: dia(-20),
  transferido_em: null,
  transferencia_vet: null,
  receptora_id: null,
  receptora_nome: null,
  receptora_registro: null,
  ultrassom_em: null,
  parto_previsto: null,
  situacao: 'congelado',
  compra: compra(),
  ...muda,
});
const naReceptora = embriao('E-26-07', {
  coletado_em: null,
  congelado_em: null,
  transferido_em: dia(-40),
  receptora_id: 'r1',
  receptora_nome: 'Safira',
  situacao: 'confirmada',
  parto_previsto: dia(290),
  compra: compra({ id: 'k2', modo: 'receptora' }),
});
const daCompra = (tipo: Pendencia['tipo'], muda: Partial<Pendencia> = {}): Pendencia => ({
  tipo,
  compra_id: 'k1',
  modo: 'congelado',
  fornecedor: 'Haras Boa Vista',
  nome: 'Dama',
  registro: 'P1',
  raca: 'Quarto de Milha',
  associacao: 'ABQM',
  dia: dia(-30),
  garanhao: 'Faísca',
  embrioes: 'E-26-05, E-26-06',
  prazo: dia(40),
  so_dono: false,
  perde: false,
  ...muda,
});

const comTudo = (ui: React.ReactElement, em = '/') =>
  render(
    <QueryClientProvider
      client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
    >
      <MemoryRouter initialEntries={[em]}>{ui}</MemoryRouter>
    </QueryClientProvider>
  );
const pedido = (nome: string) => h.pedidos.filter((p) => p.nome === nome).map((p) => p.args);
const escreve = (rotulo: string | RegExp, valor: string) =>
  fireEvent.change(screen.getByLabelText(rotulo), { target: { value: valor } });
const data = (rotulo: string, valor: string) => {
  escreve(rotulo, formatDateBR(valor));
  fireEvent.blur(screen.getByLabelText(rotulo));
};
const anexa = (rotulo: string, nome = 'nota.pdf', tipo = 'application/pdf') =>
  fireEvent.change(screen.getByLabelText(`Anexar: ${rotulo}`), {
    target: { files: [new File(['x'], nome, { type: tipo })] },
  });
/** O painel trava o segundo clique por um instante. */
const enviar = async (botao: string) => {
  fireEvent.click(screen.getByRole('button', { name: botao }));
  await new Promise<void>((r) => {
    setTimeout(r, 420);
  });
};
const abrirCompra = async () => {
  const fechar = vi.fn();
  const abrir = vi.fn<(p: PainelDaReproducao) => void>();
  comTudo(<PaineisDaReproducao painel={{ tipo: 'compra' }} aoFechar={fechar} aoAbrir={abrir} />);
  await screen.findByRole('option', { name: 'Haras Boa Vista' });
  await screen.findByRole('option', { name: 'Zaino' });
  return { fechar, abrir };
};
const preenche = () => {
  escreve('Doadora', ' Dama ');
  escreve('Raça do embrião', 'Quarto de Milha');
  escreve('Garanhão', 'g1');
  escreve('De quem comprou', 'p1');
  escreve(/^Valor/, '9.000,00');
  data('Vencimento', dia(30));
};

beforeEach(() => {
  h.pedidos = [];
  h.enviados = [];
  h.apagados = [];
  h.falhaNoEnvio = false;
  h.recusa = {};
  h.nega = [];
  h.fazenda = 'f1';
  h.confirma.mockClear();
  h.avisos.success.mockClear();
  h.avisos.error.mockClear();
  h.tabelas = {
    parceiros: [{ id: 'p1', nome: 'Haras Boa Vista' }],
    animais: [
      { id: 'r1', nome: 'Safira', brinco: 'S', status: 'ATIVO', haras_papel: null },
      { id: 'r2', nome: 'Matriz', brinco: 'M', status: 'ATIVO', haras_papel: 'matriz' },
      { id: 'r3', nome: 'Cheia', brinco: 'C', status: 'ATIVO', situacao_reprodutiva: 'PRENHA' },
      { id: 'r4', nome: 'Potra', brinco: 'P', status: 'ATIVO', data_nascimento: dia(-150) },
    ],
  };
  h.respostas = {
    haras_acompanhamento: {
      eguas: [],
      garanhoes: [{ id: 'g1', nome: 'Zaino', tipo_id: 'cavalo' }],
    },
    haras_registros: {
      pendencias: [
        daCompra('cobertura_compra'),
        daCompra('laudo_compra', { prazo: dia(120) }),
        daCompra('nota_compra', { prazo: null }),
      ],
      enviados: [],
      regras: [
        { raca: 'Quarto de Milha', associacao: 'ABQM', congelado_meses: 6, no_plantel: true },
      ],
      resumo: { precisam: 0, em_dia: 0, com_dna: 0 },
    },
    haras_embrioes: {
      embrioes: [
        naReceptora,
        embriao('E-26-05'),
        embriao('E-26-04', { situacao: 'descartado' }),
        embriao('E-26-01', {
          coleta_id: 'c1',
          doadora_id: 'd1',
          doadora_nome: 'Pérola',
          compra: null,
        }),
      ],
      receptoras: [],
      resumo: {},
      serie: [],
    },
    haras_embriao_comprar: { id: 'k9', codigos: ['E-26-08', 'E-26-09'], embrioes: ['e8', 'e9'] },
  };
});

describe('Embrião comprado: o painel', () => {
  it('congelado: grava tudo de uma vez e diz o total e o prazo do laudo', async () => {
    const { fechar } = await abrirCompra();
    await enviar('Gravar embrião');
    expect(h.avisos.error).toHaveBeenLastCalledWith('Informe o nome da doadora.');
    preenche();
    escreve('Registro da doadora', 'P123');
    escreve('Quantos embriões', '2');
    data('Dia da coleta', dia(-40));
    data('Dia da cobertura (opcional)', dia(-48));
    expect(screen.getByText(/Total de R\$\s18\.000,00/)).toBeInTheDocument();
    expect(await screen.findByText(/prazo do laudo/)).toHaveTextContent(
      `${formatDateBR(somarMesesData(dia(-48), 6))} na ABQM`
    );
    await enviar('Gravar 2 embriões');
    await waitFor(() => expect(fechar).toHaveBeenCalled());
    expect(pedido('haras_embriao_comprar')).toEqual([
      {
        p_chave: 'chave',
        p_dados: expect.objectContaining({
          modo: 'congelado',
          fazenda_id: 'f1',
          doadora_nome: 'Dama',
          garanhao_id: 'g1',
          embrioes: 2,
          idade_dias: 7,
          fornecedor_id: 'p1',
          fornecedor_nome: null,
          pagamento: 'conta',
          valor: 9000,
          vencimento: dia(30),
          confirmado: false,
        }),
      },
    ]);
    expect(h.enviados).toEqual([]);
  });

  it('fresco: ao gravar, abre a transferência do primeiro', async () => {
    const { fechar, abrir } = await abrirCompra();
    preenche();
    fireEvent.click(screen.getByRole('radio', { name: /Fresco/ }));
    expect(screen.queryByLabelText(/Onde está guardado/)).toBeNull();
    data('Dia da coleta', hoje);
    await enviar('Gravar embrião');
    await waitFor(() =>
      expect(abrir).toHaveBeenCalledWith({ tipo: 'transferencia', embriaoId: 'e8' })
    );
    expect(fechar).not.toHaveBeenCalled();
  });

  it('já na receptora: só oferece égua livre e mostra o parto previsto', async () => {
    const { fechar } = await abrirCompra();
    preenche();
    fireEvent.click(screen.getByRole('radio', { name: /Já na receptora/ }));
    await screen.findByRole('option', { name: 'Safira' });
    expect(screen.queryByRole('option', { name: 'Matriz' })).toBeNull();
    expect(screen.queryByRole('option', { name: 'Potra' })).toBeNull();
    expect(screen.queryByRole('option', { name: 'Cheia' })).toBeNull();
    escreve('Égua que chegou prenhe', 'r1');
    data('Dia da transferência', dia(-40));
    data('Prenhez confirmada em', dia(-38));
    expect(screen.getByText(/Parto previsto para/)).toHaveTextContent(formatDateBR(dia(293)));
    await enviar('Gravar embrião');
    expect(h.avisos.error).toHaveBeenLastCalledWith(expect.stringMatching(/14º dia/));
    data('Prenhez confirmada em', dia(-25));
    await enviar('Gravar embrião');
    await waitFor(() => expect(fechar).toHaveBeenCalled());
    const [{ p_dados }] = pedido('haras_embriao_comprar');
    expect(p_dados).toMatchObject({
      modo: 'receptora',
      receptora_id: 'r1',
      transferido_em: dia(-40),
      prenhez_em: dia(-25),
    });
    expect(p_dados).not.toHaveProperty('embrioes');
  });

  it('sem acesso ao Financeiro não cria conta; sem pagamento não pede valor', async () => {
    h.nega = ['financeiro'];
    await abrirCompra();
    expect(screen.queryByRole('radio', { name: 'Criar conta a pagar' })).toBeNull();
    expect(screen.getByRole('radio', { name: 'Já lancei no Financeiro' })).toBeChecked();
    fireEvent.click(screen.getByRole('radio', { name: 'Não teve pagamento' }));
    expect(screen.queryByLabelText(/^Valor/)).toBeNull();
  });

  it('em todas as fazendas pergunta onde fica, e aceita vendedor que não está na lista', async () => {
    h.fazenda = null;
    await abrirCompra();
    preenche();
    data('Dia da coleta', dia(-10));
    await enviar('Gravar embrião');
    expect(h.avisos.error).toHaveBeenLastCalledWith('Escolha a fazenda onde o embrião fica.');
    escreve('Fazenda onde fica', 'f2');
    escreve('De quem comprou', 'outro');
    escreve('Nome de quem vendeu', 'Haras Novo');
    await enviar('Gravar embrião');
    await waitFor(() => expect(pedido('haras_embriao_comprar')).toHaveLength(1));
    expect(pedido('haras_embriao_comprar')[0].p_dados).toMatchObject({
      fazenda_id: 'f2',
      fornecedor_id: null,
      fornecedor_nome: 'Haras Novo',
    });
  });

  it('anexos: sobem depois da compra, e a falha não esconde que ela foi gravada', async () => {
    const { fechar } = await abrirCompra();
    preenche();
    data('Dia da coleta', dia(-10));
    anexa('Nota fiscal', 'nota.txt', 'text/plain');
    expect(h.avisos.error).toHaveBeenLastCalledWith('Envie PDF ou foto (JPG, PNG ou WEBP).');
    anexa('Nota fiscal');
    expect(screen.getByText('nota.pdf')).toBeInTheDocument();
    h.falhaNoEnvio = true;
    await enviar('Gravar embrião');
    await waitFor(() => expect(fechar).toHaveBeenCalled());
    expect(h.enviados[0]).toMatch(/^t1\/k9\/.*_nota\.pdf$/);
    expect(pedido('haras_compra_documento')).toEqual([]);
    expect(h.avisos.error).toHaveBeenLastCalledWith(
      expect.stringMatching(/A compra foi gravada, mas a nota fiscal/),
      expect.anything()
    );
  });
});

describe('Embrião comprado: a lista', () => {
  const lista = () =>
    comTudo(
      <ListaDeEmbrioes
        aoMudarAba={vi.fn()}
        busca=""
        aoBuscar={vi.fn()}
        podeLancar
        aoAbrirPainel={vi.fn()}
      />
    );

  it('diz de onde veio, o que falta e o que se perdeu', async () => {
    lista();
    expect((await screen.findAllByText('Dama × Faísca')).length).toBeGreaterThan(0);
    expect(screen.queryByRole('link', { name: 'Dama' })).toBeNull();
    expect(screen.getAllByText('doadora de fora · Haras Boa Vista').length).toBeGreaterThan(0);
    expect(screen.getAllByText('já chegou prenhe').length).toBeGreaterThan(0);
    expect(screen.getAllByText('falta o laudo da coleta').length).toBeGreaterThan(0);
    expect(screen.getAllByText(/perda de R\$\s9\.000,00/).length).toBeGreaterThan(0);
    // comprado congelado não descongela; o da casa pode voltar
    expect(screen.queryByRole('button', { name: 'Desfazer o congelamento: E-26-05' })).toBeNull();
    expect(
      screen.getAllByRole('button', { name: 'Desfazer o congelamento: E-26-01' }).length
    ).toBeGreaterThan(0);
  });

  it('filtra a origem', async () => {
    lista();
    await screen.findAllByText('E-26-01');
    escreve('Origem do embrião', 'compra');
    expect(screen.queryByText('E-26-01')).toBeNull();
    expect(screen.getAllByText('E-26-05').length).toBeGreaterThan(0);
    escreve('Origem do embrião', 'casa');
    expect(screen.queryByText('E-26-05')).toBeNull();
    expect(screen.getAllByText('E-26-01').length).toBeGreaterThan(0);
  });

  it('excluir a compra pergunta antes e manda o código da compra', async () => {
    lista();
    fireEvent.click(
      (await screen.findAllByRole('button', { name: 'Excluir a compra: E-26-07' }))[0]
    );
    await waitFor(() =>
      expect(pedido('haras_embriao_acao')).toEqual([{ p_id: 'k2', p_acao: 'excluir_compra' }])
    );
    expect(h.confirma).toHaveBeenCalledWith(
      expect.objectContaining({
        description: expect.stringMatching(/Safira deixa de estar prenhe/),
      })
    );
  });

  it('laudo da transferência feita aqui sai com a doadora de fora', () => {
    const [, coleta] = linhasDoLaudo(naReceptora);
    expect(coleta[1][0][1]).toMatch(/^_+$/);
    expect(coleta[1][1][1]).toBe('Dama, registro ou identificação P1');
  });
});

describe('Embrião comprado: registros e ficha do potro', () => {
  it('cada pendência da compra tem a sua linha e não conta como cobertura da casa', () => {
    const linhas = linhasPendentes(h.respostas.haras_registros);
    expect(linhas.map((l) => [l.titulo, l.apoio])).toEqual([
      ['Comunicação da cobertura', 'confira se quem vendeu já enviou'],
      ['Laudo da coleta, com quem vendeu', 'embrião congelado comprado'],
      ['Nota fiscal do embrião', 'embrião congelado comprado'],
    ]);
    expect(quemEnvia(linhas[0], hoje)).toEqual({
      principal: 'E-26-05 e E-26-06',
      apoio: 'Dama × Faísca',
    });
    expect(quemEnvia(linhas[1], hoje).apoio).toMatch(/^Haras Boa Vista · cobertura em /);
    expect(contasDosPrazos(linhas, hoje).coberturas).toBe(0);
    expect(somarMesesData('2026-08-31', 6)).toBe('2027-02-28');
    expect(somarMesesData('2026-11-02', 6)).toBe('2027-05-02');
  });

  it('anexa o laudo pela pendência e apaga o arquivo trocado', async () => {
    h.respostas.haras_compra_documento = 't1/k1/antigo.pdf';
    comTudo(<Registros />);
    fireEvent.click((await screen.findAllByRole('button', { name: 'Anexar' }))[0]);
    fireEvent.change(screen.getByLabelText(/^Arquivo/), {
      target: { files: [new File(['x'], 'laudo.pdf', { type: 'application/pdf' })] },
    });
    await enviar('Guardar');
    await waitFor(() => expect(h.apagados).toEqual(['t1/k1/antigo.pdf']));
    expect(pedido('haras_compra_documento')[0]).toMatchObject({ p_id: 'k1', p_tipo: 'laudo' });
  });

  it('recusa do servidor não deixa arquivo solto', async () => {
    h.recusa = { haras_compra_documento: 'Compra não encontrada.' };
    comTudo(<Registros />);
    fireEvent.click((await screen.findAllByRole('button', { name: 'Anexar' }))[0]);
    fireEvent.change(screen.getByLabelText(/^Arquivo/), {
      target: { files: [new File(['x'], 'laudo.pdf', { type: 'application/pdf' })] },
    });
    await enviar('Guardar');
    await waitFor(() => expect(h.apagados).toEqual(h.enviados));
    expect(h.avisos.error).toHaveBeenCalledWith('Compra não encontrada.');
  });

  it('comunicação da cobertura e papel que não vai existir saem da lista', async () => {
    comTudo(<Registros />);
    fireEvent.click((await screen.findAllByRole('button', { name: 'Já foi enviada' }))[0]);
    await enviar('Marcar envio');
    await waitFor(() => expect(pedido('haras_registro_enviar')).toHaveLength(1));
    expect(pedido('haras_registro_enviar')[0].p_itens).toEqual([
      expect.objectContaining({ tipo: 'cobertura_compra', compra_id: 'k1' }),
    ]);
    fireEvent.click(screen.getAllByRole('button', { name: 'Anexar' }).at(-1) as HTMLElement);
    fireEvent.click(screen.getByRole('button', { name: 'Não vou ter' }));
    await enviar('Gravar');
    await waitFor(() => expect(pedido('haras_registro_enviar')).toHaveLength(2));
    expect(pedido('haras_registro_enviar')[1]).toMatchObject({
      p_itens: [{ tipo: 'nota_compra', compra_id: 'k1' }],
      p_dados: { dispensado: true },
    });
  });

  it('ficha: origem e custo do potro; quem não vê valores não vê o quadro', async () => {
    const origem = {
      codigo: 'E-26-07',
      comprado_em: '2026-12-22',
      fornecedor: 'Haras Pinhal',
      coletado_em: null,
      transferido_em: '2026-10-26',
      receptora_id: 'r1',
      receptora_nome: 'Safira',
      nota_nome: 'nota.pdf',
      nota_caminho: 't1/k2/nota.pdf',
      laudo_nome: null,
      laudo_caminho: null,
      valor: 15000 as number | null,
    };
    h.respostas.haras_embriao_de_origem = origem;
    const { unmount } = comTudo(<OrigemDoPotro animalId="p" />);
    expect(await screen.findByText('E-26-07, comprado')).toBeInTheDocument();
    expect(screen.getByText('Haras Pinhal, em 22/12/2026')).toBeInTheDocument();
    expect(screen.getByRole('link', { name: 'Safira' })).toHaveAttribute(
      'href',
      '/haras/animal/r1'
    );
    expect(screen.getByRole('button', { name: 'Nota fiscal' })).toBeInTheDocument();
    expect(screen.getAllByText(/R\$\s15\.000,00/)).toHaveLength(2);
    unmount();
    h.respostas.haras_embriao_de_origem = { ...origem, valor: null };
    comTudo(<OrigemDoPotro animalId="p" />);
    await screen.findByText('E-26-07, comprado');
    expect(screen.queryByText('Custo até o nascimento')).toBeNull();
  });
});
