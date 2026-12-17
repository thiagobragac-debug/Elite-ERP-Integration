import { describe, it, expect } from 'vitest';
import { montarFaturado, somaFaturado } from './faturado';

describe('montarFaturado', () => {
  it('soma notas do ano e acertos sem nota; acerto com nota não conta duas vezes', () => {
    const docs = montarFaturado(
      [
        { valor_total: 1000, data_emissao: '2027-02-01' },
        { valor_total: '500.50', data_emissao: '2027-03-01' },
      ],
      [
        { id: 'r1', valor_bruto: 30000, acerto_data: '2027-02-10' },
        { id: 'r2', valor_bruto: 18000, acerto_data: '2027-02-12' },
      ],
      new Set(['r1'])
    );
    expect(docs).toHaveLength(3);
    expect(somaFaturado(docs)).toBe(1000 + 500.5 + 18000);
  });
  it('pedido pendente não entra (a lista só recebe notas e acertos)', () => {
    expect(somaFaturado(montarFaturado([], [], new Set()))).toBe(0);
  });
});
