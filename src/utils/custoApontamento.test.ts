import { describe, expect, it, vi } from 'vitest';
import { arquivosDoCodigo } from '../__tests__/arquivosDoCodigo';
import { readFileSync } from 'fs';
import { custoDoApontamento } from './custoApontamento';

vi.mock('../lib/supabase', () => ({ supabase: {} }));

describe('custo do apontamento (FRO-06)', () => {
  it('soma máquina e operador, uma vez só', () => {
    expect(custoDoApontamento({ custo_total: 400, custo_operador: 100 }, false)).toBe(500);
    expect(custoDoApontamento({ custo_total: '400.00', custo_operador: '100.00' }, false)).toBe(
      500
    );
  });

  it('folha já rateada no custeio: o operador não entra de novo', () => {
    expect(custoDoApontamento({ custo_total: 400, custo_operador: 100 }, true)).toBe(400);
  });

  it('sem custo de máquina, ainda leva o operador; sem nenhum dos dois, é nulo', () => {
    expect(custoDoApontamento({ custo_total: null, custo_operador: 100 }, false)).toBe(100);
    expect(custoDoApontamento({ custo_total: null, custo_operador: 0 }, false)).toBeNull();
    expect(custoDoApontamento({ custo_total: null, custo_operador: 100 }, true)).toBeNull();
  });

  it('trava: tela que lê o custo do apontamento direto da tabela traz também o operador', () => {
    const faltando = arquivosDoCodigo('src')
      .filter((f) => !/\.test\.tsx?$|database\.types/.test(f))
      .filter((f) => {
        const t = readFileSync(f, 'utf8');
        return [
          ...t.matchAll(/from\('frota_apontamentos'\)[\s\S]{0,60}?\.select\(([\s\S]*?)\)\s*\./g),
        ]
          .map((m) => m[1])
          .some((s) => /custo_total/.test(s) && !/custo_operador/.test(s));
      });
    expect(faltando).toEqual([]);
  });
});
