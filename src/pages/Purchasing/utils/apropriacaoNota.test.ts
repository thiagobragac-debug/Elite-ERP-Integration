import { describe, it, expect } from 'vitest';
import { rateioPorCabeca } from './apropriacaoNota';

describe('rateioPorCabeca', () => {
  it('divide por cabeça e fecha em 100', () => {
    const r = rateioPorCabeca(['a', 'b', 'c', 'a', 'b', 'c', 'a']);
    expect(r.find((x) => x.lote_id === 'a')?.percentual).toBe(42.857);
    expect(r.reduce((t, x) => t + x.percentual, 0)).toBeCloseTo(100, 6);
  });
  it('um lote só recebe tudo', () => {
    expect(rateioPorCabeca(['a', 'a'])).toEqual([{ lote_id: 'a', percentual: 100 }]);
  });
});
