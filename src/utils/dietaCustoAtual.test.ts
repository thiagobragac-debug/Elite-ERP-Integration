import { describe, expect, it } from 'vitest';
import { aplicarCustoAtual } from './dietaCustoAtual';

const fakeSupabase = (data: any[] | null, error: any = null) => ({
  from: () => ({ select: () => ({ in: async () => ({ data, error }) }) }),
});

describe('aplicarCustoAtual (NUT-07)', () => {
  it('usa o custo atual e guarda o do cadastro', async () => {
    const r = await aplicarCustoAtual(fakeSupabase([{ dieta_id: 'a', custo_atual_kg: 2.4 }]), [
      { id: 'a', custo_por_kg: 1.8 },
      { id: 'b', custo_por_kg: 1 },
    ]);
    expect(r[0].custo_por_kg).toBe(2.4);
    expect(r[0].custo_cadastro_kg).toBe(1.8);
    expect(r[1].custo_por_kg).toBe(1);
    expect(r[1].custo_atual_kg).toBeUndefined();
  });
  it('erro na consulta deixa as linhas como estavam', async () => {
    const rows = [{ id: 'a', custo_por_kg: 1.8 }];
    expect(await aplicarCustoAtual(fakeSupabase(null, { message: 'x' }), rows)).toBe(rows);
  });
  it('custo atual zero (insumo sem custo) não substitui o do cadastro', async () => {
    const r = await aplicarCustoAtual(fakeSupabase([{ dieta_id: 'a', custo_atual_kg: 0 }]), [
      { id: 'a', custo_por_kg: 1.8 },
    ]);
    expect(r[0].custo_por_kg).toBe(1.8);
  });
});
