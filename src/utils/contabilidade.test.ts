import { describe, expect, it } from 'vitest';
import { gerarCsvContabil, lancamentosDoPeriodo, lerOfx, paraLancamento } from './contabilidade';

describe('contabilidade', () => {
  const pagar = paraLancamento('Pagar', {
    descricao: 'Sal mineral',
    documento: 'NF 10',
    data_emissao: '2026-11-28',
    data_vencimento: '2026-12-10',
    data_pagamento: '2026-12-12',
    valor_total: 1000,
    valor_pago: 990,
    status: 'pago',
  });
  const aberto = paraLancamento('Receber', {
    descricao: 'Venda',
    data_emissao: '2026-12-01',
    data_vencimento: '2026-12-20',
    valor_total: 5000,
    status: 'pendente',
  });

  it('competência usa a emissão; caixa só o que foi baixado', () => {
    expect(
      lancamentosDoPeriodo([pagar, aberto], 'competencia', '2026-12-01', '2026-12-31')
    ).toEqual([aberto]);
    expect(lancamentosDoPeriodo([pagar, aberto], 'caixa', '2026-12-01', '2026-12-31')).toEqual([
      pagar,
    ]);
  });

  it('no caixa o valor é o efetivamente pago', () => {
    expect(pagar.valor).toBe(990);
    expect(aberto.valor).toBe(5000);
  });

  it('CSV em pt-BR: despesa negativa, vírgula decimal, BOM', () => {
    const csv = gerarCsvContabil([pagar], 'caixa');
    expect(csv.startsWith('﻿')).toBe(true);
    expect(csv).toContain('"12/12/2026";"Despesa";"NF 10";"Sal mineral";"-990,00"');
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
