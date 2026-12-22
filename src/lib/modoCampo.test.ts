import { describe, it, expect, vi, beforeEach } from 'vitest';

const salvos = new Map<string, unknown>();
vi.mock('./offlineCache', () => ({
  cacheSet: vi.fn(async (k: string, d: unknown) => {
    salvos.set(k, d);
  }),
  cacheGet: vi.fn(async (k: string) =>
    salvos.has(k) ? { savedAt: new Date().toISOString(), data: salvos.get(k) } : null
  ),
}));

let respostas: { data: any[] | null; error: any } = {
  data: null,
  error: { message: 'Failed to fetch' },
};
vi.mock('./supabase', () => {
  const cadeia: any = new Proxy(
    {},
    {
      get: (_t, prop) =>
        prop === 'then'
          ? (ok: (v: unknown) => unknown) => Promise.resolve(respostas).then(ok)
          : () => cadeia,
    }
  );
  return { supabase: { from: () => cadeia, rpc: () => cadeia } };
});

import { CHAVES_CAMPO, prepararParaCampo } from './modoCampo';
import { chaveCachePesagemAnimais, chaveCachePesagemLotes } from './pesagemCampo';

const ctx = {
  tenantId: 't1',
  farmId: 'f1',
  isGlobalMode: false,
  applyFarmFilter: (q: any) => q,
};

describe('prepararParaCampo', () => {
  beforeEach(() => salvos.clear());

  it('sem sinal: não lança, aponta cada lista que não baixou e não grava nada', async () => {
    respostas = { data: null, error: { message: 'Failed to fetch' } };
    const r = await prepararParaCampo(ctx);
    expect(r.length).toBeGreaterThan(0);
    expect(r.every((i) => !i.ok && i.erro)).toBe(true);
    expect(salvos.size).toBe(0);
  });

  it('com sinal: guarda as listas do abastecimento e dos lotes sob as mesmas chaves das telas', async () => {
    respostas = { data: [], error: null };
    const r = await prepararParaCampo(ctx);
    expect(r.every((i) => i.ok)).toBe(true);
    expect(
      salvos.has(chaveCachePesagemLotes({ tenantId: 't1', farmId: 'f1', isGlobalMode: false }))
    ).toBe(true);
    expect(salvos.has('campo:abastecimento_maquinas:t1')).toBe(true);
    expect(salvos.has('pesagem-animais:t1:f1:todos')).toBe(true);
    expect(salvos.has('campo:carrinho_produtos:t1:bovinocultura_sanidade:consumption')).toBe(true);
    expect(salvos.has('campo:carrinho_depositos:t1:f1')).toBe(true);
    // REB-45: lotes, pastos e animais vivos para baixa e troca de pasto sem sinal
    expect(salvos.has(CHAVES_CAMPO.lotes('t1', 'f1'))).toBe(true);
    expect(salvos.has(CHAVES_CAMPO.pastos('t1', 'f1'))).toBe(true);
    expect(salvos.has(CHAVES_CAMPO.animaisVivos('t1', 'f1'))).toBe(true);
  });

  it('chave da pesagem separa fazenda, visão global e lote', () => {
    const a = { tenantId: 't1', farmId: 'f1', isGlobalMode: false };
    expect(chaveCachePesagemAnimais(a, 'L1')).toBe('pesagem-animais:t1:f1:L1');
    expect(chaveCachePesagemAnimais({ ...a, isGlobalMode: true }, '')).toBe(
      'pesagem-animais:t1:global:todos'
    );
  });
});
