/**
 * Preparo do campo (UX-03): com sinal, baixa e guarda no aparelho as listas que as quatro
 * tarefas de campo precisam para abrir SEM sinal — pesagem em lote, manejo sanitário, trato e
 * abastecimento. As telas leem a mesma cópia (mesmas chaves) quando o servidor não responde.
 * As consultas do carrinho e da pesagem são as mesmas das telas (carrinhoCampo.ts, pesagemCampo.ts).
 */
import { supabase } from './supabase';
import { lerTudo, fetchAllRows } from '../utils/supabasePaging';
import { cacheGet, cacheSet } from './offlineCache';
import { chaveListaCampo } from './listaComCache';
import { buscarAcompanhamento, chaveDoAcompanhamento } from './harasControle';
import { listasFrotaCampo } from './listasFrotaCampo';
import { LISTAS_DO_TRATO } from './tratoCampo';
import { chaveCochoDia } from './cochoOffline';
import { LISTAS_DE_HOJE } from './hojeNoCampo';
import { hojeBrasilia } from '../utils/date';
import {
  buscarHistoricoAbastecimento,
  chaveHistoricoAbastecimento,
  guardarSaldosDosDepositos,
} from './saldoCampo';
import { buscarDepositosDoCarrinho, buscarProdutosDoCarrinho } from './carrinhoCampo';
import {
  buscarAnimaisPesaveis,
  chaveCachePesagemAnimais,
  chaveCachePesagemLotes,
  montarLinhasPesagem,
  type EscopoPesagem,
} from './pesagemCampo';

/** Chaves das listas do Modo Campo (a tela lê sob as mesmas chaves em que o preparo grava). */
export const CHAVES_CAMPO = {
  lotes: (t: string, escopo: string | null | undefined) =>
    chaveListaCampo('lotes_campo', t, escopo),
  pastos: (t: string, escopo: string | null | undefined) =>
    chaveListaCampo('pastos_campo', t, escopo),
  animaisVivos: (t: string, escopo: string | null | undefined) =>
    chaveListaCampo('animais_vivos_campo', t, escopo),
};

export interface ContextoCampo {
  tenantId: string;
  farmId: string | null;
  isGlobalMode: boolean;
  applyFarmFilter: (query: any) => any;
  /** Haras contratado e liberado para a pessoa: guarda também as éguas em acompanhamento. */
  haras?: boolean;
  /** `false` = parar: a pessoa saiu da conta ou o sinal caiu. O que falta não é pedido nem gravado. */
  continuar?: () => boolean;
}

function conferirSeContinua(ctx: ContextoCampo): void {
  if (ctx.continuar && !ctx.continuar()) {
    throw new Error('preparo interrompido');
  }
}

export interface ItemPreparado {
  tarefa: string;
  lista: string;
  ok: boolean;
  quantidade: number;
  erro?: string;
}

/** Lista baixada nesta mesma preparação; se aquele passo falhou, este não tem de onde partir. */
async function cacheGetLista(chave: string): Promise<any[]> {
  const guardada = await cacheGet<any[]>(chave);
  if (!guardada) {
    throw new Error('a lista anterior não foi baixada');
  }
  return guardada.data;
}

type Fonte = () => PromiseLike<{ data: any[] | null; error?: unknown }>;

async function baixar(
  ctx: ContextoCampo,
  tarefa: string,
  lista: string,
  chave: string,
  fonte: Fonte
): Promise<ItemPreparado> {
  try {
    conferirSeContinua(ctx);
    const { data, error } = await fonte();
    if (error || !data) {
      return {
        tarefa,
        lista,
        ok: false,
        quantidade: 0,
        erro: String((error as Error)?.message ?? 'sem resposta do servidor'),
      };
    }
    conferirSeContinua(ctx);
    await cacheSet(chave, data);
    return { tarefa, lista, ok: true, quantidade: data.length };
  } catch (e) {
    return { tarefa, lista, ok: false, quantidade: 0, erro: String((e as Error)?.message ?? e) };
  }
}

export async function prepararParaCampo(ctx: ContextoCampo): Promise<ItemPreparado[]> {
  const { tenantId: t, farmId, isGlobalMode, applyFarmFilter } = ctx;
  const esc: EscopoPesagem = { tenantId: t, farmId, isGlobalMode };
  const out: ItemPreparado[] = [];
  const gravar = async (chave: string, dados: unknown) => {
    conferirSeContinua(ctx);
    await cacheSet(chave, dados);
  };
  const baixarLista = (tarefa: string, lista: string, chave: string, fonte: Fonte) =>
    baixar(ctx, tarefa, lista, chave, fonte);

  // 1) Pesagem em lote: lotes ativos e, de cada lote, os animais com o peso anterior
  const lotes = await (async () => {
    try {
      const { data, error } = await applyFarmFilter(
        supabase.from('lotes').select('id, nome').eq('tenant_id', t).eq('status', 'ATIVO')
      );
      if (error || !data) {
        throw error ?? new Error('sem resposta do servidor');
      }
      await gravar(chaveCachePesagemLotes(esc), data);
      out.push({ tarefa: 'Pesagem em lote', lista: 'Lotes', ok: true, quantidade: data.length });
      return data as { id: string; nome: string }[];
    } catch (e) {
      out.push({
        tarefa: 'Pesagem em lote',
        lista: 'Lotes',
        ok: false,
        quantidade: 0,
        erro: String((e as Error)?.message ?? e),
      });
      return [];
    }
  })();
  // "Todos os animais ativos" é o filtro padrão da tela (chave sem lote), então também entra
  for (const lote of [{ id: '', nome: 'Todos os animais' }, ...lotes]) {
    try {
      conferirSeContinua(ctx);
      // eslint-disable-next-line no-await-in-loop
      const animais = await buscarAnimaisPesaveis(esc, lote.id);
      // eslint-disable-next-line no-await-in-loop
      const { linhas } = await montarLinhasPesagem(t, animais);
      // eslint-disable-next-line no-await-in-loop
      await gravar(chaveCachePesagemAnimais(esc, lote.id), linhas);
      out.push({
        tarefa: 'Pesagem em lote',
        lista: `Animais · ${lote.nome}`,
        ok: true,
        quantidade: linhas.length,
      });
    } catch (e) {
      out.push({
        tarefa: 'Pesagem em lote',
        lista: `Animais · ${lote.nome}`,
        ok: false,
        quantidade: 0,
        erro: String((e as Error)?.message ?? e),
      });
    }
  }

  // 2) Carrinho de consumo (depósitos e produtos): sanidade, trato e abastecimento
  out.push(
    await baixarLista(
      'Sanidade, trato e abastecimento',
      'Depósitos',
      chaveListaCampo('carrinho_depositos', t, farmId),
      () => buscarDepositosDoCarrinho(applyFarmFilter, t)
    )
  );
  for (const [modulo, tarefa] of [
    ['bovinocultura_sanidade', 'Sanidade'],
    ['bovinocultura_nutricao', 'Trato (nutrição)'],
    ['frota_abastecimento', 'Abastecimento'],
  ] as const) {
    out.push(
      await baixarLista(
        tarefa,
        'Produtos',
        chaveListaCampo('carrinho_produtos', t, modulo, 'consumption'),
        () => buscarProdutosDoCarrinho(t, modulo, 'consumption')
      )
    );
  }

  // 2b) Saldo de cada produto do carrinho em cada depósito (o "antes/depois" da baixa)
  try {
    const deps = (await cacheGetLista(chaveListaCampo('carrinho_depositos', t, farmId))).map(
      (d: any) => d.id as string
    );
    const prodIds = new Set<string>();
    for (const modulo of [
      'bovinocultura_sanidade',
      'bovinocultura_nutricao',
      'frota_abastecimento',
    ]) {
      // eslint-disable-next-line no-await-in-loop
      (await cacheGetLista(chaveListaCampo('carrinho_produtos', t, modulo, 'consumption'))).forEach(
        (p: any) => prodIds.add(p.id)
      );
    }
    const r = await guardarSaldosDosDepositos(t, deps, [...prodIds], () => conferirSeContinua(ctx));
    out.push({
      tarefa: 'Sanidade, trato e abastecimento',
      lista: 'Saldos por depósito',
      ok: true,
      quantidade: r.linhas,
    });
  } catch (e) {
    out.push({
      tarefa: 'Sanidade, trato e abastecimento',
      lista: 'Saldos por depósito',
      ok: false,
      quantidade: 0,
      erro: String((e as Error)?.message ?? e),
    });
  }

  // 2c) Quadro do cocho de hoje (Modo Campo > Cocho)
  try {
    const hoje = hojeBrasilia();
    const { data, error } = await (supabase as any).rpc('get_cocho_dia', {
      p_tenant_id: t,
      p_fazenda_id: farmId || null,
      p_data: hoje,
    });
    if (error || !data) {
      throw new Error(error?.message ?? 'sem resposta do servidor');
    }
    await gravar(chaveCochoDia(t, farmId || null, hoje), data);
    out.push({
      tarefa: 'Leitura de cocho',
      lista: 'Lotes do dia',
      ok: true,
      quantidade: data.lotes?.length ?? 0,
    });
  } catch (e) {
    out.push({
      tarefa: 'Leitura de cocho',
      lista: 'Lotes do dia',
      ok: false,
      quantidade: 0,
      erro: String((e as Error)?.message ?? e),
    });
  }

  // 2d) Trato: dietas, a dieta de cada lote e o plano do confinamento
  for (const [lista, l] of [
    ['Dietas', LISTAS_DO_TRATO.dietas],
    ['Dieta de cada lote', LISTAS_DO_TRATO.lotes],
    ['Plano de dietas', LISTAS_DO_TRATO.planos],
  ] as const) {
    out.push(
      // eslint-disable-next-line no-await-in-loop
      await baixarLista('Trato (nutrição)', lista, l.chave(t, farmId), () =>
        l.buscar(t, applyFarmFilter)
      )
    );
  }

  // 3) Abastecimento: mesmas listas e chaves do formulário (FuelForm)
  const ab = 'Abastecimento';
  out.push(
    await baixarLista(ab, 'Máquinas', chaveListaCampo('abastecimento_maquinas', t), () =>
      supabase.from('maquinas').select('*').eq('tenant_id', t).neq('status', 'inactive')
    ),
    await baixarLista(ab, 'Tanques', chaveListaCampo('abastecimento_tanques', t, farmId), () =>
      applyFarmFilter(supabase.from('depositos').select('id, nome').eq('tenant_id', t))
        .eq('status', 'ativo')
        .is('deleted_at', null)
        .eq('tipo', 'Tanque')
    ),
    await baixarLista(ab, 'Operadores', chaveListaCampo('abastecimento_operadores', t), () =>
      supabase
        .from('vw_frota_operadores')
        .select('id, nome, situacao_cnh, dias_cnh')
        .eq('tenant_id', t)
        .eq('ativo', true)
        .order('nome')
    ),
    await baixarLista(ab, 'Usuários', chaveListaCampo('abastecimento_usuarios', t), () =>
      supabase.from('profiles').select('id, full_name').eq('tenant_id', t)
    ),
    await baixarLista(ab, 'Fornecedores', chaveListaCampo('abastecimento_fornecedores', t), () =>
      lerTudo<any>(
        supabase
          .from('parceiros')
          .select('id, nome, fantasia, contato')
          .eq('tenant_id', t)
          .eq('is_supplier', true)
          .order('nome')
          .order('id')
      )
    )
  );

  // 3b) Última leitura do medidor e histórico de consumo de cada máquina
  try {
    const maquinas = await cacheGetLista(chaveListaCampo('abastecimento_maquinas', t));
    let linhas = 0;
    for (const m of maquinas as any[]) {
      conferirSeContinua(ctx);
      // eslint-disable-next-line no-await-in-loop
      const { data, error } = await buscarHistoricoAbastecimento(m.id);
      if (error || !data) {
        throw error ?? new Error('sem resposta do servidor');
      }
      // eslint-disable-next-line no-await-in-loop
      await gravar(chaveHistoricoAbastecimento(t, m.id), data);
      linhas += data.length;
    }
    out.push({
      tarefa: ab,
      lista: 'Medidor e histórico das máquinas',
      ok: true,
      quantidade: linhas,
    });
  } catch (e) {
    out.push({
      tarefa: ab,
      lista: 'Medidor e histórico das máquinas',
      ok: false,
      quantidade: 0,
      erro: String((e as Error)?.message ?? e),
    });
  }

  // 3c) Frota no campo: abastecer, apontar uso, avisar defeito e checklist (FRO-03)
  const fr = 'Frota no campo';
  const escopoFrota = isGlobalMode ? 'global' : farmId;
  const L = listasFrotaCampo;
  out.push(
    await baixarLista(fr, 'Máquinas', L.maquinas.chave(t, escopoFrota), () =>
      L.maquinas.buscar(t, applyFarmFilter)
    ),
    await baixarLista(fr, 'Lotes', L.lotes.chave(t, escopoFrota), () =>
      L.lotes.buscar(t, applyFarmFilter)
    ),
    await baixarLista(fr, 'Pastos', L.pastos.chave(t, escopoFrota), () =>
      L.pastos.buscar(t, applyFarmFilter)
    ),
    await baixarLista(fr, 'Operadores', L.operadores.chave(t), () => L.operadores.buscar(t)),
    await baixarLista(fr, 'Modelos de checklist', L.checklistModelos.chave(t), () =>
      L.checklistModelos.buscar(t)
    ),
    await baixarLista(fr, 'Tanques', L.tanques.chave(t, farmId), () =>
      L.tanques.buscar(t, applyFarmFilter)
    )
  );
  const tanques = (await cacheGet<{ id: string; nome: string }[]>(L.tanques.chave(t, farmId)))
    ?.data;
  for (const tq of tanques ?? []) {
    out.push(
      // eslint-disable-next-line no-await-in-loop
      await baixarLista(fr, `Combustível · ${tq.nome}`, L.combustiveis.chave(t, tq.id), () =>
        L.combustiveis.buscar(t, tq.id)
      )
    );
  }

  // Nascimento: fazenda e raça são obrigatórias no cadastro do animal
  out.push(
    await baixarLista('Nascimento', 'Fazendas', chaveListaCampo('animal_fazendas', t), () =>
      supabase.from('fazendas').select('id, nome').eq('tenant_id', t).order('nome')
    ),
    await baixarLista('Nascimento', 'Raças', chaveListaCampo('animal_racas', t), () =>
      supabase
        .from('categorias_sistema')
        .select('id, nome')
        .eq('tenant_id', t)
        .eq('modulo', 'racas')
        .eq('is_active', true)
        .order('nome')
    )
  );

  // "O que fazer hoje": o que o quadro do cocho, acima, não traz
  const deHoje = {
    tenantId: t,
    fazendaId: isGlobalMode ? null : farmId,
    filtro: applyFarmFilter,
  };
  for (const [lista, l] of [
    ['Vacinas do calendário', LISTAS_DE_HOJE.vacinas],
    ['Partos previstos', LISTAS_DE_HOJE.partos],
    ['Checklists das máquinas', LISTAS_DE_HOJE.checklists],
  ] as const) {
    out.push(
      // eslint-disable-next-line no-await-in-loop
      await baixarLista('O que fazer hoje', lista, l.chave(deHoje), () => l.buscar(deHoje))
    );
  }

  if (ctx.haras) {
    const fazendaDasEguas = isGlobalMode ? null : farmId;
    out.push(
      await baixarLista(
        'Controlar égua',
        'Éguas em acompanhamento',
        chaveDoAcompanhamento(t, fazendaDasEguas),
        () => buscarAcompanhamento(fazendaDasEguas)
      )
    );
  }

  // 4) Baixa (morte), troca de pasto e associação (REB-45): lotes, pastos e animais vivos
  //    (cada animal traz lote_id e pasto_id: dá para filtrar por lote ou pasto sem sinal).
  const escopoFazenda = isGlobalMode ? 'global' : farmId;
  const tarefa = 'Baixa e troca de pasto';
  out.push(
    await baixarLista(tarefa, 'Lotes', CHAVES_CAMPO.lotes(t, escopoFazenda), () =>
      applyFarmFilter(
        supabase
          .from('lotes')
          .select('id, nome, status, pasto_id, fazenda_id')
          .eq('tenant_id', t)
          .is('deleted_at', null)
          .order('nome')
      )
    ),
    await baixarLista(tarefa, 'Pastos', CHAVES_CAMPO.pastos(t, escopoFazenda), () =>
      applyFarmFilter(
        supabase.from('pastos').select('*').eq('tenant_id', t).is('deleted_at', null).order('nome')
      )
    )
  );
  try {
    const vivos = await fetchAllRows<any>(
      (from, to) =>
        applyFarmFilter(
          supabase
            .from('animais')
            .select(
              'id, brinco, nome, brinco_eletronico, status, data_nascimento, lote_id, pasto_id, fazenda_id, raca, especie_id, tipo_id, categoria, sexo, situacao_reprodutiva, peso_atual'
            )
            .eq('tenant_id', t)
            .in('status', ['ATIVO', 'QUARENTENA'])
            .is('deleted_at', null)
            .order('brinco', { ascending: true })
            .order('id', { ascending: true })
        ).range(from, to) as any
    );
    await gravar(CHAVES_CAMPO.animaisVivos(t, escopoFazenda), vivos);
    out.push({ tarefa, lista: 'Animais vivos', ok: true, quantidade: vivos.length });
  } catch (e) {
    out.push({
      tarefa,
      lista: 'Animais vivos',
      ok: false,
      quantidade: 0,
      erro: String((e as Error)?.message ?? e),
    });
  }
  return out;
}
