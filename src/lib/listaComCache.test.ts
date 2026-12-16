import { describe, it, expect, vi, beforeEach } from 'vitest';

const mem = new Map<string, unknown>();
vi.mock('./offlineCache', () => ({
  cacheSet: vi.fn(async (k: string, d: unknown) => {
    mem.set(k, { savedAt: '2026-12-15T10:00:00.000Z', data: d });
  }),
  cacheGet: vi.fn(async (k: string) => mem.get(k) ?? null),
}));

import { listaComCache, chaveListaCampo } from './listaComCache';

describe('listaComCache', () => {
  beforeEach(() => mem.clear());

  it('com sinal devolve a lista e guarda a cópia', async () => {
    const r = await listaComCache('k', async () => ({ data: [{ id: 1 }], error: null }));
    expect(r).toEqual({ data: [{ id: 1 }], doCache: false, salvoEm: null });
    expect(mem.has('k')).toBe(true);
  });

  it('sem sinal devolve a última cópia, com a data', async () => {
    await listaComCache('k', async () => ({ data: [{ id: 1 }], error: null }));
    const r = await listaComCache('k', async () => ({
      data: null,
      error: new Error('Failed to fetch'),
    }));
    expect(r.doCache).toBe(true);
    expect(r.data).toEqual([{ id: 1 }]);
    expect(r.salvoEm).toBe('2026-12-15T10:00:00.000Z');
  });

  it('erro nunca apaga a cópia boa e sem cópia devolve null', async () => {
    expect(
      (await listaComCache('x', async () => ({ data: null, error: new Error('x') }))).data
    ).toBeNull();
    await listaComCache('k', async () => ({ data: [{ id: 1 }], error: null }));
    await listaComCache('k', async () => ({ data: [], error: new Error('x') }));
    expect((mem.get('k') as { data: unknown[] }).data).toEqual([{ id: 1 }]);
  });

  it('aparelho sem rede: nem chama o servidor, vai direto à cópia', async () => {
    await listaComCache('k', async () => ({ data: [{ id: 1 }], error: null }));
    const buscar = vi.fn(async () => ({ data: [{ id: 2 }], error: null }));
    const original = Object.getOwnPropertyDescriptor(globalThis.navigator, 'onLine');
    Object.defineProperty(globalThis.navigator, 'onLine', { configurable: true, get: () => false });
    try {
      const r = await listaComCache('k', buscar);
      expect(buscar).not.toHaveBeenCalled();
      expect(r.doCache).toBe(true);
      expect(r.data).toEqual([{ id: 1 }]);
    } finally {
      if (original) {
        Object.defineProperty(globalThis.navigator, 'onLine', original);
      } else {
        delete (globalThis.navigator as any).onLine;
      }
    }
  });

  it('chave separa empresa e fazenda', () => {
    expect(chaveListaCampo('maquinas', 't1', 'f1')).not.toBe(
      chaveListaCampo('maquinas', 't1', 'f2')
    );
  });
});
