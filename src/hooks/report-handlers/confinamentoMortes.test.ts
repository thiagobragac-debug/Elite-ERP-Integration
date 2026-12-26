import { beforeEach, describe, expect, it, vi } from 'vitest';

const m = vi.hoisted(() => ({ responder: (_t: string, _f: any[]): any => [] }));
vi.mock('../../lib/supabase', () => ({
  supabase: {
    from: (tabela: string) => {
      const filtros: any[] = [];
      const q: any = new Proxy(
        {},
        {
          get: (_a, metodo: string) => {
            if (metodo === 'then') {
              const r = m.responder(tabela, filtros);
              return (ok: any) =>
                ok(
                  Array.isArray(r)
                    ? { data: r, error: null, count: r.length }
                    : { data: null, error: r, count: 0 }
                );
            }
            return (...args: any[]) => {
              filtros.push([metodo, ...args]);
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

import { confinamento } from './bovinocultura';

const curral = {
  id: 'c1',
  status: 'active',
  lote_id: 'l1',
  data_inicio: '2026-11-01',
  cabecas_entrada: 20,
  mortes: null,
  mortalidade_pct: null,
};
const encerrado = {
  ...curral,
  id: 'c2',
  lote_id: 'l2',
  status: 'archived',
  mortes: 3,
  mortalidade_pct: 15,
};
const morto = (lote: string, baixa_data: string) => ({
  id: `${lote}${baixa_data}`,
  // a baixa tira do lote e guarda o lote de saída
  lote_id: null,
  lote_saida_id: lote,
  baixa_data,
});
const linhas = async () =>
  ((await confinamento('t1', 'f1', 1, 12, {})) as any).data as Array<Record<string, any>>;

describe('lista de confinamento: mortes do ciclo aberto (G18)', () => {
  let mortos: any = [];
  beforeEach(() => {
    vi.spyOn(console, 'error').mockImplementation(() => {});
    mortos = [];
    m.responder = (tabela, f) => {
      if (tabela === 'confinamento') {
        return [curral, encerrado];
      }
      if (tabela === 'animais') {
        return f.some((x) => x[0] === 'eq' && x[1] === 'baixa_tipo') ? mortos : [];
      }
      return [];
    };
  });

  it('conta quem morreu neste ciclo; ciclo encerrado mantém o que foi gravado', async () => {
    mortos = [morto('l1', '2026-11-20'), morto('l1', '2026-10-01'), morto('l9', '2026-11-20')];
    const [aberto, fechado] = await linhas();
    expect(aberto.mortes).toBe(1);
    expect(aberto.mortalidade_pct).toBe(5);
    expect(fechado).toMatchObject({ mortes: 3, mortalidade_pct: 15 });
  });

  it('sem morte mostra zero; falha na consulta não vira zero', async () => {
    expect((await linhas())[0].mortes).toBe(0);
    mortos = { message: 'caiu' };
    expect((await linhas())[0].mortes).toBeNull();
  });
});
