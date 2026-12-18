import { describe, it, expect } from 'vitest';
import { lerPlanilhaIdentificacao, casarComProvisorios } from './planilhaIdentificacao';

describe('planilha de identificação (CPA-10)', () => {
  it('lê tab/;/, ignora cabeçalho e normaliza sexo, chip e peso', () => {
    const r = lerPlanilhaIdentificacao('brinco;chip;sexo;peso\n1001;076 123;macho;420,5\n1002;;F;');
    expect(r).toEqual([
      { provisorio: null, brinco: '1001', rfid: '076123', sexo: 'M', peso: '420.5' },
      { provisorio: null, brinco: '1002', rfid: '', sexo: 'F', peso: '' },
    ]);
  });

  it('reconhece a coluna do provisório', () => {
    const r = lerPlanilhaIdentificacao('compra-ab-002\t2002\t\tM\t380');
    expect(r[0]).toMatchObject({
      provisorio: 'COMPRA-AB-002',
      brinco: '2002',
      sexo: 'M',
      peso: '380',
    });
  });

  it('casa pelo código e o resto pela ordem; conta sobras', () => {
    const animais = [
      { id: 'a', brinco: 'COMPRA-X-001' },
      { id: 'b', brinco: 'COMPRA-X-002' },
    ];
    const linhas = lerPlanilhaIdentificacao('COMPRA-X-002;9002\n9001\n9003');
    const { casados, sobras } = casarComProvisorios(linhas, animais);
    expect(casados.map((c) => [c.animal.id, c.linha.brinco])).toEqual([
      ['b', '9002'],
      ['a', '9001'],
    ]);
    expect(sobras).toBe(1);
  });
});
