/**
 * "Preparar para o campo" (UX-03): com sinal, baixa e guarda no aparelho as listas que as quatro
 * tarefas de campo precisam para abrir SEM sinal — pesagem em lote, manejo sanitário, trato e
 * abastecimento. As telas leem a mesma cópia (mesmas chaves) quando o servidor não responde.
 * As consultas do carrinho e da pesagem são as mesmas das telas (carrinhoCampo.ts, pesagemCampo.ts).
 */
import { supabase } from './supabase';
import { fetchAllRows } from '../utils/supabasePaging';
import { cacheSet } from './offlineCache';
import { chaveListaCampo } from './listaComCache';
import { buscarDepositosDoCarrinho, buscarProdutosDoCarrinho } from './carrinhoCampo';
import {
  buscarAnimaisPesaveis,
  chaveCachePesagemAnimais,
  chaveCachePesagemLotes,
  montarLinhasPesagem,
  type EscopoPesagem,
} from './pesagemCampo';

/** Chaves das listas do Modo Campo (a tela lê sob as mesmas chaves em que "Preparar para o campo" grava). */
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
}

export interface ItemPreparado {
  tarefa: string;
  lista: string;
  ok: boolean;
  quantidade: number;
  erro?: string;
}

type Fonte = () => PromiseLike<{ data: any[] | null; error?: unknown }>;

async function baixar(
  tarefa: string,
  lista: string,
  chave: string,
  fonte: Fonte
): Promise<ItemPreparado> {
  try {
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

  // 1) Pesagem em lote: lotes ativos e, de cada lote, os animais com o peso anterior
  const lotes = await (async () => {
    try {
      const { data, error } = await applyFarmFilter(
        supabase.from('lotes').select('id, nome').eq('tenant_id', t).eq('status', 'ATIVO')
      );
      if (error || !data) {
        throw error ?? new Error('sem resposta do servidor');
      }
      await cacheSet(chaveCachePesagemLotes(esc), data);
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
      // eslint-disable-next-line no-await-in-loop
      const animais = await buscarAnimaisPesaveis(esc, lote.id);
      // eslint-disable-next-line no-await-in-loop
      const { linhas } = await montarLinhasPesagem(t, animais);
      // eslint-disable-next-line no-await-in-loop
      await cacheSet(chaveCachePesagemAnimais(esc, lote.id), linhas);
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
    await baixar(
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
      await baixar(
        tarefa,
        'Produtos',
        chaveListaCampo('carrinho_produtos', t, modulo, 'consumption'),
        () => buscarProdutosDoCarrinho(t, modulo, 'consumption')
      )
    );
  }

  // 3) Abastecimento: mesmas listas e chaves do formulário (FuelForm)
  const ab = 'Abastecimento';
  out.push(
    await baixar(ab, 'Máquinas', chaveListaCampo('abastecimento_maquinas', t), () =>
      supabase.from('maquinas').select('*').eq('tenant_id', t).neq('status', 'inactive')
    ),
    await baixar(ab, 'Tanques', chaveListaCampo('abastecimento_tanques', t, farmId), () =>
      applyFarmFilter(supabase.from('depositos').select('id, nome').eq('tenant_id', t))
        .eq('status', 'ativo')
        .is('deleted_at', null)
        .eq('tipo', 'Tanque')
    ),
    await baixar(ab, 'Operadores', chaveListaCampo('abastecimento_operadores', t), () =>
      supabase
        .from('vw_frota_operadores')
        .select('id, nome, situacao_cnh, dias_cnh')
        .eq('tenant_id', t)
        .eq('ativo', true)
        .order('nome')
    ),
    await baixar(ab, 'Usuários', chaveListaCampo('abastecimento_usuarios', t), () =>
      supabase.from('profiles').select('id, full_name').eq('tenant_id', t)
    ),
    await baixar(ab, 'Fornecedores', chaveListaCampo('abastecimento_fornecedores', t), () =>
      supabase
        .from('parceiros')
        .select('id, nome, fantasia, contato')
        .eq('tenant_id', t)
        .eq('is_supplier', true)
    )
  );

  // 4) Baixa (morte), troca de pasto e associação (REB-45): lotes, pastos e animais vivos
  //    (cada animal traz lote_id e pasto_id: dá para filtrar por lote ou pasto sem sinal).
  const escopoFazenda = isGlobalMode ? 'global' : farmId;
  const tarefa = 'Baixa e troca de pasto';
  out.push(
    await baixar(tarefa, 'Lotes', CHAVES_CAMPO.lotes(t, escopoFazenda), () =>
      applyFarmFilter(
        supabase
          .from('lotes')
          .select('id, nome, status, pasto_id, fazenda_id')
          .eq('tenant_id', t)
          .is('deleted_at', null)
          .order('nome')
      )
    ),
    await baixar(tarefa, 'Pastos', CHAVES_CAMPO.pastos(t, escopoFazenda), () =>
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
            .select('id, brinco, status, data_nascimento, lote_id, pasto_id, fazenda_id')
            .eq('tenant_id', t)
            .in('status', ['ATIVO', 'QUARENTENA'])
            .is('deleted_at', null)
            .order('brinco', { ascending: true })
            .order('id', { ascending: true })
        ).range(from, to) as any
    );
    await cacheSet(CHAVES_CAMPO.animaisVivos(t, escopoFazenda), vivos);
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
