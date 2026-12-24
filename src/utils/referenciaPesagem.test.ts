import { describe, expect, it } from 'vitest';
import { referenciaDaPesagem } from './referenciaPesagem';

const hist = [
  { peso: 420, data_pesagem: '2026-12-01' },
  { peso: 350, data_pesagem: '2026-08-01' },
  { peso: 300, data_pesagem: '2026-05-01' },
];
const animal = { peso_atual: 420, peso_inicial: 250, data_entrada: '2026-03-10' };

describe('referenciaDaPesagem', () => {
  it('compara com a última antes da data, não com a mais recente', () => {
    expect(referenciaDaPesagem(hist, '2026-09-01', animal)?.peso).toBe(350);
    expect(referenciaDaPesagem(hist, '2026-12-20', animal)?.peso).toBe(420);
  });
  it('não usa a pesagem do mesmo dia', () => {
    expect(referenciaDaPesagem(hist, '2026-08-01', animal)?.peso).toBe(300);
  });
  it('antes de todas as pesagens usa o peso de entrada', () => {
    expect(referenciaDaPesagem(hist, '2026-04-01', animal)).toEqual({
      peso: 250,
      data_pesagem: '2026-03-10',
      isInitial: true,
    });
  });
  it('sem nada anterior devolve null', () => {
    expect(referenciaDaPesagem(hist, '2026-04-01', { ...animal, peso_inicial: null })).toBeNull();
    expect(referenciaDaPesagem(hist, '2026-03-01', animal)).toBeNull();
  });
  it('sem pesagem alguma usa o peso do cadastro', () => {
    expect(referenciaDaPesagem([], '2026-12-20', animal)?.peso).toBe(420);
  });
});
