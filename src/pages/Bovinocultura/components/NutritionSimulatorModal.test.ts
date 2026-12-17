import { describe, expect, it } from 'vitest';
import { calcSimulation, percPVDaDieta } from './NutritionSimulatorModal';

const base = {
  cabecas: 100,
  pesoEntrada: 300,
  diasTrato: 30,
  gmd: 1,
  percPV: 2,
  preco: 300,
  custoAquisicaoArroba: 0,
  outrosCustosCabeca: 0,
  costPerKg: 3,
  percentualMS: 99,
  arrobaBase: 'carcaca' as const,
  rendCarcaca: 52,
  caLimites: { excelente: 6, adequado: 8, alto: 10 },
};

describe('simulador: consumo em g/cab/dia (sal mineral)', () => {
  it('120 g/cab/dia a R$ 3,00/kg custa R$ 0,36/cab/dia, sem depender do peso', () => {
    const leve = calcSimulation({ ...base, gramasCabDia: 120 });
    const pesado = calcSimulation({ ...base, pesoEntrada: 500, gramasCabDia: 120 });
    expect(leve.custoDiarioCab).toBeCloseTo(0.36, 6);
    expect(pesado.custoDiarioCab).toBeCloseTo(0.36, 6);
    expect(leve.custoAlimCabPeriodo).toBeCloseTo(10.8, 6);
  });

  it('sem gramas continua pelo % do peso vivo', () => {
    const r = calcSimulation({ ...base, percentualMS: 88 });
    // peso médio 315 kg × 2% ÷ 0,88 = 7,16 kg MN/dia
    expect(r.consumoMNDia).toBeCloseTo((315 * 0.02) / 0.88, 6);
  });
});

describe('percPVDaDieta (NUT-04)', () => {
  it('proteinado 1 g/kg PV a 88% MS = 0,088% do PV em MS', () => {
    expect(
      percPVDaDieta({
        tipo: 'Proteinado',
        consumo_unidade: 'G_KG_PV',
        consumo_esperado: 1,
        percentual_ms: 88,
      })
    ).toBeCloseTo(0.088, 6);
  });
  it('% PV segue igual; g/cab/dia não vira % do PV', () => {
    expect(percPVDaDieta({ tipo: 'Total Mix', consumo_esperado: 2.5 })).toBe(2.5);
    expect(percPVDaDieta({ tipo: 'Sal Mineral', consumo_esperado: 120 })).toBeNull();
  });
});
