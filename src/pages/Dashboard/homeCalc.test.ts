import { describe, it, expect } from 'vitest';
import {
  paresDeGanho,
  serieSemanal,
  projecaoPorLote,
  sparkSaldo,
  taxaMortalidade,
  fmtMoeda,
} from './homeCalc';

const p = (animal: string, data: string, peso: number, lote: string | null = 'L1') => ({
  animal_id: animal,
  data_pesagem: data,
  peso,
  animais: { lote_id: lote },
});

describe('paresDeGanho', () => {
  it('só pareia pesagens do MESMO animal', () => {
    const pares = paresDeGanho([p('A', '2026-12-01', 400), p('B', '2026-12-11', 500)]);
    expect(pares).toHaveLength(0);
  });

  it('calcula ganho e dias entre pesagens consecutivas', () => {
    const [par] = paresDeGanho([p('A', '2026-12-01', 400), p('A', '2026-12-11', 410)]);
    expect(par.ganho).toBe(10);
    expect(par.dias).toBe(10);
  });

  it('descarta intervalo zerado e GMD absurdo (> 5 kg/dia)', () => {
    const pares = paresDeGanho([
      p('A', '2026-12-01', 400),
      p('A', '2026-12-01', 405),
      p('B', '2026-12-01', 300),
      p('B', '2026-12-02', 380),
    ]);
    expect(pares).toHaveLength(0);
  });
});

describe('serieSemanal', () => {
  it('GMD ponderado por dias-animal, negativo preservado', () => {
    const rows = [
      p('A', '2026-12-01', 400),
      p('A', '2026-12-11', 390), // -1,0 kg/dia
      p('B', '2026-12-01', 300),
      p('B', '2026-12-11', 310), // +1,0 kg/dia
      p('C', '2026-12-04', 350),
      p('C', '2026-12-14', 340), // -1,0 kg/dia
    ];
    const s = serieSemanal(rows, '2026-12-14', 2);
    // semana 08–14/12 contém os três pares: ganhos -10, +10, -10 em 30 dias-animal
    expect(s[1].gmd).toBeCloseTo(-0.333, 3);
    expect(s[1].animais).toBe(3);
  });

  it('semana sem pesagem não inventa valor', () => {
    const s = serieSemanal([], '2026-12-14', 3);
    expect(s.every((x) => x.gmd === null && x.peso === null && x.arroba === null)).toBe(true);
  });

  it('arroba usa rendimento de carcaça (540 kg × 52% ÷ 15), não peso vivo ÷ 15', () => {
    const s = serieSemanal([p('A', '2026-12-12', 540)], '2026-12-14', 1, 52);
    expect(s[0].arroba).toBeCloseTo(18.72, 2);
  });
});

describe('projecaoPorLote', () => {
  it('projeta dias até o peso-alvo pelo GMD do lote', () => {
    const rows = [
      p('A', '2026-11-20', 420),
      p('A', '2026-12-10', 440), // 1,0 kg/dia
      p('B', '2026-11-20', 400),
      p('B', '2026-12-10', 420),
    ];
    const [lote] = projecaoPorLote(rows, '2026-12-14', 500);
    expect(lote.animais).toBe(2);
    expect(lote.pesoMedio).toBe(430);
    expect(lote.gmd).toBe(1);
    expect(lote.dias).toBe(70);
  });

  it('lote já no peso-alvo = 0 dia; sem GMD positivo = null', () => {
    const pronto = projecaoPorLote([p('A', '2026-12-10', 510)], '2026-12-14', 500);
    expect(pronto[0].dias).toBe(0);
    const parado = projecaoPorLote(
      [p('A', '2026-11-20', 400), p('A', '2026-12-10', 400)],
      '2026-12-14',
      500
    );
    expect(parado[0].dias).toBeNull();
  });

  it('ignora animal sem pesagem nos últimos 90 dias', () => {
    expect(projecaoPorLote([p('A', '2026-06-01', 400)], '2026-12-14', 500)).toHaveLength(0);
  });
});

describe('sparkSaldo', () => {
  it('reconstrói o saldo passado a partir do saldo atual e do extrato', () => {
    const spark = sparkSaldo(
      1000,
      [
        { data: '2026-12-13', tipo: 'CREDITO', valor: 300 },
        { data: '2026-12-14', tipo: 'DEBITO', valor: 100 },
      ],
      '2026-12-14',
      3,
      1
    );
    expect(spark.map((s) => s.value)).toEqual([800, 1100, 1000]);
  });
});

describe('taxaMortalidade / fmtMoeda', () => {
  it('mortes sobre rebanho médio', () => {
    expect(taxaMortalidade(2, 90, 110)).toBeCloseTo(2, 5);
    expect(taxaMortalidade(1, 0, 0)).toBeNull();
  });
  it('formata em reais e em milhões', () => {
    expect(fmtMoeda(1_250_000)).toContain('1,25 mi');
    expect(fmtMoeda(-10000)).toContain('10.000');
  });
});
