import { describe, expect, it } from 'vitest';
import { concordar } from './concordar';

describe('concordar (V-17)', () => {
  it.each([
    ['1 animal(is) importado(s).', '1 animal importado.'],
    ['2 animal(is) importado(s).', '2 animais importados.'],
    ['0 animal(is)', '0 animais'],
    ['1.250 animal(is)', '1.250 animais'],
    ['2 pesagem(ns) registrada(s).', '2 pesagens registradas.'],
    ['1 pesagem(ns) registrada(s).', '1 pesagem registrada.'],
    ['2 item(ns), 1 operação(ões)', '2 itens, 1 operação'],
    ['3 operação(ões) e 2 mês(es)', '3 operações e 2 meses'],
    ['2 perfil(is) e 4 matriz(es)', '2 perfis e 4 matrizes'],
    ['1 envio(s) foram recusados', '1 envio foi recusado'],
    ['Restam poucos lote(s)', 'Restam poucos lotes'],
    ['Lote 1 · 12 animal(is)', 'Lote 1 · 12 animais'],
    [
      '📵 Sem conexão: 1 pesagem(ns) guardada(s). Serão enviadas depois',
      '📵 Sem conexão: 1 pesagem guardada. Serão enviadas depois',
    ],
    ['Há 1 registro(s) guardado(s) desde 12/05/2026.', 'Há 1 registro guardado desde 12/05/2026.'],
    ['Peso médio 12,5 kg em 1 animal(is)', 'Peso médio 12,5 kg em 1 animal'],
  ])('%s', (entrada, saida) => {
    expect(concordar(entrada)).toBe(saida);
  });

  it('não mexe em texto sem a marca', () => {
    expect(concordar('2 lotes de 10 animais (gado de corte)')).toBe(
      '2 lotes de 10 animais (gado de corte)'
    );
  });
});
