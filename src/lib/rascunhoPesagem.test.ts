import { beforeEach, describe, expect, it, vi } from 'vitest';
import type { WeightRow } from './pesagemCampo';
import {
  apagarRascunhoPesagem,
  aplicarRascunhoPesagem,
  guardarRascunhoPesagem,
  lerRascunhoPesagem,
} from './rascunhoPesagem';

const linha = (animal_id: string, extra: Partial<WeightRow> = {}) =>
  ({ animal_id, brinco: animal_id, newWeight: '', lastWeight: 300, ...extra }) as WeightRow;
const sessao = {
  data: '2026-12-23',
  observacao: '',
  tipo: 'ROTINA',
  emJejum: false,
  sessaoId: null,
};
const guardar = (rows: WeightRow[]) => guardarRascunhoPesagem('t', 'f', rows, sessao);

describe('rascunho da pesagem em massa', () => {
  beforeEach(() => localStorage.clear());

  it('devolve o peso digitado depois de a tela recarregar', () => {
    guardar([linha('a', { newWeight: '351,5', origem: 'BALANCA' }), linha('b')]);
    const r = aplicarRascunhoPesagem(
      [linha('a', { lastWeight: 310 }), linha('b')],
      lerRascunhoPesagem('t', 'f')!
    );
    expect(r.devolvidas).toBe(1);
    expect(r.rows[0]).toMatchObject({ newWeight: '351,5', origem: 'BALANCA', lastWeight: 310 });
    expect(r.rows[1].newWeight).toBe('');
  });

  it('trocar o lote do filtro não apaga o que foi digitado no outro', () => {
    guardar([linha('a', { newWeight: '351' })]);
    guardar([linha('b', { newWeight: '402' })]);
    expect(Object.keys(lerRascunhoPesagem('t', 'f')!.linhas).sort()).toEqual(['a', 'b']);
    guardar([linha('b')]); // gravou o lote de b
    expect(Object.keys(lerRascunhoPesagem('t', 'f')!.linhas)).toEqual(['a']);
  });

  it('sem nada digitado não sobra rascunho, e uma fazenda não vê o da outra', () => {
    guardar([linha('a', { newWeight: '351' })]);
    expect(lerRascunhoPesagem('t', 'outra')).toBeNull();
    guardar([linha('a')]);
    expect(lerRascunhoPesagem('t', 'f')).toBeNull();
    guardar([linha('a', { desmamar: true })]);
    apagarRascunhoPesagem('t', 'f');
    expect(lerRascunhoPesagem('t', 'f')).toBeNull();
  });

  it('avisa quando o aparelho não tem espaço', () => {
    const cheio = vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => {
      throw new Error('QuotaExceededError');
    });
    expect(guardar([linha('a', { newWeight: '351' })])).toBe(false);
    cheio.mockRestore();
  });
});
