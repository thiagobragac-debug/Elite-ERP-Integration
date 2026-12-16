import { describe, it, expect, vi } from 'vitest';
import { buscarNosDados, limparTermo } from './buscaGlobal';

function clienteFalso(linhas: Record<string, unknown[]>) {
  const chamadas: string[] = [];
  return {
    chamadas,
    from: (t: string) => {
      chamadas.push(t);
      const q: Record<string, unknown> = {};
      const chain = () => q;
      for (const m of ['select', 'eq', 'or', 'limit', 'is']) {
        q[m] = vi.fn(chain);
      }
      q.then = (ok: (v: unknown) => void) => ok({ data: linhas[t] ?? [], error: null });
      return q;
    },
  };
}

describe('busca global (UX-04)', () => {
  it('limpa caracteres que quebram o filtro', () => {
    expect(limparTermo(' 12,3(4)%*  ')).toBe('12 3 4');
  });

  it('não consulta com menos de 3 caracteres', async () => {
    const c = clienteFalso({});
    const r = await buscarNosDados('12', {
      cliente: c,
      tenantId: 't',
      aplicarFazenda: (q) => q,
      destinosVisiveis: new Set(['/bovinocultura/animal']),
    });
    expect(r).toEqual([]);
    expect(c.chamadas).toEqual([]);
  });

  it('só consulta o que o usuário enxerga no menu e abre a ficha do animal', async () => {
    const c = clienteFalso({
      animais: [{ id: 'a1', brinco: '1234', nome: 'Mimosa' }],
      contas_pagar: [{ id: 'c1', descricao: 'Ração' }],
    });
    const r = await buscarNosDados('1234', {
      cliente: c,
      tenantId: 't',
      aplicarFazenda: (q) => q,
      destinosVisiveis: new Set(['/bovinocultura/animal']), // sem Financeiro
    });
    expect(c.chamadas).toEqual(['animais']);
    expect(r).toHaveLength(1);
    expect(r[0].path).toBe('/bovinocultura/animal/a1');
  });
});
