import { describe, expect, it } from 'vitest';
import { pesoDaBusca } from './buscaAnimal';

describe('busca do Modo Campo (BOV-A-11)', () => {
  it('ordena exato > prefixo > contém', () => {
    const lista = ['1203', '112', '12'].map((brinco) => ({ brinco }));
    const ordem = [...lista].sort((a, b) => pesoDaBusca(b, '12') - pesoDaBusca(a, '12'));
    expect(ordem.map((a) => a.brinco)).toEqual(['12', '1203', '112']);
  });
  it('acha pelo nome, sempre abaixo de quem bate pelo brinco', () => {
    expect(pesoDaBusca({ brinco: '27', nome: 'Estrela' }, 'estre')).toBe(0.5);
    expect(pesoDaBusca({ brinco: '27', nome: 'Estrela' }, 'lua')).toBe(0);
  });
  it('acha pelo chip do bastão e descarta quem não bate', () => {
    expect(pesoDaBusca({ brinco: '7', brinco_eletronico: '982000123' }, '982000123')).toBe(3);
    expect(pesoDaBusca({ brinco: '7' }, '99')).toBe(0);
  });
});
