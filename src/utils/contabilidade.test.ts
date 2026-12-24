import { describe, expect, it } from 'vitest';
import { gerarCsvContabil, lancamentosDoPeriodo, lerOfx, paraLancamento } from './contabilidade';

describe('contabilidade', () => {
  const nomes = {
    parceiros: new Map([['f1', { nome: 'Agro Sal; Ltda', cnpj_cpf: '11222333000181' }]]),
    categorias: new Map([['c1', 'Suplementos']]),
    fazendas: new Map([['z1', 'Santa Luzia']]),
  };
  // título de R$ 1.000 com R$ 400 pagos: valor_total já virou o saldo
  const parcial = {
    descricao: 'Sal mineral',
    documento: 'NF 10',
    data_emissao: '2026-11-28',
    data_vencimento: '2026-12-10',
    valor_total: 600,
    valor_original: 1000,
    status: 'PENDENTE',
    fornecedor_id: 'f1',
    categoria_id: 'c1',
    fazenda_id: 'z1',
    centro_custo: 'Nutrição',
  };
  const baixa = {
    ...parcial,
    valor_total: 400,
    valor_baixado: 410,
    encargos_baixa: 10,
    desconto_baixa: 0,
    data_pagamento: '2026-12-12',
  };

  it('competência: valor do título, não o saldo que sobrou da baixa parcial (FIN-05)', () => {
    const l = paraLancamento('Pagar', parcial, 'competencia', nomes);
    expect(l.valor).toBe(1000);
    expect(lancamentosDoPeriodo([l], 'competencia', '2026-11-01', '2026-11-30')).toEqual([l]);
    expect(lancamentosDoPeriodo([l], 'competencia', '2026-12-01', '2026-12-31')).toEqual([]);
  });

  it('caixa: o dinheiro que se moveu, na data da baixa, mesmo com o título em aberto', () => {
    const l = paraLancamento('Pagar', baixa, 'caixa', nomes);
    expect(l).toMatchObject({ valor: 410, juros: 10, pagamento: '2026-12-12', situacao: 'PAGO' });
    expect(lancamentosDoPeriodo([l], 'caixa', '2026-12-01', '2026-12-31')).toEqual([l]);
  });

  it('caixa: pagamento às 22h de Brasília fica no próprio dia', () => {
    const l = paraLancamento(
      'Pagar',
      { ...baixa, data_pagamento: '2027-01-01T01:00:00Z' },
      'caixa'
    );
    expect(l.pagamento).toBe('2026-12-31');
  });

  it('cancelado não é despesa', () => {
    const l = paraLancamento('Pagar', { ...parcial, status: 'CANCELADO' }, 'competencia');
    expect(lancamentosDoPeriodo([l], 'competencia', '2026-01-01', '2026-12-31')).toEqual([]);
  });

  it('CSV em pt-BR: 7 colunas de sempre no início e o cadastro no fim', () => {
    const csv = gerarCsvContabil([paraLancamento('Pagar', baixa, 'caixa', nomes)], 'caixa');
    expect(csv.charCodeAt(0)).toBe(0xfeff);
    expect(csv).toContain(
      'Data;Tipo;Documento;Descrição;Valor;Vencimento;Situação;Fornecedor/Cliente;'
    );
    expect(csv).toContain(
      '"12/12/2026";"Despesa";"NF 10";"Sal mineral";"-410,00";"10/12/2026";"PAGO";"Agro Sal; Ltda";"11222333000181";"Suplementos";"Santa Luzia";"Nutrição";"10,00";"0,00"'
    );
  });

  it('lê OFX com e sem fechamento de tags', () => {
    const ofx = `<OFX><STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20261203120000<TRNAMT>-150.50<FITID>A1<MEMO>TARIFA</STMTTRN>
<STMTTRN><DTPOSTED>20261204<TRNAMT>2000.00<FITID>A2<NAME>PIX RECEBIDO</STMTTRN></OFX>`;
    expect(lerOfx(ofx)).toEqual([
      { data: '2026-12-03', valor: -150.5, descricao: 'TARIFA', id: 'A1' },
      { data: '2026-12-04', valor: 2000, descricao: 'PIX RECEBIDO', id: 'A2' },
    ]);
  });
});
