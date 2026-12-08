import { describe, it, expect } from 'vitest';
import { montarLancamentosImportados } from './lcdprImportacao';

const base = {
  tenantId: 't1',
  ano: 2026,
  receber: [] as any[],
  pagar: [] as any[],
  parceiros: new Map<string, any>([
    ['p1', { id: 'p1', nome: 'Cliente', cnpj_cpf: '123.456.789-09' }],
  ]),
  codImovelPorFazenda: new Map<string, number>(),
  jaImportados: new Set<string>(),
};

describe('LCDPR x adiantamentos', () => {
  it('título quitado por compensação (valor_baixado = 0) não vira receita', () => {
    const r = montarLancamentosImportados({
      ...base,
      receber: [
        {
          id: 'a',
          cliente_id: 'p1',
          valor_total: 1000,
          valor_baixado: 0,
          data_recebimento: '2026-05-10T15:00:00Z',
        },
        {
          id: 'b',
          cliente_id: 'p1',
          valor_total: 400,
          valor_baixado: 400,
          data_recebimento: '2026-05-11T15:00:00Z',
        },
      ],
    });
    expect(r.linhas.map((l) => l.origem_id)).toEqual(['b']);
  });

  it('adiantamento em dinheiro entra na data do dinheiro: cliente = receita, fornecedor = despesa', () => {
    const r = montarLancamentosImportados({
      ...base,
      adiantamentos: [
        {
          id: 'x1',
          tipo: 'CLIENTE',
          origem: 'DINHEIRO',
          status: 'ABERTO',
          valor: 600,
          data: '2026-03-02',
          parceiro_id: 'p1',
        },
        {
          id: 'x2',
          tipo: 'FORNECEDOR',
          origem: 'DINHEIRO',
          status: 'QUITADO',
          valor: 300,
          data: '2026-03-03',
          parceiro_id: 'p1',
        },
      ],
    });
    expect(r.linhas.map((l) => [l.tipo, l.valor, l.origem])).toEqual([
      ['R', 600, 'ADIANTAMENTO'],
      ['D', 300, 'ADIANTAMENTO'],
    ]);
  });

  it('barter, cancelado, fora do ano e já importado não entram', () => {
    const r = montarLancamentosImportados({
      ...base,
      jaImportados: new Set(['x4']),
      adiantamentos: [
        {
          id: 'x1',
          tipo: 'CLIENTE',
          origem: 'BARTER',
          status: 'ABERTO',
          valor: 700,
          data: '2026-03-02',
          parceiro_id: 'p1',
        },
        {
          id: 'x2',
          tipo: 'CLIENTE',
          origem: 'DINHEIRO',
          status: 'CANCELADO',
          valor: 100,
          data: '2026-03-02',
          parceiro_id: 'p1',
        },
        {
          id: 'x3',
          tipo: 'CLIENTE',
          origem: 'DINHEIRO',
          status: 'ABERTO',
          valor: 100,
          data: '2025-12-31',
          parceiro_id: 'p1',
        },
        {
          id: 'x4',
          tipo: 'CLIENTE',
          origem: 'DINHEIRO',
          status: 'ABERTO',
          valor: 100,
          data: '2026-03-02',
          parceiro_id: 'p1',
        },
      ],
    });
    expect(r.linhas).toHaveLength(0);
    expect(r.duplicados).toBe(1);
  });
});
