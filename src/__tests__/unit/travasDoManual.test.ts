import { readFileSync } from 'node:fs';
import { describe, expect, it, vi } from 'vitest';
import { arquivosDoCodigo } from '../arquivosDoCodigo';

vi.mock('../../lib/supabase', () => ({ supabase: {} }));

import { menuItems } from '../../components/Sidebar/Sidebar';
import { COMMANDS } from '../../components/Navigation/CommandPalette';

// Defeitos achados ao escrever o manual, em 24/12/2026. Cada trava vale para o tipo, não para o lugar.
describe('travas do manual', () => {
  it('a busca rápida conhece todas as telas do menu', () => {
    const daBusca = new Set(COMMANDS.map((c) => c.path));
    const doMenu = menuItems.flatMap((m) => (m.subItems ?? []).map((s) => s.href));
    expect(doMenu.filter((h) => !daBusca.has(h))).toEqual([]);
  });

  it('filtro "diferente de" não descarta em silêncio a linha com o campo vazio', () => {
    // No banco, vazio não é "diferente de X": a linha some. Use .or('campo.is.null,campo.neq.X').
    const achados = arquivosDoCodigo('src').filter(
      (a) =>
        !/\.test\./.test(a) &&
        /\.neq\('(origem|observacao|motivo|centro_custo|finalidade|origem_modulo)'|\.not\('(origem|observacao|motivo|centro_custo|descricao)', 'i?like'/.test(
          readFileSync(a, 'utf8')
        )
    );
    expect(achados).toEqual([]);
  });

  it('expressão de dígitos não perde a barra', () => {
    const achados = arquivosDoCodigo('src').filter(
      (a) => !/\.test\./.test(a) && /\/[dDsw]\/|\(d\{\d/.test(readFileSync(a, 'utf8'))
    );
    expect(achados).toEqual([]);
  });
});
