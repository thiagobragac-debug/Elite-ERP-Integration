import { describe, expect, it } from 'vitest';
import {
  ajustePorNota,
  consumoTeoricoDia,
  eficienciaNoAlvo,
  eficienciaTrato,
  fracaoConsumida,
  previstoDoDia,
  proximoNumeroTrato,
  type CochoLote,
} from './cocho';
import { resolverParametrosPecuaria } from '../constants/livestock';

const dieta = { id: 'd1', tipo: 'Total Mix', consumo_esperado: 2.5, percentual_ms: 50 };
const lote = { num_animais: 4, peso_medio: 400 };
const cocho = (extra: Partial<CochoLote> = {}): CochoLote => ({
  lote_id: 'l1',
  nome: 'Lote',
  confinado: true,
  cabecas: 4,
  peso_medio: 400,
  base: {
    data: '2026-12-14',
    dieta_id: 'd1',
    fornecido_kg: 980,
    sobra_kg: null,
    cabecas: 4,
    tratos: 2,
    tratos_no_dia: 2,
  },
  leitura: { data: '2026-12-14', nota: 2, ajuste_pct: -5 },
  leitura_do_dia: null,
  em_manejo_de_cocho: true,
  hoje: {
    tratos: 0,
    numeros: [],
    previsto_kg: null,
    fornecido_kg: 0,
    fornecido_com_previsto_kg: null,
  },
  ultimo_trato: null,
  ...extra,
});

describe('ajuste pela nota de cocho', () => {
  it('segue a regra padrão: limpo +5, quase limpo 0, sobra −5, muita sobra −10', () => {
    expect([-1, 0, 1, 2, 3, 4].map((n) => ajustePorNota(n))).toEqual([5, 5, 0, -5, -10, -10]);
  });
  it('usa os percentuais da fazenda e descarta valor fora da faixa', () => {
    const { ajusteCocho } = resolverParametrosPecuaria({
      cochoAumentoPct: 8,
      cochoReducaoLevePct: 3,
      cochoReducaoAltaPct: 90,
    });
    expect(ajustePorNota(0, ajusteCocho)).toBe(8);
    expect(ajustePorNota(2, ajusteCocho)).toBe(-3);
    expect(ajustePorNota(3, ajusteCocho)).toBe(-10);
  });
});

describe('previsto do dia', () => {
  it('sem leitura: 2,5% do PV em MS ÷ 50% de MS = 80 kg para 4 bois de 400 kg', () => {
    expect(consumoTeoricoDia(lote, dieta)).toBeCloseTo(80);
    expect(previstoDoDia(lote, dieta, null)).toEqual({ kg: 80, origem: 'teorico', ajustePct: 0 });
  });
  it('nota 2 deixa o dia seguinte 5% abaixo do fornecido (980 → 931)', () => {
    const p = previstoDoDia(lote, dieta, cocho());
    expect(p?.kg).toBeCloseTo(931);
    expect(p?.origem).toBe('cocho');
  });
  it('acompanha o número de cabeças: saiu 1 de 4, cai na mesma proporção', () => {
    expect(
      previstoDoDia({ ...lote, num_animais: 3 }, dieta, cocho({ leitura: null }))?.kg
    ).toBeCloseTo(735);
  });
  it('dia com trato faltando é completado pela média: 1 de 2 tratos com 490 kg = 980 no dia', () => {
    const c = cocho({ leitura: null });
    c.base = { ...c.base!, fornecido_kg: 490, tratos: 1 };
    expect(previstoDoDia(lote, dieta, c)?.kg).toBeCloseTo(980);
  });
  it('dieta trocada volta ao consumo esperado da dieta nova', () => {
    expect(previstoDoDia(lote, { ...dieta, id: 'd2' }, cocho({ leitura: null }))?.kg).toBeCloseTo(
      80
    );
  });
  it('lote sem leitura na semana não usa o fornecido de ontem', () => {
    expect(
      previstoDoDia(lote, dieta, cocho({ leitura: null, em_manejo_de_cocho: false }))?.origem
    ).toBe('teorico');
  });
  it('sal mineral é g/cabeça e não sofre ajuste de cocho', () => {
    const sal = { id: 's', tipo: 'Sal Mineral', consumo_esperado: 80 };
    expect(previstoDoDia(lote, sal, cocho())?.kg).toBeCloseTo(0.32);
  });
  it('lote sem peso não vira previsto zero', () => {
    expect(previstoDoDia({ num_animais: 4, peso_medio: 0 }, dieta, null)).toBeNull();
  });
});

describe('eficiência, sobra e numeração', () => {
  it('980 de 1.000 = 98%, dentro do alvo', () => {
    expect(eficienciaTrato(980, 1000)).toBeCloseTo(98);
    expect(eficienciaNoAlvo(98)).toBe(true);
    expect(eficienciaNoAlvo(90)).toBe(false);
    expect(eficienciaTrato(980, null)).toBeNull();
  });
  it('consumo = fornecido − sobra', () => {
    expect(500 * fracaoConsumida(500, 25)).toBeCloseTo(475);
    expect(fracaoConsumida(500, null)).toBe(1);
  });
  it('próximo número do trato', () => {
    expect(proximoNumeroTrato([])).toBe(1);
    expect(proximoNumeroTrato([1, 2])).toBe(3);
    expect(proximoNumeroTrato([6])).toBe(6);
  });
});
