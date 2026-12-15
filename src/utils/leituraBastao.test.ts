import { describe, it, expect } from 'vitest';
import { chipDaLeitura, localizarAnimalPorLeitura } from './leituraBastao';

const rows = [
  { brinco: 'ZZA-RF1', brinco_eletronico: '076 0000 1234 5678' },
  { brinco: 'R10', brinco_eletronico: null },
  { brinco: 'BR10', brinco_eletronico: '076000099999999' },
  { brinco: '101', brinco_eletronico: null },
  { brinco: '102' },
];

describe('localizarAnimalPorLeitura', () => {
  it('casa os 15 dígitos do bastão com o brinco eletrônico, com ou sem espaços', () => {
    expect(localizarAnimalPorLeitura(rows, '076000012345678')).toEqual({
      tipo: 'achou',
      indice: 0,
    });
    expect(localizarAnimalPorLeitura(rows, ' 076 0000 1234 5678 ')).toEqual({
      tipo: 'achou',
      indice: 0,
    });
  });

  it('aceita o prefixo do leitor', () => {
    expect(chipDaLeitura('LA 076 000012345678')).toBe('076000012345678');
    expect(localizarAnimalPorLeitura(rows, 'A0000000076000012345678')).toEqual({
      tipo: 'achou',
      indice: 0,
    });
  });

  it('chip fora da lista não cai em outro animal', () => {
    expect(localizarAnimalPorLeitura(rows, '076000000000101')).toEqual({ tipo: 'nao_achou' });
  });

  it('brinco visual: exato vence, parcial só quando é único', () => {
    expect(localizarAnimalPorLeitura(rows, 'r10')).toEqual({ tipo: 'achou', indice: 1 });
    expect(localizarAnimalPorLeitura(rows, '10')).toEqual({ tipo: 'varios', quantidade: 4 });
    expect(localizarAnimalPorLeitura(rows, 'rf1')).toEqual({ tipo: 'achou', indice: 0 });
    expect(localizarAnimalPorLeitura(rows, '999')).toEqual({ tipo: 'nao_achou' });
    expect(localizarAnimalPorLeitura(rows, '  ')).toEqual({ tipo: 'nao_achou' });
  });

  it('brinco visual só com números longos continua achado', () => {
    expect(localizarAnimalPorLeitura([{ brinco: '076000012345678' }], '076000012345678')).toEqual({
      tipo: 'achou',
      indice: 0,
    });
  });
});
