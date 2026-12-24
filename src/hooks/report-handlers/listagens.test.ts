import { beforeEach, describe, expect, it, vi } from 'vitest';

const m = vi.hoisted(() => ({ tabelas: {} as Record<string, any>, filtros: [] as any[] }));
vi.mock('../../lib/supabase', () => ({
  supabase: {
    from: (tabela: string) => {
      const q: any = new Proxy(
        {},
        {
          get: (_a, metodo: string) => {
            if (metodo === 'then') {
              const r = m.tabelas[tabela] ?? { data: [], error: null };
              return (ok: any) => ok({ ...r, count: r.data?.length ?? 0 });
            }
            return (...args: any[]) => {
              m.filtros.push([tabela, metodo, ...args]);
              return q;
            };
          },
        }
      );
      return q;
    },
    rpc: () => Promise.resolve({ data: null, error: null }),
  },
}));

import { pedidosCompra, posicaoEstoque, situacaoCompra, situacaoVenda } from './listagens';

describe('listagens dos relatórios', () => {
  beforeEach(() => {
    m.tabelas = {};
    m.filtros = [];
  });
  it('falha da consulta não vira lista vazia', async () => {
    m.tabelas = {
      pedidos_compra: { data: null, error: { message: 'caiu' } },
      saldos_estoque: { data: null, error: { message: 'caiu' } },
      produtos: { data: null, error: { message: 'caiu' } },
      depositos: { data: null, error: { message: 'caiu' } },
    };
    for (const h of [pedidosCompra, posicaoEstoque]) {
      const r = await h('t', undefined, 1, 10, {}).catch((e: Error) => ({ error: e.message }));
      expect((r as any).error).toBeTruthy();
    }
  });
  it('situação em português', () => {
    expect(situacaoCompra('received')).toMatch(/receb/i);
    expect(situacaoVenda('delivered')).toMatch(/entreg/i);
  });
});
