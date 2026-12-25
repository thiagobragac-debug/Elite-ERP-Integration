/**
 * Cache local (IndexedDB) de listas que as telas de campo precisam para abrir SEM sinal
 * (ex.: animais e "peso anterior" da pesagem em lote). É só leitura: serve para o usuário
 * continuar trabalhando; o que ele digitar vai pela fila (`offlineJobs.ts`).
 */
import { get, set, clear, createStore } from 'idb-keyval';

const store = createStore('offline-cache-db', 'lists');

export interface CacheEntry<T> {
  savedAt: string;
  data: T;
}

export async function cacheSet<T>(key: string, data: T): Promise<void> {
  try {
    await set(key, { savedAt: new Date().toISOString(), data } satisfies CacheEntry<T>, store);
  } catch (e) {
    // cheio/bloqueado: o cache é um conforto, nunca pode derrubar a tela
    console.warn('[offline-cache] não foi possível gravar', key, e);
  }
}

export async function cacheGet<T>(key: string): Promise<CacheEntry<T> | null> {
  try {
    return ((await get(key, store)) as CacheEntry<T> | undefined) ?? null;
  } catch {
    return null;
  }
}

let geracao = 0;
/** Muda a cada limpeza: um download começado antes dela não pode mais gravar (a pessoa saiu da conta). */
export const geracaoDoCache = (): number => geracao;

/** Apaga as listas guardadas para uso sem sinal (logout). Não toca na fila de gravações (`offlineJobs`). */
export async function cacheLimparTudo(): Promise<void> {
  geracao += 1;
  try {
    await clear(store);
  } catch {
    // sem IndexedDB ou bloqueado: nada a limpar
  }
}

export const fmtSalvoEm = (iso: string): string =>
  new Date(iso).toLocaleString('pt-BR', {
    day: '2-digit',
    month: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
  });
