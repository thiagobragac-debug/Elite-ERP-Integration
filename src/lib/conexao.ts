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
/** Há rede, mas o servidor não respondeu a tempo: não é falta de sinal. */
let servidorLento = false;
let testando: Promise<void> | null = null;
let agendado: ReturnType<typeof setTimeout> | null = null;
const ouvintes = new Set<() => void>();

function definir(valor: boolean, lento = false): void {
  if (agendado) {
    clearTimeout(agendado);
    agendado = null;
  }
  // enquanto estiver fora ou lento, tenta de novo sozinho
  if (valor || lento) {
    agendado = setTimeout(() => void conferirSinal(), ESPERA_ENTRE_TESTES_MS);
  }
  if (valor !== semSinal || lento !== servidorLento) {
    semSinal = valor;
    servidorLento = lento;
    ouvintes.forEach((avisar) => avisar());
  }
}

type Resposta = 'respondeu' | 'falhou' | 'demorou';

async function testar(url: string, headers?: HeadersInit): Promise<Resposta> {
  const controle = new AbortController();
  const timer = setTimeout(() => controle.abort(), LIMITE_DO_TESTE_MS);
  try {
    await fetch(url, { headers, cache: 'no-store', signal: controle.signal });
    return 'respondeu'; // qualquer resposta, até de erro, prova que há caminho até o servidor
  } catch {
    return controle.signal.aborted ? 'demorou' : 'falhou';
  } finally {
    clearTimeout(timer);
  }
}

const testarServidor = () =>
  testar(`${import.meta.env.VITE_SUPABASE_URL}/auth/v1/health`, {
    apikey: import.meta.env.VITE_SUPABASE_ANON_KEY,
  });

/** O site fica em outro servidor: se ele responde, há internet. O parâmetro foge da cópia do aparelho. */
const testarInternet = () => testar(`/robots.txt?sinal=${Date.now()}`);

export function conferirSinal(): Promise<void> {
  testando ??= testarServidor()
    .then(async (servidor) => {
      if (servidor === 'respondeu') {
        definir(false);
        return;
      }
      // servidor que só demora, com a internet funcionando, está sobrecarregado
      const lento = servidor === 'demorou' && (await testarInternet()) === 'respondeu';
      definir(!lento, lento);
    })
    .finally(() => {
      testando = null;
    });
  return testando;
}

/**
 * Leituras de tabela que falharam e ainda não deram certo. Muita tela usa só o `data` da resposta e
 * ignora o `error`: aqui a falha fica anotada mesmo assim, para o aviso geral (AvisoDeLeitura).
 */
const ESPERA_DA_REPETICAO_MS = 3_000;
const comFalha = new Map<string, ReturnType<typeof setTimeout> | null>();
const ouvintesDeLeitura = new Set<() => void>();
const avisarLeituras = () => ouvintesDeLeitura.forEach((avisar) => avisar());

/** Tabela + colunas: filtros com hora mudam a cada tentativa. Só leitura (GET) de tabela ou visão. */
function chaveDeLeitura(entrada: Parameters<typeof fetch>[0], opcoes?: RequestInit): string | null {
  const url = typeof entrada === 'string' ? entrada : 'url' in entrada ? entrada.url : entrada.href;
  if ((opcoes?.method ?? 'GET') !== 'GET' || !url.includes('/rest/v1/')) {
    return null;
  }
  const { pathname, searchParams } = new URL(url);
  return `${pathname}|${searchParams.get('select') ?? ''}`;
}

function anotarLeitura(chave: string | null, falhou: boolean): void {
  if (!chave || (!falhou && !comFalha.has(chave)) || (falhou && comFalha.has(chave))) {
    return;
  }
  if (falhou) {
    // a repetição automática costuma resolver: só vira aviso se continuar falhando
    comFalha.set(
      chave,
      setTimeout(() => {
        comFalha.set(chave, null);
        avisarLeituras();
      }, ESPERA_DA_REPETICAO_MS)
    );
    return;
  }
  const espera = comFalha.get(chave);
  if (espera) {
    clearTimeout(espera);
  }
  comFalha.delete(chave);
  avisarLeituras();
}

/** Trocou de tela: o que falhou na anterior não interessa mais. */
export function esquecerLeituras(): void {
  comFalha.forEach((espera) => espera && clearTimeout(espera));
  comFalha.clear();
  avisarLeituras();
}

export const useLeituraComFalha = (): boolean =>
  useSyncExternalStore(
    (avisar) => {
      ouvintesDeLeitura.add(avisar);
      return () => ouvintesDeLeitura.delete(avisar);
    },
    () => [...comFalha.values()].includes(null),
    () => false
  );

/** Falta de permissão e "nenhuma linha" são respostas, não falha de leitura. */
const respostaFalhou = (status: number) => status >= 500 || [400, 408, 429].includes(status);

/** `fetch` do Supabase: cada pedido de verdade também serve para saber se há sinal. */
export const fetchQueObservaOSinal: typeof fetch = async (entrada, opcoes) => {
  const demora = setTimeout(() => void conferirSinal(), DEMORA_SUSPEITA_MS);
  const leitura = chaveDeLeitura(entrada, opcoes);
  try {
    const resposta = await fetch(entrada, opcoes);
    anotarLeitura(leitura, respostaFalhou(resposta.status));
    if (semSinal) {
      definir(false);
    }
    return resposta;
  } catch (erro) {
    // pedido cancelado pela própria tela não diz nada sobre o sinal
    if ((erro as Error)?.name !== 'AbortError') {
      anotarLeitura(leitura, true);
      if (!semSinal) {
        void conferirSinal();
      }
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

export const estaServidorLento = (): boolean => servidorLento;
export const useServidorLento = (): boolean =>
  useSyncExternalStore(ouvir, estaServidorLento, () => false);

if (typeof window !== 'undefined') {
  window.addEventListener('offline', () => definir(true));
  window.addEventListener('online', () => void conferirSinal());
}
