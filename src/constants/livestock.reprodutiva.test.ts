import { describe, expect, it } from 'vitest';
import { SITUACOES_REPRODUTIVAS, ordemDeParto } from './livestock';

describe('REP-08: situação reprodutiva e ordem de parto', () => {
  it('ordem de parto sai do número de partos', () => {
    expect(ordemDeParto(0)).toBe('Nulípara');
    expect(ordemDeParto(null)).toBe('Nulípara');
    expect(ordemDeParto(1)).toBe('Primípara');
    expect(ordemDeParto(2)).toBe('Multípara');
    expect(ordemDeParto(5)).toBe('Multípara');
  });

  it('as 7 situações do CHECK do banco têm rótulo', () => {
    expect(Object.keys(SITUACOES_REPRODUTIVAS).sort()).toEqual(
      ['COBERTA', 'DESCARTE', 'EM_PROTOCOLO', 'NAO_EXPOSTA', 'PARIDA', 'PRENHA', 'VAZIA'].sort()
    );
  });
});

describe('CATEGORIAS_SEMEN', () => {
  it('reconhece sêmen bovino e não confunde com sementes de pasto', async () => {
    const { CATEGORIAS_SEMEN } = await import('./livestock');
    expect(CATEGORIAS_SEMEN.test('Sêmen')).toBe(true);
    expect(CATEGORIAS_SEMEN.test('semen bovino')).toBe(true);
    expect(CATEGORIAS_SEMEN.test('Sementes')).toBe(false);
    expect(CATEGORIAS_SEMEN.test('Sementes de pasto')).toBe(false);
  });
});
