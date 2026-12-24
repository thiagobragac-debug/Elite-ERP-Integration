import { useSyncExternalStore } from 'react';

/**
 * Situação do sinal por tentativa real (UX-07). `navigator.onLine` só diz se o aparelho está ligado a
 * alguma rede: no curral ele mostra "conectado" com o servidor fora de alcance. Vale a última resposta:
 * qualquer pedido ao servidor que volta = tem sinal; um que não volta é conferido com um pedido curto.
 */
const ESPERA_ENTRE_TESTES_MS = 15_000;
const LIMITE_DO_TESTE_MS = 8_000;
/** Pedido que passa disso sem resposta: confere o sinal em vez de esperar calado. */
const DEMORA_SUSPEITA_MS = 8_000;

let semSinal = typeof navigator !== 'undefined' && navigator.onLine === false;
let testando: Promise<void> | null = null;
let agendado: ReturnType<typeof setTimeout> | null = null;
const ouvintes = new Set<() => void>();

function definir(valor: boolean): void {
  if (agendado) {
    clearTimeout(agendado);
    agendado = null;
  }
  // enquanto estiver fora, tenta de novo sozinho
  if (valor) {
    agendado = setTimeout(() => void conferirSinal(), ESPERA_ENTRE_TESTES_MS);
  }
  if (valor !== semSinal) {
    semSinal = valor;
    ouvintes.forEach((avisar) => avisar());
  }
}

async function servidorResponde(): Promise<boolean> {
  const controle = new AbortController();
  const timer = setTimeout(() => controle.abort(), LIMITE_DO_TESTE_MS);
  try {
    await fetch(`${import.meta.env.VITE_SUPABASE_URL}/auth/v1/health`, {
      headers: { apikey: import.meta.env.VITE_SUPABASE_ANON_KEY },
      cache: 'no-store',
      signal: controle.signal,
    });
    return true; // qualquer resposta, até de erro, prova que há caminho até o servidor
  } catch {
    return false;
  } finally {
    clearTimeout(timer);
  }
}

export function conferirSinal(): Promise<void> {
  testando ??= servidorResponde()
    .then((ok) => definir(!ok))
    .finally(() => {
      testando = null;
    });
  return testando;
}

/** `fetch` do Supabase: cada pedido de verdade também serve para saber se há sinal. */
export const fetchQueObservaOSinal: typeof fetch = async (entrada, opcoes) => {
  const demora = setTimeout(() => void conferirSinal(), DEMORA_SUSPEITA_MS);
  try {
    const resposta = await fetch(entrada, opcoes);
    if (semSinal) {
      definir(false);
    }
    return resposta;
  } catch (erro) {
    // pedido cancelado pela própria tela não diz nada sobre o sinal
    if ((erro as Error)?.name !== 'AbortError' && !semSinal) {
      void conferirSinal();
    }
    throw erro;
  } finally {
    clearTimeout(demora);
  }
};

export const estaSemSinal = (): boolean => semSinal;

function ouvir(avisar: () => void): () => void {
  ouvintes.add(avisar);
  return () => ouvintes.delete(avisar);
}

/** Sem rede no aparelho, ou com rede e o servidor fora de alcance (Wi-Fi sem internet). */
export const semSinalAgora = (): boolean =>
  semSinal || (typeof navigator !== 'undefined' && navigator.onLine === false);

/**
 * Leitura que tem cópia no aparelho: desiste assim que se sabe que não há sinal, em vez de esperar as
 * repetições do cliente (mais de 30 s numa lista de campo). Quem chama abre a cópia guardada.
 */
export function lerComSinal<T>(buscar: () => PromiseLike<T>): Promise<T> {
  if (semSinalAgora()) {
    return Promise.reject(new Error('sem rede'));
  }
  return new Promise<T>((resolver, recusar) => {
    const parar = ouvir(() => {
      if (semSinal) {
        parar();
        recusar(new Error('sem rede'));
      }
    });
    Promise.resolve(buscar()).then(resolver, recusar).finally(parar);
  });
}

export const useSemSinal = (): boolean => useSyncExternalStore(ouvir, estaSemSinal, () => false);

if (typeof window !== 'undefined') {
  window.addEventListener('offline', () => definir(true));
  window.addEventListener('online', () => void conferirSinal());
}
