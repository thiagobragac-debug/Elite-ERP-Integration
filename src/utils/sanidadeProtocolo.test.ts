import { describe, it, expect } from 'vitest';
import {
  problemaNaEtapa,
  primeiroProblemaDoProtocolo,
  tipoDaEtapa,
  MODELOS_CALENDARIO,
} from './sanidadeProtocolo';
import { tipoPadraoDaCategoria } from '../constants/sanidade';

describe('SAN-04 — etapa de protocolo exige produto ou "sem baixa" com carência', () => {
  it('com produto do estoque passa', () => {
    expect(problemaNaEtapa({ day: 0, produto_id: 'p1' })).toBeNull();
  });
  it('sem produto e sem marcação é recusada', () => {
    expect(problemaNaEtapa({ day: 0, product: 'Ivermectina' })).toContain('sem baixa de estoque');
  });
  it('sem baixa exige a carência (0 vale, vazio não)', () => {
    expect(problemaNaEtapa({ day: 7, sem_baixa: true })).toContain('carência de abate');
    expect(problemaNaEtapa({ day: 7, sem_baixa: true, carencia_abate_dias: '' })).not.toBeNull();
    expect(problemaNaEtapa({ day: 7, sem_baixa: true, carencia_abate_dias: -1 })).not.toBeNull();
    expect(problemaNaEtapa({ day: 7, sem_baixa: true, carencia_abate_dias: 35 })).toBeNull();
    expect(problemaNaEtapa({ day: 7, sem_baixa: true, carencia_abate_dias: '0' })).toBeNull();
  });
  it('acha a primeira etapa com problema', () => {
    const msg = primeiroProblemaDoProtocolo([
      { day: 0, produto_id: 'p1' },
      { day: 30, product: 'X' },
    ]);
    expect(msg).toContain('Dia 30');
  });
});

describe('SAN-05 — natureza do manejo', () => {
  it('padrão pela categoria do protocolo', () => {
    expect(tipoPadraoDaCategoria('VACINAÇÃO')).toBe('vacina');
    expect(tipoPadraoDaCategoria('Vermifugação')).toBe('vermifugo');
    expect(tipoPadraoDaCategoria('SANIDADE')).toBe('medicamento');
    expect(tipoPadraoDaCategoria(null)).toBe('medicamento');
  });
  it('a etapa escolhida vence a padrão', () => {
    expect(tipoDaEtapa({ day: 0, tipo: 'vermifugo' }, 'VACINAÇÃO')).toBe('vermifugo');
    expect(tipoDaEtapa({ day: 0 }, 'VACINAÇÃO')).toBe('vacina');
  });
});

describe('D-08 — modelos de calendário', () => {
  it('gado tem 3 (cria, recria, engorda), a tropa tem o dela, e nenhum item é obrigatório por padrão', () => {
    const de = (especie: string) =>
      Object.entries(MODELOS_CALENDARIO)
        .filter(([, m]) => m.especies.includes(especie))
        .map(([k]) => k);
    expect(de('bovino')).toEqual(['cria', 'recria', 'engorda']);
    expect(de('bubalino')).toEqual(de('bovino'));
    expect(de('equino')).toEqual(['tropa']);
    // ovinos e caprinos: vermífugo vai pela nota de anemia, não pelo calendário
    expect(de('ovino')).toEqual(['miudos']);
    expect(de('caprino')).toEqual(['miudos']);
    expect(MODELOS_CALENDARIO.miudos.itens.some((i) => i.tipo === 'vermifugo')).toBe(false);
    expect(MODELOS_CALENDARIO.tropa.itens.map((i) => i.tipo)).toEqual(
      expect.arrayContaining(['vacina', 'exame', 'casco', 'dentes'])
    );
    for (const m of Object.values(MODELOS_CALENDARIO)) {
      expect(m.itens.length).toBeGreaterThan(0);
      expect(m.itens.every((i) => i.obrigatoria === false)).toBe(true);
    }
  });
});
