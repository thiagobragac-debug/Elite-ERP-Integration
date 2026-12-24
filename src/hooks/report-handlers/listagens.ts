/** Listagens de estoque, compras, vendas e frota: leem o conjunto do filtro, então os cartões batem com as linhas. */
import { quantos } from '../../lib/concordar';
import { supabase } from '../../lib/supabase';
import type { ReportHandler } from '../../types/reports';
import { getTodayStr, hojeBrasilia } from '../../utils/date';
import {
  formatarMedidor,
  rotuloStatusOS,
  rotuloTipoOS,
  statusOS,
  unidadeMedidor,
} from '../../utils/manutencaoFrota';
import { fetchAllRows, lerPorIds } from '../../utils/supabasePaging';
import { br, cartao, dataDoFiltro, num, paginado, reais, semAcento, somaDe } from './base';

type Linha = Record<string, any>;

const escopo = (tenantId: string, fazendaId?: string): Record<string, string> =>
  fazendaId ? { tenant_id: tenantId, fazenda_id: fazendaId } : { tenant_id: tenantId };

const periodo = (f: Linha = {}) => ({
  inicio: dataDoFiltro(f.dateStart) ?? '1900-01-01',
  fim: dataDoFiltro(f.dateEnd) ?? '2999-12-31',
});

const escolha = (v: unknown) => (v && v !== 'all' ? String(v) : null);
const contem = (busca: unknown, ...campos: unknown[]) => {
  const termo = semAcento(busca);
  return !termo || campos.some((c) => semAcento(c).includes(termo));
};

const somaReais = (campo: string) => ({ de: (l: Linha) => Number(l[campo] || 0), como: reais });

/** Posição de estoque: mesma regra do painel do Estoque (saldo dos depósitos próprios, custo médio do depósito). */
export const posicaoEstoque: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters = {}
) => {
  const [produtos, saldos, minimos] = await Promise.all([
    fetchAllRows<Linha>(
      (de, ate) =>
        supabase
          .from('produtos')
          .select(
            'id, nome, unidade_medida, unidade, estoque_minimo, categoria:categorias_sistema!produtos_categoria_id_fkey(nome)'
          )
          .eq('tenant_id', tenantId)
          .is('deleted_at', null)
          .eq('is_storable', true)
          .order('nome')
          .order('id')
          .range(de, ate) as any
    ),
    fetchAllRows<Linha>((de, ate) => {
      let q = supabase
        .from('saldos_estoque')
        .select(
          'id, produto_id, quantidade, custo_medio, depositos!inner(fazenda_id, deleted_at, de_terceiros)'
        )
        .eq('tenant_id', tenantId)
        .is('depositos.deleted_at', null)
        .eq('depositos.de_terceiros', false);
      if (fazendaId) {
        q = q.eq('depositos.fazenda_id', fazendaId);
      }
      return q.order('id').range(de, ate) as any;
    }),
    fazendaId
      ? fetchAllRows<Linha>(
          (de, ate) =>
            supabase
              .from('produto_parametros_fazenda' as any)
              .select('produto_id, estoque_minimo')
              .eq('tenant_id', tenantId)
              .eq('fazenda_id', fazendaId)
              .order('produto_id')
              .range(de, ate) as any
        )
      : Promise.resolve([] as Linha[]),
  ]);
  const minimoDaFazenda = new Map(
    minimos.filter((m) => m.estoque_minimo !== null).map((m) => [m.produto_id, m.estoque_minimo])
  );
  const posicao = new Map<string, { qtd: number; valor: number }>();
  for (const s of saldos) {
    const p = posicao.get(s.produto_id) ?? { qtd: 0, valor: 0 };
    const qtd = Number(s.quantidade || 0);
    p.qtd += qtd;
    p.valor += qtd > 0 ? qtd * Number(s.custo_medio || 0) : 0;
    posicao.set(s.produto_id, p);
  }
  const situacao = escolha(filters.situacao);
  const linhas = produtos
    .map((p) => {
      const { qtd, valor } = posicao.get(p.id) ?? { qtd: 0, valor: 0 };
      const minimo = Number(minimoDaFazenda.get(p.id) ?? p.estoque_minimo ?? 0);
      const un = p.unidade_medida || p.unidade || 'UN';
      return {
        id: p.id,
        nome: p.nome || '---',
        categoria: p.categoria?.nome || '---',
        qtd,
        saldo: `${num(qtd, 3)} ${un}`,
        custo: qtd > 0 && valor > 0 ? reais(valor / qtd) : '---',
        minimo: minimo > 0 ? `${num(minimo, 3)} ${un}` : '---',
        valor,
        abaixo: minimo > 0 && qtd < minimo,
      };
    })
    .filter(
      (l) =>
        contem(filters.searchTerm, l.nome, l.categoria) &&
        (!situacao || (situacao === 'abaixo' ? l.abaixo : l.qtd > 0))
    );
  return paginado(linhas, page, pageSize, {
    columns: [
      { header: 'Produto', accessor: 'nome' },
      { header: 'Categoria', accessor: 'categoria' },
      { header: 'Saldo', accessor: 'saldo', align: 'right' },
      { header: 'Mínimo', accessor: 'minimo', align: 'right' },
      { header: 'Custo médio', accessor: 'custo', align: 'right' },
      {
        header: 'Valor',
        accessor: (l) => reais(l.valor),
        align: 'right',
        soma: somaReais('valor'),
      },
      { header: 'Situação', accessor: (l) => (l.abaixo ? 'Abaixo do mínimo' : 'Em ordem') },
    ],
    stats: [
      cartao('Valor em estoque', reais(somaDe(linhas, (l) => l.valor)), 'Saldo × custo médio'),
      cartao(
        'Itens',
        num(linhas.length),
        `${num(linhas.filter((l) => l.qtd > 0).length)} com saldo`
      ),
      cartao('Abaixo do mínimo', num(linhas.filter((l) => l.abaixo).length), 'Repor'),
    ],
  });
};

const cancelado = (s: unknown) => /^cancel/i.test(String(s ?? ''));

export const situacaoCompra = (s: unknown) =>
  cancelado(s)
    ? 'Cancelado'
    : s === 'received'
      ? 'Recebido'
      : s === 'partial'
        ? 'Recebido em parte'
        : 'Aguardando entrega';

export const pedidosCompra: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters = {}
) => {
  const p = periodo(filters);
  const pedidos = await fetchAllRows<Linha>(
    (de, ate) =>
      supabase
        .from('pedidos_compra')
        .select(
          'id, numero_pedido, data_pedido, previsao_entrega, valor_total, status, saldo_encerrado, created_at, fornecedor:parceiros(nome)'
        )
        .match(escopo(tenantId, fazendaId))
        .gte('data_pedido', p.inicio)
        .lte('data_pedido', p.fim)
        .order('data_pedido', { ascending: false })
        .order('id')
        .range(de, ate) as any
  );
  const status = escolha(filters.status);
  const linhas = pedidos
    .map(
      (o): Linha => ({
        ...o,
        numero: o.numero_pedido || '---',
        parceiro: o.fornecedor?.nome || '---',
        valor: Number(o.valor_total || 0),
        situacao: o.saldo_encerrado ? 'Encerrado com saldo' : situacaoCompra(o.status),
      })
    )
    .filter(
      (l) => contem(filters.searchTerm, l.numero, l.parceiro) && (!status || l.situacao === status)
    );
  const validos = linhas.filter((l) => l.situacao !== 'Cancelado');
  const abertos = validos.filter((l) => /^Aguardando|em parte$/.test(l.situacao));
  const atrasados = abertos.filter(
    (l) => l.previsao_entrega && String(l.previsao_entrega).slice(0, 10) < getTodayStr()
  );
  return paginado(linhas, page, pageSize, {
    columns: [
      { header: 'Pedido', accessor: 'numero' },
      { header: 'Data', accessor: (l) => br(l.data_pedido) },
      { header: 'Fornecedor', accessor: 'parceiro' },
      { header: 'Previsão de entrega', accessor: (l) => br(l.previsao_entrega) },
      { header: 'Situação', accessor: 'situacao' },
      {
        header: 'Valor',
        accessor: (l) => reais(l.valor),
        align: 'right',
        soma: { de: (l) => (l.situacao === 'Cancelado' ? 0 : l.valor), como: reais },
      },
    ],
    stats: [
      cartao(
        'Comprado',
        reais(somaDe(validos, (l) => l.valor)),
        `${quantos(num(validos.length), 'pedido', 'pedidos')}, sem os cancelados`
      ),
      cartao(
        'A receber',
        reais(somaDe(abertos, (l) => l.valor)),
        `${quantos(num(abertos.length), 'pedido', 'pedidos')} em aberto`
      ),
      cartao('Entrega atrasada', num(atrasados.length), 'Previsão já passou'),
    ],
    meta: linhas.some((l) => l.situacao === 'Cancelado')
      ? { avisos: ['Pedidos cancelados aparecem na lista, mas não entram nos totais.'] }
      : {},
  });
};

export const situacaoVenda = (s: unknown) =>
  cancelado(s) ? 'Cancelado' : s === 'delivered' ? 'Entregue' : 'Em aberto';

export const pedidosVenda: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters = {}
) => {
  const p = periodo(filters);
  const pedidos = await fetchAllRows<Linha>(
    (de, ate) =>
      supabase
        .from('pedidos_venda')
        .select(
          'id, numero_pedido, data_pedido, produto_id, quantidade, unidade, valor_total, status, cliente:parceiros!pedidos_venda_cliente_id_fkey(nome)'
        )
        .match(escopo(tenantId, fazendaId))
        .gte('data_pedido', p.inicio)
        .lte('data_pedido', p.fim)
        .order('data_pedido', { ascending: false })
        .order('id')
        .range(de, ate) as any
  );
  const [itens, produtos] = await Promise.all([
    lerPorIds<Linha>(
      pedidos.map((o) => o.id),
      (bloco) =>
        supabase
          .from('pedidos_venda_itens')
          .select('id, pedido_id, descricao')
          .in('pedido_id', bloco)
          .order('id') as any
    ),
    lerPorIds<Linha>(
      [...new Set(pedidos.map((o) => o.produto_id).filter(Boolean))],
      (bloco) => supabase.from('produtos').select('id, nome').in('id', bloco).order('id') as any
    ),
  ]);
  const doPedido = new Map<string, string[]>();
  itens.forEach((i) =>
    doPedido.set(i.pedido_id, [...(doPedido.get(i.pedido_id) ?? []), i.descricao || 'Item'])
  );
  const nomeProduto = new Map(produtos.map((x) => [x.id, x.nome]));
  const status = escolha(filters.status);
  const linhas = pedidos
    .map((o) => {
      const lista = doPedido.get(o.id) ?? [];
      return {
        ...o,
        numero: o.numero_pedido || '---',
        parceiro: o.cliente?.nome || 'Cliente não informado',
        produto:
          lista.length > 1
            ? `${lista[0]} e mais ${lista.length - 1}`
            : lista[0] || nomeProduto.get(o.produto_id) || '---',
        qtd:
          lista.length > 1 || !o.quantidade
            ? '---'
            : `${num(o.quantidade, 3)} ${o.unidade || 'un'}`,
        valor: Number(o.valor_total || 0),
        situacao: situacaoVenda(o.status),
      };
    })
    .filter(
      (l) =>
        contem(filters.searchTerm, l.numero, l.parceiro, l.produto) &&
        (!status || l.situacao === status)
    );
  const de = (s: string) => linhas.filter((l) => l.situacao === s);
  const validos = linhas.length - de('Cancelado').length;
  return paginado(linhas, page, pageSize, {
    columns: [
      { header: 'Pedido', accessor: 'numero' },
      { header: 'Data', accessor: (l) => br(l.data_pedido) },
      { header: 'Cliente', accessor: 'parceiro' },
      { header: 'Produto', accessor: 'produto' },
      { header: 'Quantidade', accessor: 'qtd', align: 'right' },
      { header: 'Situação', accessor: 'situacao' },
      {
        header: 'Valor',
        accessor: (l) => reais(l.valor),
        align: 'right',
        soma: { de: (l) => (l.situacao === 'Cancelado' ? 0 : l.valor), como: reais },
      },
    ],
    stats: [
      cartao(
        'Entregue',
        reais(somaDe(de('Entregue'), (l) => l.valor)),
        quantos(num(de('Entregue').length), 'pedido', 'pedidos')
      ),
      cartao(
        'Em aberto',
        reais(somaDe(de('Em aberto'), (l) => l.valor)),
        quantos(num(de('Em aberto').length), 'pedido', 'pedidos')
      ),
      cartao(
        'Pedidos entregues',
        validos > 0 ? `${num((de('Entregue').length / validos) * 100, 1)}%` : '---',
        `De ${num(validos)}, sem os cancelados`
      ),
    ],
    meta: {
      avisos: [
        'Venda de gado feita só pelo romaneio, sem pedido, está em Vendas de Gado por Comprador.',
        ...(de('Cancelado').length > 0
          ? ['Pedidos cancelados aparecem na lista, mas não entram nos totais.']
          : []),
      ],
    },
  });
};

export const ordensDeServico: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters = {}
) => {
  const p = periodo(filters);
  const maquina = escolha(filters.maquina);
  const status = escolha(filters.status);
  const ordens = await fetchAllRows<Linha>((de, ate) => {
    let q = supabase
      .from('manutencao_frota')
      .select(
        'id, maquina_id, tipo, descricao, data_inicio, data_fim, custo, status, maquinas!maquina_id(nome)'
      )
      .match(escopo(tenantId, fazendaId))
      .gte('data_inicio', p.inicio)
      .lte('data_inicio', p.fim);
    if (maquina) {
      q = q.eq('maquina_id', maquina);
    }
    return q.order('data_inicio', { ascending: false }).order('id').range(de, ate) as any;
  });
  const linhas = ordens
    .map((o) => ({
      ...o,
      maquina: o.maquinas?.nome || '---',
      tipoOS: rotuloTipoOS(o.tipo),
      servico: o.descricao || '---',
      codigo: statusOS(o.status),
      situacao: rotuloStatusOS(o.status),
      valor: Number(o.custo || 0),
    }))
    .filter((l) => !status || l.codigo === status);
  const validas = linhas.filter((l) => l.codigo !== 'cancelled');
  const total = somaDe(validas, (l) => l.valor);
  return paginado(linhas, page, pageSize, {
    columns: [
      { header: 'Máquina', accessor: 'maquina' },
      { header: 'Tipo', accessor: 'tipoOS' },
      { header: 'Serviço', accessor: 'servico' },
      { header: 'Início', accessor: (l) => br(l.data_inicio) },
      { header: 'Situação', accessor: 'situacao' },
      {
        header: 'Custo',
        accessor: (l) => (l.valor > 0 ? reais(l.valor) : '---'),
        align: 'right',
        soma: { de: (l) => (l.codigo === 'cancelled' ? 0 : l.valor), como: reais },
      },
    ],
    stats: [
      cartao('Custo', reais(total), 'Sem as canceladas'),
      cartao('Ordens de serviço', num(validas.length), 'Sem as canceladas'),
      cartao(
        'Custo médio',
        validas.length > 0 ? reais(total / validas.length) : '---',
        'Por ordem de serviço'
      ),
    ],
  });
};

export const abastecimentosFrota: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters = {}
) => {
  const p = periodo(filters);
  const maquina = escolha(filters.maquina);
  const registros = await fetchAllRows<Linha>((de, ate) => {
    let q = supabase
      .from('abastecimentos')
      .select(
        'id, data, litros, valor_total, valor_medidor, tipo_combustivel, responsavel, maquinas(nome, tipo_medidor)'
      )
      .match(escopo(tenantId, fazendaId))
      .gte('data', p.inicio)
      .lte('data', p.fim);
    if (maquina) {
      q = q.eq('maquina_id', maquina);
    }
    return q.order('data', { ascending: false }).order('id').range(de, ate) as any;
  });
  const litros = somaDe(registros, (r) => r.litros);
  const valor = somaDe(registros, (r) => r.valor_total);
  // a data pode vir com hora: o dia é o de Brasília
  const dia = (d: unknown) =>
    String(d ?? '').length > 10 ? hojeBrasilia(new Date(String(d))) : (d as string);
  return paginado(registros, page, pageSize, {
    columns: [
      { header: 'Data', accessor: (l) => br(dia(l.data)) },
      { header: 'Máquina', accessor: (l) => l.maquinas?.nome || '---' },
      { header: 'Responsável', accessor: (l) => l.responsavel || '---' },
      {
        header: 'Medidor',
        accessor: (l) =>
          l.valor_medidor === null || l.valor_medidor === undefined
            ? '---'
            : formatarMedidor(l.valor_medidor, unidadeMedidor(l.maquinas)),
        align: 'right',
      },
      {
        header: 'Litros',
        accessor: (l) => num(l.litros, 1),
        align: 'right',
        soma: { de: (l) => Number(l.litros || 0), como: (n) => num(n, 1) },
      },
      {
        header: 'Valor',
        accessor: (l) => (Number(l.valor_total) > 0 ? reais(l.valor_total) : '---'),
        align: 'right',
        soma: somaReais('valor_total'),
      },
    ],
    stats: [
      cartao('Litros', `${num(litros, 1)} L`, `${num(registros.length)} abastecimentos`),
      cartao('Custo', reais(valor), 'Soma dos abastecimentos'),
      cartao(
        'Preço médio',
        litros > 0 && valor > 0 ? `${reais(valor / litros)} por litro` : '---',
        'Custo ÷ litros'
      ),
    ],
  });
};
