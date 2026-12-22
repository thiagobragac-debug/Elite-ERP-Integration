import { describe, it, expect } from 'vitest';
import {
  CARENCIA_QUIMICA_DIAS,
  carenciaDoPasto,
  mesEmSeca,
  resolverParametrosPecuaria,
} from './livestock';

const hoje = new Date(2026, 11, 8); // 08/12/2026
const dia = (offset: number) => {
  const d = new Date(2026, 11, 8 + offset);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
};

describe('carência de adubação configurável', () => {
  it('sem configuração vale o padrão (3 dias — REB-33)', () => {
    expect(resolverParametrosPecuaria(null).carenciaAdubacaoDias).toBe(CARENCIA_QUIMICA_DIAS);
    const c = carenciaDoPasto({ data_ultima_fertilizacao: dia(-1) }, hoje);
    expect(c.ativa).toBe(true);
    expect(c.diasRestantes).toBe(2);
  });

  it('usa os dias configurados', () => {
    const p = { data_ultima_fertilizacao: dia(-15) };
    expect(carenciaDoPasto(p, hoje, 10).ativa).toBe(false);
    expect(carenciaDoPasto(p, hoje, 45)).toMatchObject({ ativa: true, diasRestantes: 30 });
  });

  it('zero desliga a carência de adubação, mas a de produto continua valendo', () => {
    const p = { data_ultima_fertilizacao: dia(-1), carencia_ate: dia(5) };
    const c = carenciaDoPasto(p, hoje, 0);
    expect(c.ativa).toBe(true);
    expect(c.origem).toBe('produto (herbicida/defensivo)');
    expect(carenciaDoPasto({ data_ultima_fertilizacao: dia(-1) }, hoje, 0).ativa).toBe(false);
  });

  it('descarta valor inválido ou fora da faixa 0–180', () => {
    expect(resolverParametrosPecuaria({ carenciaAdubacaoDias: 999 }).carenciaAdubacaoDias).toBe(
      CARENCIA_QUIMICA_DIAS
    );
    expect(resolverParametrosPecuaria({ carenciaAdubacaoDias: 'abc' }).carenciaAdubacaoDias).toBe(
      CARENCIA_QUIMICA_DIAS
    );
    expect(resolverParametrosPecuaria({ carenciaAdubacaoDias: -3 }).carenciaAdubacaoDias).toBe(
      CARENCIA_QUIMICA_DIAS
    );
    expect(resolverParametrosPecuaria({ carenciaAdubacaoDias: 0 }).carenciaAdubacaoDias).toBe(0);
    expect(resolverParametrosPecuaria({ carenciaAdubacaoDias: 21 }).carenciaAdubacaoDias).toBe(21);
  });
});

describe('prazo pós-parto configurável (REP-13)', () => {
  it('usa 30 dias como padrão do servidor e respeita o configurado', () => {
    expect(resolverParametrosPecuaria(null).diasMinimosPosParto).toBe(30);
    expect(resolverParametrosPecuaria({ diasMinimosPosParto: 40 }).diasMinimosPosParto).toBe(40);
    expect(resolverParametrosPecuaria({ diasMinimosPosParto: 999 }).diasMinimosPosParto).toBe(30);
  });
});

describe('seca configurável: parâmetros', () => {
  it('padrão abril a setembro, 60%', () => {
    const p = resolverParametrosPecuaria(null);
    expect([p.mesSecaInicio, p.mesSecaFim, p.capacidadeSecaPct]).toEqual([4, 9, 60]);
  });

  it('descarta meses e percentual inválidos', () => {
    const p = resolverParametrosPecuaria({
      mesSecaInicio: 13,
      mesSecaFim: 0,
      capacidadeSecaPct: 5,
    });
    expect([p.mesSecaInicio, p.mesSecaFim, p.capacidadeSecaPct]).toEqual([4, 9, 60]);
  });

  it('mesEmSeca trata período que vira o ano', () => {
    expect(mesEmSeca(12, 11, 2)).toBe(true);
    expect(mesEmSeca(1, 11, 2)).toBe(true);
    expect(mesEmSeca(6, 11, 2)).toBe(false);
    expect(mesEmSeca(4, 4, 9)).toBe(true);
    expect(mesEmSeca(10, 4, 9)).toBe(false);
  });
});

describe('REP-18: idade e peso mínimos para cobertura', () => {
  it('usa 12 meses e 0 kg de padrão e respeita a configuração da fazenda', () => {
    expect(resolverParametrosPecuaria(null).idadeMinimaCoberturaMeses).toBe(14);
    expect(resolverParametrosPecuaria(null).pesoMinimoCoberturaKg).toBe(0);
    const p = resolverParametrosPecuaria({
      idadeMinimaCoberturaMeses: 18,
      pesoMinimoCoberturaKg: 320,
    });
    expect(p.idadeMinimaCoberturaMeses).toBe(18);
    expect(p.pesoMinimoCoberturaKg).toBe(320);
  });
});

describe('REB-33: prazo informado na adubação vale no lugar do padrão', () => {
  it('0 dia libera na hora; 10 dias seguram; sem prazo usa o padrão da empresa', () => {
    expect(
      carenciaDoPasto({ data_ultima_fertilizacao: dia(0), adubacao_carencia_dias: 0 }, hoje).ativa
    ).toBe(false);
    const dez = carenciaDoPasto(
      { data_ultima_fertilizacao: dia(0), adubacao_carencia_dias: 10 },
      hoje
    );
    expect(dez.ativa).toBe(true);
    expect(dez.diasRestantes).toBe(10);
    const padrao = carenciaDoPasto(
      { data_ultima_fertilizacao: dia(0), adubacao_carencia_dias: null },
      hoje
    );
    expect(padrao.diasRestantes).toBe(CARENCIA_QUIMICA_DIAS);
  });
});
