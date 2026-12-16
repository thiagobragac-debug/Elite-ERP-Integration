import { describe, expect, it } from 'vitest';
import { acimaDoPlano, percentualDoPlano } from './PlannedOperations';

describe('operação planejada × realizada', () => {
  it('percentual do previsto', () => {
    expect(percentualDoPlano(8, 20)).toBe(40);
    expect(percentualDoPlano(25, 20)).toBe(125);
  });
  it('sem previsto não há percentual', () => {
    expect(percentualDoPlano(8, null)).toBeNull();
    expect(percentualDoPlano(8, 0)).toBeNull();
  });
  it('só passa do plano acima de 110%', () => {
    expect(acimaDoPlano(110)).toBe(false);
    expect(acimaDoPlano(111)).toBe(true);
    expect(acimaDoPlano(null)).toBe(false);
  });
});
