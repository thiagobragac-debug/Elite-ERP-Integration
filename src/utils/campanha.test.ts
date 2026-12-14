import { describe, expect, it } from 'vitest';
import {
  campanhaValeParaPlano,
  duracaoDaCampanha,
  duracaoEmMeses,
  precoComDesconto,
  seloDaCampanha,
} from './campanha';

describe('campanhaValeParaPlano', () => {
  it('sem campanha, não vale', () => {
    expect(campanhaValeParaPlano(null, 'p1')).toBe(false);
  });
  it('sem plano-alvo vale para todos (vazio ou ausente)', () => {
    expect(campanhaValeParaPlano({ target_plan_ids: [] }, 'p1')).toBe(true);
    expect(campanhaValeParaPlano({}, 'p1')).toBe(true);
    expect(campanhaValeParaPlano({ target_plan_ids: null }, 'p1')).toBe(true);
  });
  it('com plano-alvo vale só para ele', () => {
    expect(campanhaValeParaPlano({ target_plan_ids: ['p2'] }, 'p1')).toBe(false);
    expect(campanhaValeParaPlano({ target_plan_ids: ['p1', 'p2'] }, 'p1')).toBe(true);
  });
});

describe('precoComDesconto', () => {
  it('20% de 400 = 320', () => {
    expect(precoComDesconto(400, { discount_percentage: 20 })).toBe(320);
  });
  it('arredonda em centavos', () => {
    expect(precoComDesconto(99.9, { discount_percentage: 33 })).toBe(66.93);
  });
});

describe('texto da campanha', () => {
  it('um mês (ou sem duração) é a primeira cobrança', () => {
    expect(duracaoDaCampanha({ duracao_meses: 1 })).toBe('na primeira cobrança');
    expect(duracaoDaCampanha({})).toBe('na primeira cobrança');
  });
  it('vários meses diz quantos', () => {
    expect(duracaoDaCampanha({ duracao_meses: 3 })).toBe('nos primeiros 3 meses');
  });
  it('selo diz percentual, alcance e duração', () => {
    expect(seloDaCampanha({ name: 'x', discount_percentage: 20 })).toBe(
      '20% OFF em todos os planos, na primeira cobrança'
    );
    expect(
      seloDaCampanha({
        name: 'x',
        discount_percentage: 50,
        duracao_meses: 6,
        target_plan_ids: ['p1'],
      })
    ).toBe('50% OFF nos planos em destaque, nos primeiros 6 meses');
  });
});

describe('duracaoEmMeses (o que o formulário grava em duracao_meses)', () => {
  it('"uma vez" e qualquer coisa fora de "múltiplos meses" vale 1', () => {
    expect(duracaoEmMeses({ duration: 'once', durationInMonths: '6' })).toBe(1);
    expect(duracaoEmMeses(undefined)).toBe(1);
    expect(duracaoEmMeses({})).toBe(1);
  });
  it('"múltiplos meses" usa o número digitado, entre 1 e 24', () => {
    expect(duracaoEmMeses({ duration: 'repeating', durationInMonths: '6' })).toBe(6);
    expect(duracaoEmMeses({ duration: 'repeating', durationInMonths: '99' })).toBe(24);
    expect(duracaoEmMeses({ duration: 'repeating', durationInMonths: '0' })).toBe(1);
    expect(duracaoEmMeses({ duration: 'repeating', durationInMonths: '' })).toBe(1);
    expect(duracaoEmMeses({ duration: 'repeating', durationInMonths: 'abc' })).toBe(1);
  });
});
