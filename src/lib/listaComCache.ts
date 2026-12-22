import { cacheGet, cacheSet } from './offlineCache';

/**
 * Modo campo (UX-03): lista que a tela precisa para abrir sem sinal. Com resposta do servidor,
 * grava no aparelho e devolve a lista; com erro (sem sinal, servidor fora), devolve a última
 * cópia guardada, ou null se nunca foi aberta com sinal neste aparelho.
 * Nunca guarda resposta vazia por erro: só `data` sem `error`.
 */
export async function listaComCache<T>(
  chave: string,
  buscar: () => PromiseLike<{ data: T[] | null; error?: unknown }>
): Promise<{ data: T[] | null; doCache: boolean; salvoEm: string | null }> {
  // Aparelho sabidamente sem rede: nem tenta o servidor (o cliente repetiria a chamada por ~15 s).
  const semRede = typeof navigator !== 'undefined' && navigator.onLine === false;
  const res = semRede ? { data: null, error: new Error('sem rede') } : await buscar();
  if (res.data && !res.error) {
    void cacheSet(chave, res.data);
    return { data: res.data, doCache: false, salvoEm: null };
  }
  const guardado = await cacheGet<T[]>(chave);
  return guardado
    ? { data: guardado.data, doCache: true, salvoEm: guardado.savedAt }
    : { data: null, doCache: false, salvoEm: null };
}

/** Chave por empresa e fazenda: lista de uma fazenda nunca aparece em outra. */
export const chaveListaCampo = (
  nome: string,
  tenantId: string | null | undefined,
  ...extras: (string | null | undefined)[]
): string => ['campo', nome, tenantId ?? '-', ...extras.map((e) => e ?? '-')].join(':');

/** Entre duas cópias guardadas no aparelho, a mais nova (cada tela e o preparo gravam a sua). */
export function copiaMaisRecente<T extends { savedAt: string }>(
  ...copias: (T | null | undefined)[]
): T | null {
  return copias.reduce<T | null>(
    (melhor, c) => (c && (!melhor || c.savedAt > melhor.savedAt) ? c : melhor),
    null
  );
}
