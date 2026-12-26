/**
 * Fila de rede: toda consulta ao banco, de qualquer tela, passa por aqui antes de sair.
 *
 * - Poucas consultas por vez, na ordem em que a tela pediu. Telas de painel disparavam de 18 a 27 de uma vez;
 *   medido em 25/12/2026, a mesma consulta levava de 2 a 3 vezes mais nessa leva do que sozinha.
 * - Duas leituras idênticas pedidas ao mesmo tempo viram um pedido só (dois blocos da tela pedindo a mesma lista).
 *
 * Gravação em tabela, login, arquivos e funções de borda não esperam: quem clicou em salvar não fica atrás
 * das leituras da tela.
 */
type Buscar = typeof fetch;
type Entrada = Parameters<Buscar>[0];

const AO_MESMO_TEMPO = 6;
/** Consulta presa não segura as outras: ela continua, mas a vaga é liberada. */
const SOLTAR_VAGA_MS = 10_000;
/** Respostas que não podem ter corpo ao serem remontadas. */
const SEM_CORPO = [101, 204, 205, 304];

type Copia = { corpo: ArrayBuffer; status: number; statusText: string; headers: Headers };

const enderecoDe = (entrada: Entrada): string =>
  typeof entrada === 'string' ? entrada : 'url' in entrada ? entrada.url : entrada.href;

const metodoDe = (entrada: Entrada, opcoes?: RequestInit): string =>
  (
    opcoes?.method ?? (typeof entrada === 'object' && 'method' in entrada ? entrada.method : 'GET')
  ).toUpperCase();

const cancelado = (sinal: AbortSignal): unknown =>
  sinal.reason ?? new DOMException('Pedido cancelado', 'AbortError');

/** Endereço e cabeçalhos: o mesmo pedido de outra pessoa, de outra faixa ou de outro formato não se mistura. */
function chaveDe(url: string, opcoes?: RequestInit): string {
  const pares: string[] = [];
  new Headers(opcoes?.headers).forEach((valor, nome) => {
    if (nome !== 'x-client-info') {
      pares.push(`${nome}:${valor}`);
    }
  });
  return `${url}\n${pares.join('\n')}`;
}

export function criarFilaDeRede(
  buscar: Buscar,
  aoMesmoTempo = AO_MESMO_TEMPO,
  soltarVagaMs = SOLTAR_VAGA_MS
): Buscar {
  const espera: (() => void)[] = [];
  const iguais = new Map<string, Promise<Copia>>();
  let emUso = 0;

  const proxima = () => {
    while (emUso < aoMesmoTempo && espera.length > 0) {
      espera.shift()!();
    }
  };

  const naVez = (entrada: Entrada, opcoes?: RequestInit) =>
    new Promise<Response>((ok, erro) => {
      const sinal = opcoes?.signal ?? undefined;
      if (sinal?.aborted) {
        erro(cancelado(sinal));
        return;
      }
      const comecar = () => {
        sinal?.removeEventListener('abort', desistir);
        emUso += 1;
        let ocupa = true;
        const soltar = () => {
          if (ocupa) {
            ocupa = false;
            clearTimeout(limite);
            emUso -= 1;
            proxima();
          }
        };
        const limite = setTimeout(soltar, soltarVagaMs);
        Promise.resolve()
          .then(() => buscar(entrada, opcoes))
          .then(ok, erro)
          .finally(soltar);
      };
      // a tela desistiu enquanto esperava a vez: sai da fila sem ir ao banco
      const desistir = () => {
        const i = espera.indexOf(comecar);
        if (i >= 0) {
          espera.splice(i, 1);
          erro(cancelado(sinal!));
        }
      };
      sinal?.addEventListener('abort', desistir, { once: true });
      espera.push(comecar);
      proxima();
    });

  return async (entrada, opcoes) => {
    const url = enderecoDe(entrada);
    const metodo = metodoDe(entrada, opcoes);
    const leitura = metodo === 'GET' || metodo === 'HEAD';
    const consulta = url.includes('/rest/v1/') && (leitura || url.includes('/rest/v1/rpc/'));
    if (!consulta) {
      return buscar(entrada, opcoes);
    }
    // pedido que a tela pode cancelar vai sozinho: o cancelamento de um não derruba o do outro
    if (!leitura || opcoes?.signal) {
      return naVez(entrada, opcoes);
    }

    const chave = `${metodo} ${chaveDe(url, opcoes)}`;
    let pedido = iguais.get(chave);
    if (!pedido) {
      const novo = naVez(entrada, opcoes).then(async (r) => ({
        corpo: await r.arrayBuffer(),
        status: r.status,
        statusText: r.statusText,
        headers: r.headers,
      }));
      const esquecer = () => {
        if (iguais.get(chave) === novo) {
          iguais.delete(chave);
        }
      };
      novo.then(esquecer, esquecer);
      iguais.set(chave, novo);
      pedido = novo;
    }
    const c = await pedido;
    return new Response(SEM_CORPO.includes(c.status) || c.corpo.byteLength === 0 ? null : c.corpo, {
      status: c.status,
      statusText: c.statusText,
      headers: c.headers,
    });
  };
}
