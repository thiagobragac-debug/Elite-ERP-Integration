import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { criarFilaDeRede } from './filaDeRede';

const BANCO = 'https://x.supabase.co/rest/v1';
const passar = (ms = 0) => vi.advanceTimersByTimeAsync(ms);

/** Servidor de mentira: responde depois de `ms` e conta quantos pedidos estão abertos. */
function servidor(ms = 100) {
  const s = { juntos: 0, pico: 0, pedidos: [] as string[] };
  const buscar = vi.fn(async (entrada: Parameters<typeof fetch>[0]) => {
    const url = String(entrada);
    s.pedidos.push(url);
    s.juntos += 1;
    s.pico = Math.max(s.pico, s.juntos);
    await new Promise((r) => {
      setTimeout(r, ms);
    });
    s.juntos -= 1;
    return new Response(JSON.stringify({ url }), {
      status: 200,
      headers: { 'content-range': '0-0/1' },
    });
  }) as unknown as typeof fetch;
  return { s, buscar };
}

describe('fila de rede', () => {
  beforeEach(() => {
    vi.useFakeTimers();
  });
  afterEach(() => {
    vi.useRealTimers();
  });

  it('nunca passa do limite e atende na ordem em que a tela pediu', async () => {
    const { s, buscar } = servidor();
    const fila = criarFilaDeRede(buscar, 2, 5_000);
    const todas = Promise.all(['a', 'b', 'c', 'd', 'e'].map((t) => fila(`${BANCO}/${t}?select=*`)));
    await passar(1_000);
    expect((await todas).map((r) => r.status)).toEqual([200, 200, 200, 200, 200]);
    expect(s.pico).toBe(2);
    expect(s.pedidos.map((u) => u.slice(BANCO.length + 1, BANCO.length + 2))).toEqual([
      'a',
      'b',
      'c',
      'd',
      'e',
    ]);
  });

  it('duas leituras idênticas ao mesmo tempo viram um pedido só, e cada bloco lê a sua resposta', async () => {
    const { s, buscar } = servidor();
    const fila = criarFilaDeRede(buscar, 2, 5_000);
    const cabecalho = { headers: { authorization: 'Bearer ana' } };
    const dupla = Promise.all([
      fila(`${BANCO}/lotes?select=id`, cabecalho),
      fila(`${BANCO}/lotes?select=id`, cabecalho),
    ]);
    await passar(500);
    const [um, dois] = await dupla;
    expect(s.pedidos).toHaveLength(1);
    expect(await um.json()).toEqual({ url: `${BANCO}/lotes?select=id` });
    expect(await dois.json()).toEqual({ url: `${BANCO}/lotes?select=id` });
    expect(dois.headers.get('content-range')).toBe('0-0/1');

    // terminou: pedir de novo vai ao banco (nada fica guardado)
    const depois = fila(`${BANCO}/lotes?select=id`, cabecalho);
    await passar(500);
    await depois;
    expect(s.pedidos).toHaveLength(2);
  });

  it('pedido de outra pessoa ou de outra faixa não se mistura', async () => {
    const { s, buscar } = servidor();
    const fila = criarFilaDeRede(buscar, 6, 5_000);
    const tres = Promise.all([
      fila(`${BANCO}/lotes?select=id`, { headers: { authorization: 'Bearer ana' } }),
      fila(`${BANCO}/lotes?select=id`, { headers: { authorization: 'Bearer bia' } }),
      fila(`${BANCO}/lotes?select=id`, { headers: { authorization: 'Bearer ana', range: '0-9' } }),
    ]);
    await passar(500);
    await tres;
    expect(s.pedidos).toHaveLength(3);
  });

  it('contagem repetida (HEAD) vira um pedido só, sem se misturar com a leitura das linhas', async () => {
    const { s, buscar } = servidor();
    const fila = criarFilaDeRede(buscar, 6, 5_000);
    const contar = { method: 'HEAD', headers: { prefer: 'count=exact' } };
    const tres = Promise.all([
      fila(`${BANCO}/animais?select=id`, contar),
      fila(`${BANCO}/animais?select=id`, contar),
      fila(`${BANCO}/animais?select=id`),
    ]);
    await passar(500);
    const [a, b] = await tres;
    expect(s.pedidos).toHaveLength(2);
    expect(a.headers.get('content-range')).toBe('0-0/1');
    expect(b.headers.get('content-range')).toBe('0-0/1');
  });

  it('chamada de função repetida não é juntada: pode ser gravação', async () => {
    const { s, buscar } = servidor();
    const fila = criarFilaDeRede(buscar, 6, 5_000);
    const corpo = { method: 'POST', body: '{"p":1}' };
    const duas = Promise.all([
      fila(`${BANCO}/rpc/registrar`, corpo),
      fila(`${BANCO}/rpc/registrar`, corpo),
    ]);
    await passar(500);
    await duas;
    expect(s.pedidos).toHaveLength(2);
  });

  it('gravação, login e arquivo não esperam a vez', async () => {
    const { s, buscar } = servidor(1_000);
    const fila = criarFilaDeRede(buscar, 1, 5_000);
    void fila(`${BANCO}/animais?select=*`);
    void fila(`${BANCO}/lotes?select=*`);
    void fila(`${BANCO}/pesagens`, { method: 'POST', body: '{}' });
    void fila(`${BANCO}/animais?id=eq.1`, { method: 'PATCH', body: '{}' });
    void fila('https://x.supabase.co/auth/v1/token', { method: 'POST' });
    void fila('https://x.supabase.co/storage/v1/object/a.png');
    await passar(10);
    // a leitura de lotes espera; as quatro outras saíram junto com a de animais
    expect(s.pedidos).toHaveLength(5);
    expect(s.pedidos.some((u) => u.includes('/lotes'))).toBe(false);
    await passar(3_000);
    expect(s.pedidos).toHaveLength(6);
  });

  it('erro de rede chega a quem pediu e a fila continua', async () => {
    let vez = 0;
    const buscar = vi.fn(async () => {
      vez += 1;
      if (vez === 1) {
        throw new TypeError('Failed to fetch');
      }
      return new Response('[]', { status: 200 });
    }) as unknown as typeof fetch;
    const fila = criarFilaDeRede(buscar, 1, 5_000);
    const ruim = fila(`${BANCO}/a?select=*`);
    const boa = fila(`${BANCO}/b?select=*`);
    await expect(ruim).rejects.toThrow('Failed to fetch');
    expect((await boa).status).toBe(200);
  });

  it('tela que desiste enquanto espera sai da fila sem ir ao banco', async () => {
    const { s, buscar } = servidor(1_000);
    const fila = criarFilaDeRede(buscar, 1, 5_000);
    const primeira = fila(`${BANCO}/a?select=*`);
    const controle = new AbortController();
    const desistente = fila(`${BANCO}/b?select=*`, { signal: controle.signal });
    const recusa = expect(desistente).rejects.toMatchObject({ name: 'AbortError' });
    const terceira = fila(`${BANCO}/c?select=*`);
    await passar(10);
    controle.abort();
    await recusa;
    await passar(3_000);
    await Promise.all([primeira, terceira]);
    expect(s.pedidos.map((u) => u.slice(BANCO.length + 1, BANCO.length + 2))).toEqual(['a', 'c']);
  });

  it('consulta presa solta a vaga, e terminar depois não libera vaga em dobro', async () => {
    let soltarPresa = () => {};
    let andando = 0;
    let pico = 0;
    const buscar = vi.fn(async (entrada: Parameters<typeof fetch>[0]) => {
      if (String(entrada).includes('/presa')) {
        await new Promise<void>((r) => {
          soltarPresa = r;
        });
        return new Response('[]', { status: 200 });
      }
      andando += 1;
      pico = Math.max(pico, andando);
      await new Promise((r) => {
        setTimeout(r, 200);
      });
      andando -= 1;
      return new Response('[]', { status: 200 });
    }) as unknown as typeof fetch;
    const fila = criarFilaDeRede(buscar, 1, 1_000);
    const presa = fila(`${BANCO}/presa?select=*`);
    const outras = ['a', 'b', 'c'].map((t) => fila(`${BANCO}/${t}?select=*`));
    await passar(900);
    expect(andando).toBe(0);
    await passar(150);
    expect(andando).toBe(1);
    soltarPresa();
    await passar(1_000);
    await Promise.all(outras);
    expect((await presa).status).toBe(200);
    expect(pico).toBe(1);
  });

  it('resposta sem corpo é remontada sem corpo', async () => {
    const buscar = vi.fn(
      async () => new Response(null, { status: 204 })
    ) as unknown as typeof fetch;
    const fila = criarFilaDeRede(buscar, 2, 5_000);
    const r = await fila(`${BANCO}/a?select=*`);
    expect(r.status).toBe(204);
    expect(await r.text()).toBe('');
  });
});
