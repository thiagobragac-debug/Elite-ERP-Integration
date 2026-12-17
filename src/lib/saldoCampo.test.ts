import { describe, it, expect, vi, beforeEach } from 'vitest';

const guardado = new Map<string, { savedAt: string; data: unknown }>();
vi.mock('./offlineCache', () => ({
  cacheSet: vi.fn(async (k: string, d: unknown) => {
    guardado.set(k, { savedAt: new Date().toISOString(), data: d });
  }),
  cacheGet: vi.fn(async (k: string) => guardado.get(k) ?? null),
}));

const rpc = vi.fn();
vi.mock('./supabase', () => ({ supabase: { rpc: (...a: unknown[]) => rpc(...a) } }));

import { saldosDoDeposito, guardarSaldosDosDepositos, chaveSaldoDeposito } from './saldoCampo';

describe('saldo por depósito sem sinal', () => {
  beforeEach(() => {
    guardado.clear();
    rpc.mockReset();
    Object.defineProperty(navigator, 'onLine', { configurable: true, get: () => true });
  });

  it('com sinal: devolve o saldo do servidor e guarda a cópia', async () => {
    rpc.mockResolvedValue({ data: [{ produto_id: 'p1', saldo: 12 }], error: null });
    const r = await saldosDoDeposito('t', 'd1', ['p1']);
    expect(r).toEqual({ saldos: { p1: 12 }, salvoEm: null });
    await vi.waitFor(() => expect(guardado.has(chaveSaldoDeposito('t', 'd1'))).toBe(true));
  });

  it('sem rede: não chama o servidor e devolve a cópia com a data', async () => {
    rpc.mockResolvedValue({ data: [{ produto_id: 'p1', saldo: 12 }], error: null });
    await saldosDoDeposito('t', 'd1', ['p1']);
    await vi.waitFor(() => expect(guardado.size).toBe(1));
    rpc.mockClear();
    Object.defineProperty(navigator, 'onLine', { configurable: true, get: () => false });
    const r = await saldosDoDeposito('t', 'd1', ['p1', 'p2']);
    expect(rpc).not.toHaveBeenCalled();
    expect(r.saldos).toEqual({ p1: 12 });
    expect(r.salvoEm).toBeTruthy();
  });

  it('servidor com erro: também cai na cópia; sem cópia, devolve vazio', async () => {
    rpc.mockResolvedValue({ data: null, error: { message: 'x' } });
    expect(await saldosDoDeposito('t', 'd9', ['p1'])).toEqual({ saldos: {}, salvoEm: null });
  });

  it('Preparar para o campo: guarda todos os produtos do depósito e junta com o que já havia', async () => {
    rpc.mockResolvedValue({
      data: [
        { produto_id: 'p1', saldo: 5 },
        { produto_id: 'p2', saldo: 0 },
      ],
      error: null,
    });
    const r = await guardarSaldosDosDepositos('t', ['d1', 'd2'], ['p1', 'p2']);
    expect(r).toEqual({ depositos: 2, linhas: 4 });
    expect((guardado.get(chaveSaldoDeposito('t', 'd1'))!.data as unknown[]).length).toBe(2);
  });
});
