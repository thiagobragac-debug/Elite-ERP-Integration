import { describe, expect, it } from 'vitest';
import { fetchAllRows, lerPorIds, lerTudo } from './supabasePaging';
import { supabaseComTeto } from '../test-utils/supabaseComTeto';

const n = (q: number) => Array.from({ length: q }, (_, i) => ({ id: String(i).padStart(6, '0') }));

describe('leitura completa apesar do teto do servidor (FIN-02)', () => {
  it('.limit(5000) recebe só 1.000; lerTudo recebe tudo, sem repetir', async () => {
    const sb = supabaseComTeto({ t: n(2350) });
    expect((await sb.from('t').select().order('id').limit(5000)).data).toHaveLength(1000);
    const { data, error } = await lerTudo<any>(sb.from('t').select().order('id'));
    expect(error).toBeNull();
    expect(new Set(data.map((l) => l.id)).size).toBe(2350);
  });

  it('múltiplo exato de 1.000 não perde nem repete', async () => {
    const sb = supabaseComTeto({ t: n(2000) });
    expect((await lerTudo<any>(sb.from('t').order('id'))).data).toHaveLength(2000);
  });

  it('completo: vai até o fim mesmo com o teto do projeto reduzido para 400', async () => {
    const sb = supabaseComTeto({ t: n(1200) }, 400);
    expect((await lerTudo<any>(sb.from('t').order('id'))).data).toHaveLength(400);
    expect((await lerTudo<any>(sb.from('t').order('id'), { completo: true })).data).toHaveLength(
      1200
    );
  });

  it('passou do teto de segurança: erro, nunca uma parte', async () => {
    const sb = supabaseComTeto({ t: n(3500) });
    const r = await lerTudo<any>(sb.from('t').order('id'), { teto: 2000 });
    expect(r.data).toHaveLength(0);
    expect(r.error?.message).toMatch(/reduza o período/);
    await expect(
      fetchAllRows<any>((a, b) => sb.from('t').order('id').range(a, b), 1000, 2000)
    ).rejects.toThrow(/reduza o período/);
  });

  it('erro no meio não devolve o que já leu', async () => {
    let chamada = 0;
    const consulta = {
      range: () => {
        chamada += 1;
        return Promise.resolve(
          chamada === 1 ? { data: n(1000), error: null } : { data: null, error: { message: 'x' } }
        );
      },
    };
    expect(await lerTudo<any>(consulta)).toEqual({ data: [], error: { message: 'x' } });
  });

  it('por ids: lê todos os blocos, mesmo com várias linhas por id', async () => {
    const linhas = Array.from({ length: 3300 }, (_, i) => ({ id: i, pai: String(i % 450) }));
    const sb = supabaseComTeto({ t: linhas });
    const ids = Array.from({ length: 450 }, (_, i) => String(i));
    const r = await lerPorIds<any>(ids, (bloco) => sb.from('t').in('pai', bloco).order('id'));
    expect(r).toHaveLength(3300);
  });
});
