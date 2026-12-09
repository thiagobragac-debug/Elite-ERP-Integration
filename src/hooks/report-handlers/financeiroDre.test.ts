import { describe, expect, it } from 'vitest';
import { competenciaDoTitulo, montarDre } from './financeiroDre';

const cat = (nome: string) => ({ nome });

describe('DRE gerencial por competência', () => {
  const inicio = '2026-01-01';
  const fim = '2026-12-31';

  it('usa a emissão e, sem ela, a data de lançamento como competência', () => {
    expect(competenciaDoTitulo({ valor_total: 1, data_emissao: '2026-03-05' })).toBe('2026-03-05');
    expect(competenciaDoTitulo({ valor_total: 1, created_at: '2026-04-09T10:00:00Z' })).toBe(
      '2026-04-09'
    );
    expect(competenciaDoTitulo({ valor_total: 1 })).toBeNull();
  });

  it('separa receita, despesas e resultado por categoria, com % da receita', () => {
    const dre = montarDre(
      [
        { valor_total: 1000, data_emissao: '2026-02-01', categorias_sistema: cat('Venda de gado') },
        { valor_total: 500, data_emissao: '2026-05-01', categorias_sistema: cat('Venda de gado') },
      ],
      [
        { valor_total: 300, data_emissao: '2026-02-10', categorias_sistema: cat('Nutrição') },
        { valor_total: 200, data_emissao: '2026-06-10', categorias_sistema: cat('Frota') },
      ],
      inicio,
      fim
    );
    expect(dre.receita).toBe(1500);
    expect(dre.despesas).toBe(500);
    expect(dre.resultado).toBe(1000);
    expect(dre.margem).toBeCloseTo(66.7, 1);
    const nutricao = dre.linhas.find((l) => l.linha === 'Nutrição');
    expect(nutricao?.pct).toBe(20);
    expect(dre.linhas[dre.linhas.length - 1].linha).toBe('(=) RESULTADO DO PERÍODO');
  });

  it('adiantamento compensado não reduz a receita: soma o valor original (INT-03)', () => {
    // Venda de R$ 100 com R$ 30 compensados e R$ 70 recebidos: valor_total (saldo) = 70, valor_original = 100.
    const dre = montarDre(
      [
        {
          valor_total: 70,
          valor_original: 100,
          status: 'RECEBIDO',
          data_emissao: '2026-03-01',
          categorias_sistema: cat('Venda de gado'),
        },
        // Título antigo, sem valor_original (NULL = igual ao valor_total)
        {
          valor_total: 50,
          valor_original: null,
          data_emissao: '2026-03-02',
          categorias_sistema: cat('Venda de gado'),
        },
      ],
      [],
      inicio,
      fim
    );
    expect(dre.receita).toBe(150);
  });

  it('a baixa não muda o período: conta pelo título, pago ou não', () => {
    const dre = montarDre(
      [],
      [
        {
          valor_total: 100,
          status: 'PAGO',
          data_emissao: '2026-01-10',
          categorias_sistema: cat('A'),
        },
        {
          valor_total: 100,
          status: 'PENDENTE',
          data_emissao: '2026-01-10',
          categorias_sistema: cat('A'),
        },
      ],
      inicio,
      fim
    );
    expect(dre.despesas).toBe(200);
  });

  it('deixa de fora cancelados, amortização de financiamento e títulos fora do período', () => {
    const dre = montarDre(
      [],
      [
        { valor_total: 100, status: 'CANCELADO', data_emissao: '2026-01-10' },
        { valor_total: 100, financiamento_id: 'f1', data_emissao: '2026-01-10' },
        { valor_total: 100, data_emissao: '2025-12-31' },
        { valor_total: 100, data_emissao: '2027-01-01' },
        { valor_total: 70, data_emissao: '2026-07-01' },
      ],
      inicio,
      fim
    );
    expect(dre.despesas).toBe(70);
    expect(dre.linhas.find((l) => l.linha === 'Sem categoria')?.valor).toBe(70);
  });

  it('sem receita, a margem e os percentuais ficam indefinidos (sem dividir por zero)', () => {
    const dre = montarDre([], [{ valor_total: 50, data_emissao: '2026-01-02' }], inicio, fim);
    expect(dre.margem).toBeNull();
    expect(dre.resultado).toBe(-50);
    expect(dre.linhas.every((l) => l.pct === null)).toBe(true);
  });
});
