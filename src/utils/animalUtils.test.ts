import { describe, it, expect } from 'vitest';
import {
  calculateAnimalCategory,
  categoriaDoAnimal,
  categoriaExibidaDaLinha,
  normalizarTexto,
  CATEGORIAS_CALCULADAS,
  animalPodeReceberBaixa,
  statusDoAnimal,
  complementoDoBrinco,
  mensagemBrincoRepetido,
  TIPOS_BAIXA,
  totalParaPaginacao,
} from './animalUtils';

describe('calculateAnimalCategory', () => {
  it('touro inteiro de reprodução acima de 24 meses não vira boi gordo, mesmo pesado', () => {
    expect(
      calculateAnimalCategory('M', 700, 48, undefined, {
        castrado: false,
        finalidade: 'Reprodução',
      })
    ).toBe('Touro');
  });

  it('macho de corte acima do peso de abate é boi gordo; abaixo, boi magro', () => {
    expect(calculateAnimalCategory('M', 540, 30)).toBe('Boi Gordo');
    expect(calculateAnimalCategory('M', 380, 30)).toBe('Boi Magro');
  });

  it('macho castrado de reprodução não é touro', () => {
    expect(
      calculateAnimalCategory('M', 400, 48, undefined, { castrado: true, finalidade: 'Reprodução' })
    ).toBe('Boi Magro');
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
      categoriaExibidaDaLinha({
        sexo: 'M',
        computed_weight: 540,
        computed_age_months: 30,
        peso_atual: 100,
      })
    ).toBe('Boi Gordo');
  });

  it('usa o cadastro como alternativa', () => {
    expect(
      categoriaExibidaDaLinha({
        sexo: 'F',
        peso_inicial: 150,
        data_nascimento: null,
        categoria: 'Bezerra',
      })
    ).toBe('Bezerra');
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

describe('baixa de animal e paginação', () => {
  it('status é comparado sem depender de caixa', () => {
    expect(statusDoAnimal('Ativo')).toBe('ATIVO');
    expect(statusDoAnimal(' ativo ')).toBe('ATIVO');
    expect(statusDoAnimal(null)).toBe('');
  });

  it('só ATIVO e QUARENTENA (em qualquer caixa) recebem baixa', () => {
    expect(animalPodeReceberBaixa('Ativo')).toBe(true);
    expect(animalPodeReceberBaixa('QUARENTENA')).toBe(true);
    ['VENDIDO', 'ABATIDO', 'MORTO', 'DESCARTADO', 'EM_EMBARQUE', '', null].forEach((s) =>
      expect(animalPodeReceberBaixa(s)).toBe(false)
    );
  });

  it('tipos de baixa mapeiam para os status do banco', () => {
    expect(TIPOS_BAIXA.map((t) => t.status)).toEqual([
      'MORTO',
      'DESCARTADO',
      'ABATIDO',
      'EXTRAVIADO',
    ]);
  });

  it('total da paginação: exato em página incompleta, do handler em página cheia', () => {
    expect(totalParaPaginacao(500, 1, 50, 12)).toBe(12);
    expect(totalParaPaginacao(500, 3, 50, 7)).toBe(107);
    expect(totalParaPaginacao(500, 1, 50, 50)).toBe(500);
    expect(totalParaPaginacao(10, 2, 50, 50)).toBe(100);
  });

  it('total da paginação: quando o handler informa o total do filtro, ele prevalece', () => {
    // 137 animais no filtro, página cheia: antes mostrava só o rebanho vivo (500) ou page*size
    expect(totalParaPaginacao(500, 1, 50, 50, 137)).toBe(137);
    expect(totalParaPaginacao(500, 3, 50, 37, 137)).toBe(137);
    // nunca menos do que já foi exibido
    expect(totalParaPaginacao(500, 3, 50, 37, 10)).toBe(137);
    expect(totalParaPaginacao(500, 1, 50, 0, 0)).toBe(0);
  });

  it('limites da fazenda mudam boi gordo e vaca na categoria exibida', () => {
    const boi = { sexo: 'M', computed_weight: 480, computed_age_months: 30 };
    expect(categoriaExibidaDaLinha(boi)).toBe('Boi Magro'); // padrão: 500 kg
    expect(categoriaExibidaDaLinha(boi, { pesoBoiGordo: 450 })).toBe('Boi Gordo');
    const femea = { sexo: 'F', computed_weight: 400, computed_age_months: 30 };
    expect(categoriaExibidaDaLinha(femea)).toBe('Novilha'); // padrão: 450 kg / 36 meses
    expect(categoriaExibidaDaLinha(femea, { idadeVaca: 24 })).toBe('Vaca');
  });
});

describe('brinco reutilizado (PCT-13)', () => {
  it('só quem saiu do rebanho ganha ano de nascimento e data de saída ao lado do brinco', () => {
    const a = { data_nascimento: '2024-09-10', baixa_data: '2026-12-05' };
    expect(complementoDoBrinco({ ...a, status: 'MORTO' })).toBe('nasc. 2024 · saiu em 05/12/2026');
    expect(complementoDoBrinco({ status: 'VENDIDO', data_nascimento: '2023-01-01' })).toBe(
      'nasc. 2023'
    );
    expect(complementoDoBrinco({ ...a, status: 'ATIVO' })).toBe('');
    expect(complementoDoBrinco({ ...a, status: 'EM_TRANSITO' })).toBe('');
  });

  it('traduz o índice único do brinco e do chip, e ignora outros erros', () => {
    expect(mensagemBrincoRepetido('duplicate key … "ux_animais_brinco_rebanho_vivo"')).toMatch(
      /animal vivo com este brinco nesta fazenda/
    );
    expect(mensagemBrincoRepetido('… "ux_animais_tenant_rfid"')).toMatch(/RFID/);
    expect(mensagemBrincoRepetido('timeout')).toBeNull();
  });
});
