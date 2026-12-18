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

describe('LCDPR x valor pago e conta bancária', () => {
  it('usa o valor realmente pago (com juros/desconto) e a conta da baixa', () => {
    const r = montarLancamentosImportados({
      ...base,
      receber: [
        {
          id: 'j',
          cliente_id: 'p1',
          valor_total: 100,
          valor_baixado: 108,
          conta_bancaria_id: 'conta-1',
          data_recebimento: '2026-05-10T15:00:00Z',
        },
      ],
      adiantamentos: [
        {
          id: 'ad',
          tipo: 'CLIENTE',
          origem: 'DINHEIRO',
          status: 'ABERTO',
          valor: 50,
          data: '2026-05-11',
          parceiro_id: 'p1',
          conta_bancaria_id: 'conta-2',
        },
      ],
    });
    expect(r.linhas.map((l) => [l.valor, l.cod_conta_bancaria])).toEqual([
      [108, 'conta-1'],
      [50, 'conta-2'],
    ]);
  });
});

describe('LCDPR x opções da empresa', () => {
  const ad = (extra: object) => ({
    id: 'z',
    tipo: 'CLIENTE',
    origem: 'DINHEIRO',
    status: 'ABERTO',
    valor: 10,
    data: '2026-04-01',
    parceiro_id: 'p1',
    ...extra,
  });

  it('natureza vem da configuração', () => {
    const r = montarLancamentosImportados({
      ...base,
      adiantamentos: [ad({ id: 'a' }), ad({ id: 'b', tipo: 'FORNECEDOR' })],
      opcoes: { naturezaAdiantReceita: '05', naturezaAdiantDespesa: '31' },
    });
    expect(r.linhas.map((l) => l.cod_natureza)).toEqual(['05', '31']);
  });

  it('valor base TITULO ignora o valor pago', () => {
    const rec = [
      {
        id: 'j',
        cliente_id: 'p1',
        valor_total: 100,
        valor_baixado: 108,
        data_recebimento: '2026-05-10T15:00:00Z',
      },
    ];
    expect(montarLancamentosImportados({ ...base, receber: rec }).linhas[0].valor).toBe(108);
    expect(
      montarLancamentosImportados({ ...base, receber: rec, opcoes: { valorBase: 'TITULO' } })
        .linhas[0].valor
    ).toBe(100);
  });

  it('barter só entra quando o contador manda (receita na data do recebimento)', () => {
    const b = ad({ id: 'bt', origem: 'BARTER', valor: 7000, barter_id: 'bt-insumo' });
    expect(montarLancamentosImportados({ ...base, adiantamentos: [b] }).linhas).toHaveLength(0);
    const r = montarLancamentosImportados({
      ...base,
      adiantamentos: [b],
      opcoes: { barter: 'NA_RECEBIMENTO' },
    });
    // Receita do grão + despesa do insumo, ambas na conta 999 (Receita, Perguntas e Respostas nº 34)
    expect(
      r.linhas.map((l) => [l.tipo, l.valor, l.descricao, l.cod_conta_bancaria, l.tipo_lanc])
    ).toEqual([
      ['R', 7000, 'Barter recebido', '999', 1],
      ['D', 7000, 'Barter: insumo recebido', '999', 2],
    ]);
    expect(r.linhas[1].origem).toBe('BARTER_INSUMO');
    expect(r.linhas[1].origem_id).toBe('bt-insumo');
  });
});
