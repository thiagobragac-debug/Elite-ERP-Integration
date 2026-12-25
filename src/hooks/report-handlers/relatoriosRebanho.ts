/** Relatórios que o produtor entrega a banco, contador, defesa sanitária e sócio (REL-05). */
import { concordar, quantos } from '../../lib/concordar';
import { supabase } from '../../lib/supabase';
import type { ColunaRelatorio, ReportHandler } from '../../types/reports';
import { filtroDeEspecie, rendimentoDaEspecie, soDaEspecie } from '../../constants/especies';
import { calculateAnimalCategory } from '../../utils/animalUtils';
import { getTodayStr, hojeBrasilia } from '../../utils/date';
import {
  mesesEm,
  movimentosEntre,
  permanencias,
  presentesEm,
  sexoEIdade,
  type AnimalDoPeriodo,
  type TransferenciaFazenda,
} from '../../utils/rebanhoNoPeriodo';
import { evolucaoRebanho } from '../../utils/evolucaoRebanho';
import { lerPaginasEmParalelo, lerPorIds } from '../../utils/supabasePaging';
import { agruparRebanho, rebanhoPorCategoria } from '../../utils/valorRebanho';
import { paresDeGanho, type PesagemHome } from '../../pages/Dashboard/homeCalc';
import { fetchParametrosPecuaria } from '../useParametrosPecuaria';
import {
  br,
  cartao,
  comFalhas,
  semParametros,
  dataDoFiltro,
  gmd,
  kg,
  num,
  paginado,
  reais,
  semAcento,
  somaDe,
} from './base';

type Linha = Record<string, any>;

/** Período do filtro; sem escolha, do início do ano até hoje. */
function periodoDe(filters: Record<string, unknown> = {}) {
  const hoje = getTodayStr();
  const fim = dataDoFiltro(filters.dateEnd) ?? hoje;
  return {
    inicio: dataDoFiltro(filters.dateStart) ?? `${hoje.slice(0, 4)}-01-01`,
    fim: fim > hoje ? hoje : fim,
  };
}
const textoDoPeriodo = (p: { inicio: string; fim: string }) => `${br(p.inicio)} a ${br(p.fim)}`;

interface AnimalLido extends AnimalDoPeriodo {
  categoria: string | null;
  categoria_manual: boolean | null;
  especie_id: string | null;
  castrado: boolean | null;
  finalidade: string | null;
  numero_partos: number | null;
  peso_atual: number | null;
  peso_inicial: number | null;
  baixa_peso_kg: number | null;
  baixa_documento: string | null;
  origem_documento: string | null;
  origem_parceiro_nome: string | null;
  fornecedor?: { nome: string } | null;
  compra?: {
    data_chegada: string | null;
    data_compra: string | null;
    gta_numero: string | null;
    gta: string | null;
    nota_fiscal: string | null;
    fornecedor: { nome: string } | null;
  } | null;
  romaneio?: {
    comprador: string | null;
    destino: string | null;
    gta_numero: string | null;
    nfe: string | null;
  } | null;
}

const COLUNAS_ANIMAL =
  'id, sexo, data_nascimento, fazenda_id, status, origem, lote_compra_id, baixa_tipo, baixa_data, data_entrada, ' +
  'created_at, updated_at, categoria, categoria_manual, especie_id, castrado, finalidade, numero_partos, peso_atual, peso_inicial, ' +
  'baixa_peso_kg, baixa_documento, origem_documento, origem_parceiro_nome, ' +
  'fornecedor:parceiros!animais_fornecedor_id_fkey(nome), ' +
  'compra:lotes_compra!animais_lote_compra_id_fkey(data_chegada, data_compra, gta_numero, gta, nota_fiscal, fornecedor:parceiros!lotes_compra_fornecedor_id_fkey(nome)), ' +
  'romaneio:romaneios!animais_romaneio_id_fkey(comprador, destino, gta_numero, nfe)';

const diaBrasilia = (instante: unknown) => hojeBrasilia(new Date(String(instante)));

/** Trechos de permanência do rebanho inteiro. O que saiu antes de `desde` nem é lido. */
async function lerPermanencias(
  tenantId: string,
  fazendaId: string | undefined,
  desde: string,
  especieId?: string
) {
  const [animais, transferencias] = await Promise.all([
    lerPaginasEmParalelo<Linha>(
      (de, ate) =>
        soDaEspecie(
          supabase.from('animais').select(COLUNAS_ANIMAL).eq('tenant_id', tenantId),
          especieId
        )
          .is('deleted_at', null)
          .or(`baixa_data.is.null,baixa_data.gte.${desde}`)
          .order('id')
          .range(de, ate) as any
    ),
    fazendaId
      ? lerPaginasEmParalelo<Linha>(
          (de, ate) =>
            supabase
              .from('historico_movimentacao_animal')
              .select('animal_id, data_movimentacao, fazenda_origem_id, fazenda_id')
              .eq('tenant_id', tenantId)
              .not('fazenda_origem_id', 'is', null)
              .not('fazenda_id', 'is', null)
              .order('data_movimentacao')
              .order('created_at')
              .order('id')
              .range(de, ate) as any
        )
      : Promise.resolve([] as Linha[]),
  ]);
  return permanencias<AnimalLido>(
    animais.map(
      (a) =>
        ({
          ...a,
          criado_em: diaBrasilia(a.created_at),
          atualizado_em: diaBrasilia(a.updated_at ?? a.created_at),
        }) as unknown as AnimalLido
    ),
    transferencias.map(
      (t): TransferenciaFazenda => ({
        animal_id: t.animal_id,
        dia: diaBrasilia(t.data_movimentacao),
        origem: t.fazenda_origem_id,
        destino: t.fazenda_id,
      })
    ),
    fazendaId ?? null
  );
}

/** Totais da tela Evolução do Rebanho, para conferir. null = não deu para conferir. */
async function evolucaoOficial(
  fazendaId: string | undefined,
  inicio: string,
  fim: string,
  especieId?: string
) {
  const { data, error } = await supabase.rpc('rebanho_evolucao', {
    p_fazenda_id: fazendaId ?? null,
    p_ini: inicio,
    p_fim: fim,
    ...filtroDeEspecie(especieId),
  } as any);
  return error ? null : ((data as any)?.totais as Record<string, number> | null);
}

const conferencia = (somado: number, oficial: number | undefined, oque: string): string[] =>
  oficial === undefined || oficial === null
    ? [`Não foi possível conferir ${oque} com a Evolução do Rebanho.`]
    : oficial !== somado
      ? [
          `${oque[0].toUpperCase()}${oque.slice(1)}: ${num(somado)} aqui e ${num(oficial)} na Evolução do Rebanho. Confira transferências entre fazendas a que seu acesso não chega.`,
        ]
      : [];

/** Quantas cabeças de cada categoria havia em uma data, com peso e @. */
export const inventarioPorCategoria: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters = {}
) => {
  const hoje = getTodayStr();
  const pedido = dataDoFiltro(filters.dateEnd);
  const dia = pedido && pedido < hoje ? pedido : hoje;
  const [trechos, parametros, oficial] = await Promise.all([
    lerPermanencias(tenantId, fazendaId, dia, filters.especieId),
    fetchParametrosPecuaria(tenantId),
    evolucaoOficial(fazendaId, dia, dia, filters.especieId),
  ]);
  const presentes = presentesEm(trechos, dia).map((t) => t.animal);

  // Em data passada vale a última pesagem até aquele dia (dos 18 meses anteriores), não o peso de hoje
  const pesoNoDia = new Map<string, number>();
  if (dia < hoje) {
    const corte = new Date(`${dia}T12:00:00`);
    corte.setMonth(corte.getMonth() - 18);
    const pesagens = await lerPaginasEmParalelo<Linha>(
      (de, ate) =>
        soDaEspecie(
          supabase.from('pesagens').select('animal_id, peso').eq('tenant_id', tenantId),
          filters.especieId
        )
          .is('deleted_at', null)
          .gte('data_pesagem', hojeBrasilia(corte))
          .lte('data_pesagem', dia)
          .order('data_pesagem')
          .order('created_at')
          .order('id')
          .range(de, ate) as any
    );
    pesagens.forEach((p) => Number(p.peso) > 0 && pesoNoDia.set(p.animal_id, Number(p.peso)));
  }

  const linhas = rebanhoPorCategoria(
    agruparRebanho(
      presentes.map((a) => {
        const peso =
          dia === hoje
            ? Number(a.peso_atual) || Number(a.peso_inicial) || 0
            : (pesoNoDia.get(a.id) ?? 0);
        const calculada =
          dia === hoje || a.categoria_manual
            ? null
            : calculateAnimalCategory(
                a.sexo ?? '',
                peso || Number(a.peso_inicial) || 0,
                mesesEm(a.data_nascimento, dia) ?? 0,
                parametros,
                {
                  castrado: a.castrado,
                  partos: a.numero_partos,
                  finalidade: a.finalidade,
                  especieId: a.especie_id,
                }
              );
        return {
          especie_id: a.especie_id,
          categoria: calculada && calculada !== 'N/I' ? calculada : a.categoria,
          finalidade: a.finalidade,
          peso_atual: peso,
          peso_inicial: null,
        };
      })
    ),
    parametros.rendimentoCarcacaPct
  );
  const total = presentes.length;
  const pesoTotal = somaDe(linhas, (l) => (l.pesoMedio ?? 0) * l.comPeso);
  const comPeso = somaDe(linhas, (l) => l.comPeso);
  const semPeso = total - comPeso;

  const columns: ColunaRelatorio[] = [
    { header: 'Categoria', accessor: 'categoria' },
    {
      header: 'Cabeças',
      accessor: (l) => num(l.cabecas),
      align: 'right',
      soma: { de: (l) => l.cabecas, como: (n) => num(n) },
    },
    { header: '% do rebanho', accessor: 'parte', align: 'right' },
    { header: 'Peso médio', accessor: 'pesoMedio', align: 'right' },
    {
      header: 'Peso vivo total',
      accessor: (l) => kg(l.peso),
      align: 'right',
      soma: { de: (l) => l.peso, como: (n) => kg(n) },
    },
    {
      header: '@ em pé',
      accessor: (l) => (l.arrobas > 0 ? num(l.arrobas, 1) : '---'),
      align: 'right',
      soma: { de: (l) => l.arrobas, como: (n) => num(n, 1) },
    },
  ];
  const relatorio = paginado(
    linhas.map((l) => ({
      categoria: l.categoria,
      cabecas: l.cabecas,
      parte: `${num((l.cabecas / total) * 100, 1)}%`,
      pesoMedio: kg(l.pesoMedio),
      peso: (l.pesoMedio ?? 0) * l.comPeso,
      arrobas: l.arrobas,
    })),
    page,
    pageSize,
    {
      columns,
      stats: [
        cartao('Cabeças', num(total), `Posição em ${br(dia)}`),
        cartao('Peso médio', comPeso > 0 ? kg(pesoTotal / comPeso) : '---', 'Dos animais com peso'),
        cartao(
          '@ em pé',
          num(
            somaDe(linhas, (l) => l.arrobas),
            0
          ),
          `Rendimento de carcaça de ${num(rendimentoDaEspecie(parametros.rendimentoCarcacaPct, filters.especieId as string | undefined), 1)}%`
        ),
      ],
      meta: {
        periodo: `Posição em ${br(dia)}`,
        avisos: [
          ...(semPeso > 0
            ? [concordar(`${num(semPeso)} cabeça(s) sem peso ficaram fora do peso total e das @.`)]
            : []),
          ...conferencia(total, oficial?.saldo_final, 'o total de cabeças'),
        ],
      },
    }
  );
  return comFalhas(relatorio, [semParametros(parametros)]);
};

/** O sistema não guarda a categoria que o animal tinha em cada data. */
const AVISO_CATEGORIA_DE_HOJE =
  'As categorias são as de hoje: o bezerro que virou novilho no período aparece como novilho desde o início.';

/** Início, entradas, saídas e fim por categoria (a de hoje), com desfrute e mortalidade. */
export const evolucaoDesfrute: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters = {}
) => {
  const p = periodoDe(filters);
  const [trechos, oficial] = await Promise.all([
    lerPermanencias(tenantId, fazendaId, p.inicio, filters.especieId),
    evolucaoOficial(fazendaId, p.inicio, p.fim, filters.especieId),
  ]);
  const r = evolucaoRebanho(trechos, p.inicio, p.fim);
  const cabecas = (header: string, campo: string): ColunaRelatorio => ({
    header,
    accessor: (l) => num(l[campo]),
    align: 'right',
    soma: { de: (l) => l[campo], como: (n) => num(n) },
  });
  const pct = (v: number | null) => (v === null ? '---' : `${num(v, 1)}%`);
  const texto = textoDoPeriodo(p);
  return paginado(r.linhas as unknown as Linha[], page, pageSize, {
    columns: [
      { header: 'Categoria', accessor: 'categoria' },
      cabecas('No início', 'inicio'),
      cabecas('Entradas', 'entradas'),
      cabecas('Vendidos', 'vendidos'),
      cabecas('Abatidos', 'abatidos'),
      cabecas('Mortos', 'mortos'),
      cabecas('Outras saídas', 'outras'),
      cabecas('No fim', 'fim'),
    ],
    stats: [
      cartao('Desfrute', pct(r.desfrutePct), 'Vendidos e abatidos ÷ rebanho médio'),
      cartao('Mortalidade', pct(r.mortalidadePct), 'Mortos ÷ rebanho médio'),
      cartao('Rebanho médio', num(r.rebanhoMedio, 1), 'Média entre início e fim'),
    ],
    meta: {
      periodo: texto,
      avisos: [
        ...(r.linhas.length > 0 ? [AVISO_CATEGORIA_DE_HOJE] : []),
        ...conferencia(
          somaDe(r.linhas, (l) => l.fim),
          oficial?.saldo_final,
          'o rebanho no fim'
        ),
      ],
    },
  });
};

const documento = (...partes: (string | null | undefined)[]) =>
  [...new Set(partes.filter((p): p is string => !!p?.trim()).map((p) => p.trim()))].join(' · ') ||
  '---';

/** Livro de entradas e saídas: data, tipo, sexo e idade, documento e com quem. */
export const movimentacaoRebanho: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters = {}
) => {
  const p = periodoDe(filters);
  const [trechos, oficial, fazendas] = await Promise.all([
    lerPermanencias(tenantId, fazendaId, p.inicio, filters.especieId),
    evolucaoOficial(fazendaId, p.inicio, p.fim, filters.especieId),
    fazendaId
      ? supabase.from('fazendas').select('id, nome').eq('tenant_id', tenantId)
      : Promise.resolve({ data: [] as { id: string; nome: string }[], error: null }),
  ]);
  if (fazendas.error) {
    throw new Error(fazendas.error.message);
  }
  const nomeDaFazenda = new Map((fazendas.data ?? []).map((f) => [f.id, f.nome]));
  const movimentos = movimentosEntre(trechos, p.inicio, p.fim);

  const grupos = new Map<string, Linha>();
  for (const m of movimentos) {
    const a = m.trecho.animal;
    const entrada = m.sentido === 'entrada';
    const transferencia = entrada ? m.trecho.veioPorTransferencia : m.trecho.saiPorTransferencia;
    const outraFazenda = entrada ? m.trecho.deFazenda : m.trecho.paraFazenda;
    const linha = {
      dia: m.dia,
      sentido: m.sentido,
      tipo: m.tipo,
      classe: sexoEIdade(a.sexo, a.data_nascimento, m.dia),
      documento: transferencia
        ? '---'
        : entrada
          ? documento(
              a.compra?.gta_numero || a.compra?.gta
                ? `GTA ${a.compra.gta_numero || a.compra.gta}`
                : null,
              a.compra?.nota_fiscal ? `NF ${a.compra.nota_fiscal}` : null,
              a.compra ? null : a.origem_documento
            )
          : documento(
              a.romaneio?.gta_numero ? `GTA ${a.romaneio.gta_numero}` : null,
              a.romaneio?.nfe ? `NF ${a.romaneio.nfe}` : null,
              a.romaneio ? null : a.baixa_documento
            ),
      parte: transferencia
        ? nomeDaFazenda.get(outraFazenda ?? '') || 'Outra fazenda'
        : (entrada
            ? a.compra?.fornecedor?.nome || a.fornecedor?.nome || a.origem_parceiro_nome
            : a.romaneio?.comprador || a.romaneio?.destino) || '---',
    };
    const chave = JSON.stringify(linha);
    const g = grupos.get(chave) ?? { ...linha, cabecas: 0 };
    g.cabecas++;
    grupos.set(chave, g);
  }
  const filtroTipo = String(filters.tipo ?? '');
  const linhas = [...grupos.values()]
    .filter(
      (l) =>
        !filtroTipo || filtroTipo === 'all' || l.sentido === filtroTipo || l.tipo === filtroTipo
    )
    .sort(
      (a, b) =>
        a.dia.localeCompare(b.dia) ||
        a.tipo.localeCompare(b.tipo) ||
        a.classe.localeCompare(b.classe)
    );
  const entradas = movimentos.filter((m) => m.sentido === 'entrada').length;
  const saidas = movimentos.length - entradas;
  const final = presentesEm(trechos, p.fim).length;
  const inicial = final - entradas + saidas;

  const columns: ColunaRelatorio[] = [
    { header: 'Data', accessor: (l) => br(l.dia) },
    { header: 'Movimento', accessor: 'tipo' },
    { header: 'Sexo e idade', accessor: 'classe' },
    {
      header: 'Entraram',
      accessor: (l) => (l.sentido === 'entrada' ? num(l.cabecas) : ''),
      align: 'right',
      soma: { de: (l) => (l.sentido === 'entrada' ? l.cabecas : 0), como: (n) => num(n) },
    },
    {
      header: 'Saíram',
      accessor: (l) => (l.sentido === 'saida' ? num(l.cabecas) : ''),
      align: 'right',
      soma: { de: (l) => (l.sentido === 'saida' ? l.cabecas : 0), como: (n) => num(n) },
    },
    { header: 'Documento', accessor: 'documento' },
    { header: 'Origem ou destino', accessor: 'parte' },
  ];
  return paginado(linhas, page, pageSize, {
    columns,
    stats: [
      cartao('Rebanho no início', num(inicial), `Abertura de ${br(p.inicio)}`),
      cartao('Entradas', num(entradas), 'Nascimentos, compras e outras'),
      cartao('Saídas', num(saidas), 'Vendas, abates, mortes e outras'),
      cartao('Rebanho no fim', num(final), `Fechamento de ${br(p.fim)}`),
    ],
    meta: {
      periodo: textoDoPeriodo(p),
      avisos: conferencia(final, oficial?.saldo_final, 'o rebanho no fim'),
    },
  });
};

interface PesagemLida extends PesagemHome {
  id: string;
  animais: {
    brinco: string | null;
    lote_id: string | null;
    lote_saida_id: string | null;
    sexo: string | null;
    categoria: string | null;
  };
}

/** Pesagens do período e a anterior de cada animal (que pode ser de antes do período). */
async function lerPesagens(
  tenantId: string,
  fazendaId: string | undefined,
  p: { inicio: string | null; fim: string },
  filtros: { lote?: string; busca?: string; especieId?: string } = {}
) {
  const consulta = () => {
    let q = supabase
      .from('pesagens')
      .select(
        'id, animal_id, peso, data_pesagem, created_at, animais!inner(brinco, lote_id, lote_saida_id, sexo, categoria, deleted_at)'
      )
      .eq('tenant_id', tenantId)
      .is('deleted_at', null)
      .is('animais.deleted_at', null)
      .gt('peso', 0);
    if (fazendaId) {
      q = q.eq('fazenda_id', fazendaId);
    }
    return soDaEspecie(q, filtros.especieId);
  };
  const doPeriodo = await lerPaginasEmParalelo<PesagemLida>((de, ate) => {
    let q = consulta().lte('data_pesagem', p.fim);
    if (p.inicio) {
      q = q.gte('data_pesagem', p.inicio);
    }
    if (filtros.lote) {
      q = q.eq('animais.lote_id', filtros.lote);
    }
    if (filtros.busca) {
      q = q.ilike('animais.brinco', `%${filtros.busca.replace(/[%,()*\\]/g, '')}%`);
    }
    return q.order('data_pesagem').order('created_at').order('id').range(de, ate) as any;
  });
  if (!p.inicio || doPeriodo.length === 0) {
    return { doPeriodo, anteriores: [] as PesagemLida[] };
  }
  const ids = [...new Set(doPeriodo.map((x) => x.animal_id))];
  const antes = await lerPorIds<PesagemLida>(
    ids,
    (bloco) =>
      consulta()
        .in('animal_id', bloco)
        .lt('data_pesagem', p.inicio as string)
        .order('data_pesagem')
        .order('created_at')
        .order('id') as any
  );
  const ultima = new Map(antes.map((x) => [x.animal_id, x]));
  return { doPeriodo, anteriores: [...ultima.values()] };
}

/** Cada pesagem com a anterior do mesmo animal e o ganho entre as duas. */
export const ganhoDePeso: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters = {}
) => {
  const hoje = getTodayStr();
  const p = { inicio: dataDoFiltro(filters.dateStart), fim: dataDoFiltro(filters.dateEnd) ?? hoje };
  const { doPeriodo, anteriores } = await lerPesagens(tenantId, fazendaId, p, {
    lote: filters.lote && filters.lote !== 'all' ? String(filters.lote) : undefined,
    busca: String(filters.searchTerm ?? '').trim() || undefined,
    especieId: filters.especieId,
  });
  const lotes = new Map<string, string>();
  const idsLote = [
    ...new Set(doPeriodo.map((x) => x.animais.lote_id).filter((x): x is string => !!x)),
  ];
  (
    await lerPorIds<Linha>(
      idsLote,
      (bloco) => supabase.from('lotes').select('id, nome').in('id', bloco).order('id') as any
    )
  ).forEach((l) => lotes.set(l.id, l.nome));

  const ultima = new Map<string, PesagemLida>(anteriores.map((x) => [x.animal_id, x]));
  let ganhoTotal = 0;
  let diasTotal = 0;
  let descartadas = 0;
  const linhas = doPeriodo.map((x) => {
    const antes = ultima.get(x.animal_id);
    ultima.set(x.animal_id, x);
    const [par] = antes ? paresDeGanho([antes, x]) : [];
    if (antes && !par && antes.data_pesagem !== x.data_pesagem) {
      descartadas++;
    }
    if (par) {
      ganhoTotal += par.ganho;
      diasTotal += par.dias;
    }
    return {
      id: x.id,
      brinco: x.animais.brinco || '---',
      lote: lotes.get(x.animais.lote_id ?? '') || 'Sem lote',
      data: br(x.data_pesagem),
      peso: kg(x.peso, 1),
      anterior: antes ? `${kg(antes.peso, 1)} em ${br(antes.data_pesagem)}` : 'primeira pesagem',
      dias: par ? num(par.dias) : '---',
      ganho: par ? `${par.ganho > 0 ? '+' : ''}${num(par.ganho, 1)} kg` : '---',
      gmd: gmd(par ? par.ganho / par.dias : null),
    };
  });
  const animais = new Set(doPeriodo.map((x) => x.animal_id)).size;
  const ultimoPeso = new Map(doPeriodo.map((x) => [x.animal_id, Number(x.peso)]));
  return paginado(linhas.reverse(), page, pageSize, {
    columns: [
      { header: 'Brinco', accessor: 'brinco' },
      { header: 'Lote', accessor: 'lote' },
      { header: 'Data', accessor: 'data' },
      { header: 'Peso', accessor: 'peso', align: 'right' },
      { header: 'Pesagem anterior', accessor: 'anterior' },
      { header: 'Dias', accessor: 'dias', align: 'right' },
      { header: 'Ganho', accessor: 'ganho', align: 'right' },
      { header: 'GMD', accessor: 'gmd', align: 'right' },
    ],
    stats: [
      cartao(
        'GMD',
        gmd(diasTotal > 0 ? ganhoTotal / diasTotal : null),
        'Ganho total ÷ dias entre pesagens'
      ),
      cartao('Pesagens', num(doPeriodo.length), quantos(num(animais), 'animal', 'animais')),
      cartao(
        'Último peso médio',
        animais > 0 ? kg(somaDe([...ultimoPeso.values()], (v) => v) / animais, 1) : '---',
        'Última pesagem de cada animal no período'
      ),
    ],
    meta: {
      ...(p.inicio ? {} : { periodo: `Todas as pesagens até ${br(p.fim)}` }),
      avisos:
        descartadas > 0
          ? [
              concordar(
                `${num(descartadas)} intervalo(s) com ganho acima de 5 kg por dia ficaram fora do GMD: confira o peso digitado.`
              ),
            ]
          : [],
    },
  });
};

/** GMD medido de cada lote no período contra a meta do lote. */
export const ganhoPorLote: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters = {}
) => {
  const p = periodoDe(filters);
  const { doPeriodo, anteriores } = await lerPesagens(tenantId, fazendaId, p, {
    especieId: filters.especieId,
  });
  // quem já saiu conta no lote em que terminou
  const loteDe = (x: PesagemLida) => x.animais.lote_id ?? x.animais.lote_saida_id;
  const todas = [...anteriores, ...doPeriodo].map((x) => ({
    ...x,
    animais: { ...x.animais, lote_id: loteDe(x) },
  }));
  const grupos = new Map<
    string,
    {
      animais: Set<string>;
      pesados: Set<string>;
      ganho: number;
      dias: number;
      primeiro: Map<string, number>;
      ultimo: Map<string, number>;
    }
  >();
  const grupo = (lote: string | null) => {
    const id = lote ?? '';
    const g = grupos.get(id) ?? {
      animais: new Set<string>(),
      pesados: new Set<string>(),
      ganho: 0,
      dias: 0,
      primeiro: new Map<string, number>(),
      ultimo: new Map<string, number>(),
    };
    grupos.set(id, g);
    return g;
  };
  for (const x of todas) {
    const g = grupo(x.animais.lote_id ?? null);
    g.pesados.add(x.animal_id);
    if (!g.primeiro.has(x.animal_id)) {
      g.primeiro.set(x.animal_id, Number(x.peso));
    }
    g.ultimo.set(x.animal_id, Number(x.peso));
  }
  for (const par of paresDeGanho(todas)) {
    const g = grupo(par.lote);
    g.animais.add(par.animal);
    g.ganho += par.ganho;
    g.dias += par.dias;
  }
  const nomes = new Map<string, Linha>();
  (
    await lerPorIds<Linha>(
      [...grupos.keys()].filter(Boolean),
      (bloco) =>
        supabase
          .from('lotes')
          .select('id, nome, finalidade, gmd_alvo')
          .in('id', bloco)
          .order('id') as any
    )
  ).forEach((l) => nomes.set(l.id, l));

  const media = (m: Map<string, number>, so: Set<string>) =>
    so.size > 0 ? somaDe([...so], (id) => m.get(id)) / so.size : null;
  const linhas = [...grupos]
    .map(([id, g]) => {
      const lote = nomes.get(id);
      const medido = g.dias > 0 ? g.ganho / g.dias : null;
      const meta = Number(lote?.gmd_alvo) > 0 ? Number(lote?.gmd_alvo) : null;
      return {
        lote: id ? (lote?.nome ?? 'Lote excluído') : 'Sem lote',
        finalidade: lote?.finalidade || '---',
        animais: num(g.animais.size),
        inicial: kg(media(g.primeiro, g.animais), 1),
        final: kg(media(g.ultimo, g.animais), 1),
        dias: g.animais.size > 0 ? num(g.dias / g.animais.size) : '---',
        ganhoKg: g.ganho,
        ganho: g.dias > 0 ? `${num(g.ganho)} kg` : '---',
        gmd: medido === null ? 'só uma pesagem' : gmd(medido),
        meta: gmd(meta),
        desvio:
          medido !== null && meta !== null
            ? `${medido >= meta ? '+' : ''}${num(((medido - meta) / meta) * 100, 1)}%`
            : '---',
      };
    })
    .sort((a, b) => a.lote.localeCompare(b.lote, 'pt-BR', { numeric: true }));
  const ganho = somaDe([...grupos.values()], (g) => g.ganho);
  const dias = somaDe([...grupos.values()], (g) => g.dias);
  return paginado(linhas, page, pageSize, {
    columns: [
      { header: 'Lote', accessor: 'lote' },
      { header: 'Finalidade', accessor: 'finalidade' },
      { header: 'Animais', accessor: 'animais', align: 'right' },
      { header: 'Peso inicial', accessor: 'inicial', align: 'right' },
      { header: 'Peso final', accessor: 'final', align: 'right' },
      { header: 'Dias médios', accessor: 'dias', align: 'right' },
      {
        header: 'Ganho total',
        accessor: 'ganho',
        align: 'right',
        soma: { de: (l) => l.ganhoKg, como: (n) => `${num(n)} kg` },
      },
      { header: 'GMD', accessor: 'gmd', align: 'right' },
      { header: 'Meta', accessor: 'meta', align: 'right' },
      { header: 'Desvio', accessor: 'desvio', align: 'right' },
    ],
    stats: [
      cartao(
        'GMD do período',
        gmd(dias > 0 ? ganho / dias : null),
        'Ganho total ÷ dias entre pesagens'
      ),
      cartao('Ganho total', `${num(ganho)} kg`, 'Soma dos animais com duas pesagens'),
      cartao('Lotes', num(linhas.length), 'Com pesagem no período'),
    ],
    meta: { periodo: textoDoPeriodo(p) },
  });
};

/** Ciclos de confinamento encerrados no período: desempenho, mortes e custo. */
export const fechamentoConfinamento: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters = {}
) => {
  const p = periodoDe(filters);
  const ciclos = await lerPaginasEmParalelo<Linha>((de, ate) => {
    let q = supabase
      .from('confinamento')
      .select('*, lotes(nome)')
      .eq('tenant_id', tenantId)
      .is('deleted_at', null)
      .eq('status', 'archived')
      .gte('data_fim', p.inicio)
      .lte('data_fim', p.fim);
    q = soDaEspecie(q, filters.especieId);
    if (fazendaId) {
      q = q.eq('fazenda_id', fazendaId);
    }
    return q.order('data_fim').order('id').range(de, ate) as any;
  });
  // custo_total_ciclo já vem sem a compra do boi magro (mesma conta da ficha e do fechamento)
  const custoPorArroba = (c: Linha) =>
    Number(c.custo_total_ciclo) > 0 && Number(c.arrobas_produzidas) > 0
      ? Number(c.custo_total_ciclo) / Number(c.arrobas_produzidas)
      : null;
  const busca = semAcento(filters.searchTerm);
  const vistos = ciclos.filter(
    (c) => !busca || semAcento(`${c.nome_curral} ${c.lotes?.nome ?? ''}`).includes(busca)
  );
  const linhas = vistos.map((c) => ({
    ...c,
    curral: c.nome_curral || '---',
    lote: c.lotes?.nome || '---',
    entrada: br(c.data_inicio),
    saida: br(c.data_fim),
  }));
  const entraram = somaDe(vistos, (c) => c.cabecas_entrada);
  const mortes = somaDe(vistos, (c) => c.mortes);
  const animalDias = somaDe(vistos, (c) => c.animal_dias);
  const arrobas = somaDe(vistos, (c) => c.arrobas_produzidas);
  const comGmd = vistos.filter((c) => c.gmd_realizado !== null && Number(c.animal_dias) > 0);
  const diasComGmd = somaDe(comGmd, (c) => c.animal_dias);
  const inteiro = (campo: string): ColunaRelatorio['soma'] => ({
    de: (l) => Number(l[campo] || 0),
    como: (n) => num(n),
  });
  return paginado(linhas, page, pageSize, {
    columns: [
      { header: 'Curral', accessor: 'curral' },
      { header: 'Lote', accessor: 'lote' },
      { header: 'Entrada', accessor: 'entrada' },
      { header: 'Saída', accessor: 'saida' },
      { header: 'Dias', accessor: (l) => num(l.dof_real), align: 'right' },
      {
        header: 'Entraram',
        accessor: (l) => num(l.cabecas_entrada),
        align: 'right',
        soma: inteiro('cabecas_entrada'),
      },
      {
        header: 'Saíram',
        accessor: (l) => num(l.cabecas_saida),
        align: 'right',
        soma: inteiro('cabecas_saida'),
      },
      { header: 'Mortes', accessor: (l) => num(l.mortes), align: 'right', soma: inteiro('mortes') },
      { header: 'Peso entrada', accessor: (l) => kg(l.peso_entrada, 1), align: 'right' },
      { header: 'Peso saída', accessor: (l) => kg(l.peso_final, 1), align: 'right' },
      {
        header: 'GMD',
        accessor: (l) => gmd(l.gmd_realizado === null ? null : Number(l.gmd_realizado)),
        align: 'right',
      },
      {
        header: '@ produzidas',
        accessor: (l) => num(l.arrobas_produzidas, 1),
        align: 'right',
        soma: { de: (l) => Number(l.arrobas_produzidas || 0), como: (n) => num(n, 1) },
      },
      {
        header: 'Custo do ciclo',
        accessor: (l) => reais(l.custo_total_ciclo),
        align: 'right',
        soma: { de: (l) => Number(l.custo_total_ciclo || 0), como: reais },
      },
      { header: 'Custo por @', accessor: (l) => reais(custoPorArroba(l)), align: 'right' },
      { header: 'Destino', accessor: (l) => documento(l.destino, l.gta ? `GTA ${l.gta}` : null) },
    ],
    stats: [
      cartao('Ciclos encerrados', num(vistos.length), textoDoPeriodo(p)),
      cartao(
        'GMD médio',
        gmd(
          diasComGmd > 0
            ? somaDe(comGmd, (c) => Number(c.gmd_realizado) * Number(c.animal_dias)) / diasComGmd
            : null
        ),
        `Pesado por ${num(animalDias)} dias-animal`
      ),
      cartao(
        'Mortalidade',
        entraram > 0 ? `${num((mortes / entraram) * 100, 2)}%` : '---',
        `${num(mortes)} de ${num(entraram)} cabeças`
      ),
      cartao('@ produzidas', num(arrobas, 1), 'Soma dos ciclos'),
    ],
    meta: {
      periodo: textoDoPeriodo(p),
      avisos: [
        'Custo por @: custo do ciclo sem a compra dos animais, dividido pelas @ produzidas.',
      ],
    },
  });
};
