import { describe, it, expect } from 'vitest';
import { lerValor, lerData, lerExtrato, pontuar, casarComMovimentos } from './extratoParser';

describe('lerValor', () => {
  it('entende formato brasileiro e internacional', () => {
    expect(lerValor('1.234,56')).toBe(1234.56);
    expect(lerValor('-R$ 50,00')).toBe(-50);
    expect(lerValor('(1.000,00)')).toBe(-1000);
    expect(lerValor('1234.56')).toBe(1234.56);
    expect(lerValor('1.234')).toBe(1234);
    expect(lerValor('50,00 D')).toBe(-50);
    expect(lerValor('abc')).toBeNull();
  });
});

describe('lerData', () => {
  it('lê os formatos de extrato e rejeita datas impossíveis', () => {
    expect(lerData('20261206120000[-3:BRT]')).toBe('2026-12-06');
    expect(lerData('06/12/2026')).toBe('2026-12-06'); // não pode virar 2020
    expect(lerData('2026-12-06')).toBe('2026-12-06');
    expect(lerData('31/02/2026')).toBeNull();
  });
});

describe('lerExtrato', () => {
  const ofx = `<OFX><BANKTRANLIST>
<STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20261205120000[-3:BRT]<TRNAMT>-500.00<FITID>001<MEMO>PIX RACAO</STMTTRN>
<STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20261206<TRNAMT>-39.90<MEMO>TARIFA</STMTTRN>
<STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20261206<TRNAMT>-39.90<MEMO>TARIFA</STMTTRN>
<STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20261206<TRNAMT>0.00<MEMO>ZERADO</STMTTRN>
</BANKTRANLIST><LEDGERBAL><BALAMT>1234.56<DTASOF>20261207</LEDGERBAL></OFX>`;

  it('OFX: ignora linha sem valor e mantém dois lançamentos iguais do mesmo dia', () => {
    const r = lerExtrato('x.ofx', ofx);
    expect(r.linhas).toHaveLength(3);
    expect(r.ignoradas).toBe(1);
    expect(r.linhas[0].chave).toBe('fitid:001');
    expect(r.linhas[1].chave).not.toBe(r.linhas[2].chave);
    expect(r.saldoFinal).toEqual({ valor: 1234.56, data: '2026-12-07' });
  });

  it('reimportar o mesmo arquivo gera as mesmas chaves (para não duplicar)', () => {
    const a = lerExtrato('x.ofx', ofx).linhas.map((l) => l.chave);
    const b = lerExtrato('x.ofx', ofx).linhas.map((l) => l.chave);
    expect(a).toEqual(b);
  });

  it('CSV com ; , aspas e vírgula decimal', () => {
    const r = lerExtrato(
      'x.csv',
      'Data;Histórico;Valor\n05/12/2026;"PIX; RACAO";-500,00\n06/12/2026;TED;2.010,00\n'
    );
    expect(r.linhas.map((l) => [l.data, l.valor, l.descricao])).toEqual([
      ['2026-12-05', -500, 'PIX; RACAO'],
      ['2026-12-06', 2010, 'TED'],
    ]);
  });

  it('CSV com colunas Crédito/Débito e BOM do Excel', () => {
    const r = lerExtrato(
      'x.csv',
      `${String.fromCharCode(0xfeff)}Data,Descrição,Crédito,Débito\n2026-12-05,Venda,8000.00,\n2026-12-06,Energia,,350.50\n`
    );
    expect(r.linhas.map((l) => l.valor)).toEqual([8000, -350.5]);
  });
});

describe('pontuar', () => {
  const t = {
    id: '1',
    tipo: 'PAGAR' as const,
    descricao: 'Compra de racao soja',
    valor_total: 500,
    data_vencimento: '2026-12-06',
    parceiro: 'Agro Sul',
  };
  it('valor, data e nome parecidos dão 100', () => {
    expect(
      pontuar({ data: '2026-12-05', descricao: 'PIX ENVIADO RACAO SOJA', valor: -500 }, t)
    ).toBe(100);
  });
  it('direção errada ou valor muito diferente não casam', () => {
    expect(pontuar({ data: '2026-12-05', descricao: 'x', valor: 500 }, t)).toBe(0);
    expect(pontuar({ data: '2026-12-05', descricao: 'x', valor: -900 }, t)).toBe(0);
  });
  it('diferença de até 2% pontua, mas abaixo do limite de sugestão automática', () => {
    expect(pontuar({ data: '2026-12-05', descricao: 'x', valor: -505 }, t)).toBe(55);
  });
});

describe('casarComMovimentos (FIN-06)', () => {
  const mov = (id: string, data: string, tipo: 'DEBITO' | 'CREDITO', valor: number) => ({
    id,
    data,
    tipo,
    valor,
    descricao: null,
  });

  it('casa débito de R$ 500 com o pagamento lançado no dia anterior', () => {
    const r = casarComMovimentos(
      [{ id: 'l1', data: '2026-12-11', valor: -500 }],
      [mov('m1', '2026-12-10', 'DEBITO', 500)]
    );
    expect(r.get('l1')?.id).toBe('m1');
  });

  it('não casa sentido contrário, valor diferente ou data a mais de 3 dias', () => {
    const linhas = [{ id: 'l1', data: '2026-12-11', valor: -500 }];
    expect(casarComMovimentos(linhas, [mov('m1', '2026-12-11', 'CREDITO', 500)]).size).toBe(0);
    expect(casarComMovimentos(linhas, [mov('m1', '2026-12-11', 'DEBITO', 499.99)]).size).toBe(0);
    expect(casarComMovimentos(linhas, [mov('m1', '2026-12-05', 'DEBITO', 500)]).size).toBe(0);
  });

  it('um movimento serve a uma linha só, a de data mais próxima', () => {
    const r = casarComMovimentos(
      [
        { id: 'l1', data: '2026-12-13', valor: -500 },
        { id: 'l2', data: '2026-12-11', valor: -500 },
      ],
      [mov('m1', '2026-12-11', 'DEBITO', 500)]
    );
    expect(r.size).toBe(1);
    expect(r.get('l2')?.id).toBe('m1');
  });
});
