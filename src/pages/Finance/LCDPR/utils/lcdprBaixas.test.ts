import { describe, expect, it } from 'vitest';
import { colunasTituloDaBaixa, combinarTitulosEBaixas } from './lcdprBaixas';
import { montarLancamentosImportados } from './lcdprImportacao';

const titulo = {
  id: 't1',
  descricao: 'Venda de gado',
  categoria_id: 'c1',
  cliente_id: 'p1',
  fazenda_id: 'f1',
};
const baixa = (id: string, data: string, valor: number, extra = {}) => ({
  id,
  titulo_id: 't1',
  titulo_tipo: 'RECEBER',
  data,
  valor_principal: valor,
  valor_movimento: valor,
  conta_bancaria_id: 'cb1',
  ...extra,
});

describe('LCDPR com baixa parcial (FIN-04)', () => {
  const base = {
    pagar: [],
    titulosDasBaixas: new Map([['t1', titulo]]),
    jaImportados: new Set<string>(),
  };

  it('título de R$ 10.000 pago em 4.000 + 6.000 gera duas linhas, cada uma na sua data', () => {
    const { receber } = combinarTitulosEBaixas({
      ...base,
      receber: [],
      baixas: [baixa('b1', '2026-03-10', 4000), baixa('b2', '2026-04-15', 6000)],
      titulosComBaixa: new Set(['t1']),
    });
    const r = montarLancamentosImportados({
      tenantId: 'x',
      ano: 2026,
      receber,
      pagar: [],
      parceiros: new Map([['p1', { nome: 'Frigorífico', cnpj_cpf: '11222333000181' }]]),
      codImovelPorFazenda: new Map(),
      jaImportados: new Set(),
    });
    expect(r.linhas.map((l) => [l.data_lancamento, l.valor, l.origem_id])).toEqual([
      ['2026-03-10', 4000, 'b1'],
      ['2026-04-15', 6000, 'b2'],
    ]);
  });

  it('título legado (sem baixa registrada) segue inteiro; título com baixa não duplica pelo caminho antigo', () => {
    const legado = {
      id: 't9',
      status: 'RECEBIDO',
      valor_total: 500,
      data_recebimento: '2026-05-01',
    };
    const comBaixa = {
      ...titulo,
      status: 'RECEBIDO',
      valor_total: 10000,
      data_recebimento: '2026-04-15',
    };
    const { receber } = combinarTitulosEBaixas({
      ...base,
      receber: [legado, comBaixa],
      baixas: [baixa('b1', '2026-04-15', 10000)],
      titulosComBaixa: new Set(['t1']),
    });
    expect(receber.map((x) => x.id)).toEqual(['t9', 'b1']);
  });

  it('título já importado inteiro antes desta regra não é importado de novo pelas baixas', () => {
    const { receber } = combinarTitulosEBaixas({
      ...base,
      receber: [],
      baixas: [baixa('b1', '2026-03-10', 4000)],
      titulosComBaixa: new Set(['t1']),
      jaImportados: new Set(['t1']),
    });
    expect(receber).toEqual([]);
  });

  it('baixa a pagar vai para despesas', () => {
    const { pagar } = combinarTitulosEBaixas({
      ...base,
      receber: [],
      baixas: [baixa('b1', '2026-03-10', 700, { titulo_tipo: 'PAGAR' })],
      titulosComBaixa: new Set(['t1']),
      titulosDasBaixas: new Map([['t1', { ...titulo, fornecedor_id: 'p2' }]]),
    });
    expect(pagar[0]).toMatchObject({ id: 'b1', fornecedor_id: 'p2', data_pagamento: '2026-03-10' });
  });
});

describe('colunas do título da baixa', () => {
  it('contas_pagar pede só fornecedor_id e contas_receber só cliente_id', () => {
    expect(colunasTituloDaBaixa('contas_pagar')).toContain('fornecedor_id');
    expect(colunasTituloDaBaixa('contas_pagar')).not.toContain('cliente_id');
    expect(colunasTituloDaBaixa('contas_receber')).toContain('cliente_id');
    expect(colunasTituloDaBaixa('contas_receber')).not.toContain('fornecedor_id');
  });
});
