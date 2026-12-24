import { describe, expect, it } from 'vitest';
import { avisoDoBrinco, escolherPorBrinco, filtroDoBrinco } from './animalPorBrinco';

const a = (id: string, status = 'ATIVO', fazenda_id = 'f1', sexo = 'F') => ({
  id,
  brinco: '100',
  status,
  fazenda_id,
  sexo,
});

describe('animal pelo brinco', () => {
  it('brinco reaproveitado leva ao animal vivo, não ao vendido', () => {
    const r = escolherPorBrinco([a('vendido', 'VENDIDO'), a('vivo')]);
    expect(r).toMatchObject({ tipo: 'achado', animal: { id: 'vivo' } });
  });

  it('mesmo brinco em duas fazendas: vale o da fazenda em uso', () => {
    const lista = [a('outra', 'ATIVO', 'f2'), a('daqui')];
    expect(escolherPorBrinco(lista, { fazendaId: 'f1' })).toMatchObject({
      tipo: 'achado',
      animal: { id: 'daqui' },
    });
    expect(escolherPorBrinco(lista)).toEqual({ tipo: 'ambiguo', quantos: 2 });
  });

  it('mãe é fêmea, pai é macho; mãe que já saiu ainda pode ser ligada', () => {
    const lista = [a('touro', 'ATIVO', 'f1', 'M'), a('mae', 'MORTO')];
    expect(escolherPorBrinco(lista, { sexo: 'F' })).toMatchObject({ animal: { id: 'mae' } });
    expect(escolherPorBrinco(lista, { sexo: 'F', soVivos: true })).toEqual({ tipo: 'nenhum' });
  });

  it('dois vivos iguais não são escolhidos no escuro', () => {
    const r = escolherPorBrinco([a('x'), a('y')], { fazendaId: 'f1' });
    expect(r).toEqual({ tipo: 'ambiguo', quantos: 2 });
    expect(avisoDoBrinco('100', r)).toMatch(/Há 2 animais/);
  });

  it('brinco com vírgula, aspas ou espaço não quebra a busca', () => {
    expect(filtroDoBrinco(' 12,5 ')).toBe('brinco.eq."12,5",brinco_eletronico.eq."12,5"');
    expect(filtroDoBrinco('982 000 1')).toBe(
      'brinco.eq."982 000 1",brinco.eq."9820001",brinco_eletronico.eq."9820001"'
    );
    expect(filtroDoBrinco('a"b')).toContain('"a\\"b"');
  });
});
