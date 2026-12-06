import { describe, it, expect } from 'vitest';
import {
  calculateAnimalCategory,
  categoriaDoAnimal,
  categoriaExibidaDaLinha,
  normalizarTexto,
  CATEGORIAS_CALCULADAS,
} from './animalUtils';

describe('calculateAnimalCategory', () => {
  it('touro inteiro de reprodução acima de 24 meses não vira boi gordo, mesmo pesado', () => {
    expect(calculateAnimalCategory('M', 700, 48, undefined, { castrado: false, finalidade: 'Reprodução' })).toBe('Touro');
  });

  it('macho de corte acima do peso de abate é boi gordo; abaixo, boi magro', () => {
    expect(calculateAnimalCategory('M', 540, 30)).toBe('Boi Gordo');
    expect(calculateAnimalCategory('M', 380, 30)).toBe('Boi Magro');
  });

  it('macho castrado de reprodução não é touro', () => {
    expect(calculateAnimalCategory('M', 400, 48, undefined, { castrado: true, finalidade: 'Reprodução' })).toBe('Boi Magro');
  });

  it('faixas de idade dos machos jovens', () => {
    expect(calculateAnimalCategory('M', 180, 6)).toBe('Bezerro');
    expect(calculateAnimalCategory('M', 300, 18)).toBe('Garrote');
  });

  it('fêmea com parto registrado é vaca; sem parto, novilha entre 12 e 36 meses', () => {
    expect(calculateAnimalCategory('F', 330, 20, undefined, { partos: 1 })).toBe('Vaca');
    expect(calculateAnimalCategory('F', 330, 20)).toBe('Novilha');
    expect(calculateAnimalCategory('F', 150, 8)).toBe('Bezerra');
  });

  it('sem idade conhecida não chuta categoria por peso baixo', () => {
    expect(calculateAnimalCategory('M', 300, 0)).toBe('N/I');
    expect(calculateAnimalCategory('F', 300, 0)).toBe('N/I');
  });
});

describe('categoriaDoAnimal', () => {
  it('categoria escolhida manualmente vale sempre', () => {
    expect(
      categoriaDoAnimal({ sexo: 'M', categoria: 'Touro', categoria_manual: true }, 380, 30)
    ).toBe('Touro');
  });

  it('categoria gravada envelhecida é recalculada (novilha de 40 meses vira vaca)', () => {
    expect(categoriaDoAnimal({ sexo: 'F', categoria: 'Novilha' }, 400, 40)).toBe('Vaca');
  });

  it('cai na categoria gravada quando não dá para calcular', () => {
    expect(categoriaDoAnimal({ sexo: 'M', categoria: 'Boi Magro' }, 300, 0)).toBe('Boi Magro');
  });
});

describe('categoriaExibidaDaLinha', () => {
  it('usa peso e idade calculados pela view quando existem', () => {
    expect(
      categoriaExibidaDaLinha({ sexo: 'M', computed_weight: 540, computed_age_months: 30, peso_atual: 100 })
    ).toBe('Boi Gordo');
  });

  it('usa o cadastro como alternativa', () => {
    expect(categoriaExibidaDaLinha({ sexo: 'F', peso_inicial: 150, data_nascimento: null, categoria: 'Bezerra' })).toBe('Bezerra');
  });
});

describe('normalizarTexto / busca por categoria', () => {
  it('ignora acento e maiúsculas', () => {
    expect(normalizarTexto('  NOVILHA ')).toBe('novilha');
    expect(normalizarTexto('Garrôte')).toBe('garrote');
    expect(normalizarTexto(null)).toBe('');
  });

  it('termo parcial casa com os nomes de categoria esperados', () => {
    const casa = (t: string) =>
      CATEGORIAS_CALCULADAS.filter((c) => normalizarTexto(c).includes(normalizarTexto(t)));
    expect(casa('boi')).toEqual(['Boi Gordo', 'Boi Magro']);
    expect(casa('vaca')).toEqual(['Vaca']);
    expect(casa('xyz')).toEqual([]);
  });
});
