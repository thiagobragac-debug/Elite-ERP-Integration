/**
 * Preparo do campo sem depender de ninguém lembrar: com sinal, o sistema guarda sozinho no aparelho as
 * listas que as tarefas de campo usam (ver modoCampo.ts) e renova a cópia ao longo do dia.
 */
import { useSyncExternalStore } from 'react';
import { supabase } from './supabase';
import { cacheGet, cacheSet, geracaoDoCache } from './offlineCache';
import { chaveListaCampo } from './listaComCache';
import { semSinalAgora } from './conexao';
import { prepararParaCampo, type ContextoCampo, type ItemPreparado } from './modoCampo';
import { dataBrasilia, hojeBrasilia } from '../utils/date';

/** Cópia mais velha que isso é renovada. */
export const VALIDADE_MS = 4 * 60 * 60 * 1000;
/** Depois de uma tentativa que não terminou inteira, espera isto para tentar de novo. */
export const ESPERA_APOS_FALHA_MS = 15 * 60 * 1000;

export interface Preparo {
  total: number;
  /** "Tarefa · lista" de cada lista que não baixou */
  falhas: string[];
}

export const chaveDoPreparo = (tenantId: string, escopo: string | null | undefined): string =>
  chaveListaCampo('preparo', tenantId, escopo);

export const escopoDoPreparo = (ctx: Pick<ContextoCampo, 'farmId' | 'isGlobalMode'>) =>
  ctx.isGlobalMode ? 'global' : ctx.farmId;

let emAndamento: Promise<void> | null = null;
/** Quando cada fazenda teve a última tentativa sem sucesso inteiro, nesta aba. */
const tentouEm = new Map<string, number>();
const ouvintes = new Set<() => void>();
const avisar = () => ouvintes.forEach((f) => f());

export const usePreparando = (): boolean =>
  useSyncExternalStore(
    (f) => {
      ouvintes.add(f);
      return () => ouvintes.delete(f);
    },
    () => emAndamento !== null,
    () => false
  );

export const lerPreparo = (tenantId: string, escopo: string | null | undefined) =>
  cacheGet<Preparo>(chaveDoPreparo(tenantId, escopo));

/** A cópia falta, está velha, é de outro dia (o quadro do cocho é diário) ou ficou incompleta. */
export async function precisaPreparar(
  tenantId: string,
  escopo: string | null | undefined
): Promise<boolean> {
  const tentativa = tentouEm.get(chaveDoPreparo(tenantId, escopo));
  if (tentativa && Date.now() - tentativa < ESPERA_APOS_FALHA_MS) {
    return false;
  }
  const guardado = await lerPreparo(tenantId, escopo);
  if (!guardado) {
    return true;
  }
  return (
    guardado.data.falhas.length > 0 ||
    Date.now() - Date.parse(guardado.savedAt) > VALIDADE_MS ||
    dataBrasilia(new Date(guardado.savedAt)) !== hojeBrasilia()
  );
}

async function executar(ctx: ContextoCampo): Promise<void> {
  const chave = chaveDoPreparo(ctx.tenantId, escopoDoPreparo(ctx));
  const geracao = geracaoDoCache();
  tentouEm.set(chave, Date.now());
  // sessão vencida: o servidor responderia listas vazias, que apagariam a cópia boa
  const { data } = await supabase.auth.getSession();
  if (!data.session) {
    return;
  }
  // saiu da conta no meio: nada mais pode ser gravado; sem sinal: não adianta insistir
  const continuar = () => geracaoDoCache() === geracao && !semSinalAgora();
  const itens: ItemPreparado[] = await prepararParaCampo({ ...ctx, continuar });
  if (!continuar()) {
    // caiu o sinal: tenta de novo assim que ele voltar, sem esperar
    tentouEm.delete(chave);
    return;
  }
  const falhas = itens.filter((i) => !i.ok).map((i) => `${i.tarefa} · ${i.lista}`);
  await cacheSet<Preparo>(chave, { total: itens.length, falhas });
  if (falhas.length === 0) {
    tentouEm.delete(chave);
  }
}

/** Baixa tudo agora. Um preparo por vez: quem chamar durante outro espera o que está em andamento. */
export function prepararAgora(ctx: ContextoCampo): Promise<void> {
  if (!emAndamento) {
    emAndamento = executar(ctx)
      .catch((e: unknown) => console.warn('[preparo-campo] não terminou', e))
      .finally(() => {
        emAndamento = null;
        avisar();
      });
    avisar();
  }
  return emAndamento;
}
