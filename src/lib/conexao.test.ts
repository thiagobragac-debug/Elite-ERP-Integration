import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

/** UX-07: o aviso "sem sinal" vale pela resposta do servidor, não pelo que o aparelho acha. */
describe('conexão por tentativa real', () => {
  const buscar = vi.fn();
  let c: typeof import('./conexao');

  beforeEach(async () => {
    vi.useFakeTimers();
    vi.resetModules();
    buscar.mockReset();
    vi.stubGlobal('fetch', buscar);
    c = await import('./conexao');
  });
  afterEach(() => {
    vi.useRealTimers();
    vi.unstubAllGlobals();
  });

  it('aparelho "conectado" com servidor fora de alcance conta como sem sinal', async () => {
    buscar.mockRejectedValue(new TypeError('Failed to fetch'));
    await expect(c.fetchQueObservaOSinal('/x')).rejects.toThrow();
    await vi.advanceTimersByTimeAsync(0);
    expect(c.estaSemSinal()).toBe(true);
  });

  it('volta sozinho: testa de novo sem ninguém tocar na tela', async () => {
    buscar.mockRejectedValue(new TypeError('Failed to fetch'));
    await c.conferirSinal();
    expect(c.estaSemSinal()).toBe(true);
    buscar.mockResolvedValue(new Response(null, { status: 401 }));
    await vi.advanceTimersByTimeAsync(16_000);
    expect(c.estaSemSinal()).toBe(false);
  });

  it('um pedido que falha com o servidor no ar não vira "sem sinal"', async () => {
    buscar
      .mockRejectedValueOnce(new TypeError('Failed to fetch'))
      .mockResolvedValue(new Response('{}'));
    await expect(c.fetchQueObservaOSinal('/x')).rejects.toThrow();
    await vi.advanceTimersByTimeAsync(0);
    expect(c.estaSemSinal()).toBe(false);
  });

  it('pedido cancelado pela própria tela não gera teste nem aviso', async () => {
    buscar.mockRejectedValue(new DOMException('cancelado', 'AbortError'));
    await expect(c.fetchQueObservaOSinal('/x')).rejects.toThrow();
    expect(buscar).toHaveBeenCalledTimes(1);
    expect(c.estaSemSinal()).toBe(false);
  });

  it('leitura com cópia no aparelho desiste assim que se sabe que não há sinal', async () => {
    buscar.mockRejectedValue(new TypeError('Failed to fetch'));
    // o cliente do banco repetiria a chamada por muitos segundos: aqui ele nunca responde
    const leitura = c.lerComSinal(() => new Promise<never>(() => {}));
    const fim = expect(leitura).rejects.toThrow('sem rede');
    await c.conferirSinal();
    await fim;
    const nova = vi.fn();
    await expect(c.lerComSinal(nova)).rejects.toThrow('sem rede');
    expect(nova).not.toHaveBeenCalled();
  });

  it('pedido que fica pendurado é conferido depois de 8 s, sem esperar calado', async () => {
    buscar
      .mockImplementationOnce(() => new Promise(() => {}))
      .mockRejectedValue(new TypeError('Failed to fetch'));
    void c.fetchQueObservaOSinal('/x');
    await vi.advanceTimersByTimeAsync(8_100);
    expect(c.estaSemSinal()).toBe(true);
  });

  it('servidor demorando com a internet funcionando não é "sem sinal"', async () => {
    buscar.mockImplementation((url: string, o?: RequestInit) =>
      String(url).startsWith('/robots.txt')
        ? Promise.resolve(new Response(''))
        : new Promise((_, recusar) => {
            o?.signal?.addEventListener('abort', () =>
              recusar(new DOMException('tempo', 'AbortError'))
            );
          })
    );
    void c.conferirSinal();
    await vi.advanceTimersByTimeAsync(8_100);
    expect(c.estaSemSinal()).toBe(false);
    expect(c.estaServidorLento()).toBe(true);
    // melhorou: o aviso some sozinho
    buscar.mockResolvedValue(new Response('{}'));
    await vi.advanceTimersByTimeAsync(16_000);
    expect(c.estaServidorLento()).toBe(false);
  });

  it('servidor e internet sem resposta continuam sendo "sem sinal"', async () => {
    buscar.mockImplementation(
      (_url: string, o?: RequestInit) =>
        new Promise((_, recusar) => {
          o?.signal?.addEventListener('abort', () =>
            recusar(new DOMException('tempo', 'AbortError'))
          );
        })
    );
    void c.conferirSinal();
    await vi.advanceTimersByTimeAsync(16_100);
    expect(c.estaSemSinal()).toBe(true);
    expect(c.estaServidorLento()).toBe(false);
  });

  it('com sinal, a leitura entrega a resposta normalmente', async () => {
    await expect(c.lerComSinal(async () => 7)).resolves.toBe(7);
  });
});
