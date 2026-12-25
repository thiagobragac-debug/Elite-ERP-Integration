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
  it('devolução sai do faturado, no dia de Brasília', () => {
    const docs = montarFaturado([{ valor_total: 300, data_emissao: '2026-12-20' }], [], new Set(), [
      { valor: '240', created_at: '2026-12-25T01:30:00Z' },
    ]);
    expect(somaFaturado(docs)).toBe(60);
    expect(docs[1]).toMatchObject({ data: '2026-12-24', valor: -240 });
  });
  it('pedido pendente não entra (a lista só recebe notas e acertos)', () => {
    expect(somaFaturado(montarFaturado([], [], new Set()))).toBe(0);
  });
});
