import { describe, it, expect } from 'vitest';
import {
  paresDeGanho,
  serieSemanal,
  fatosDosLotes,
  projecaoPorLote,
  sparkSaldo,
  taxaMortalidade,
  fmtMoeda,
  type PesagemHome,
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

describe('projecaoPorLote (PNL-02)', () => {
  const ALVOS = { macho: 500, femea: 420 };
  const lote = (extra: Partial<Parameters<typeof fatosDosLotes>[2][number]> = {}) => ({
    loteId: 'L1',
    nome: 'Lote 1',
    finalidade: 'Engorda',
    pesoAlvo: null,
    confinado: false,
    ...extra,
  });
  const projetar = (rows: PesagemHome[], lotes = [lote()]) =>
    projecaoPorLote(fatosDosLotes(rows, '2026-12-14', lotes), ALVOS);
  const cat = (animal: string, sexo: string, categoria: string, peso = 400): PesagemHome => ({
    animal_id: animal,
    data_pesagem: '2026-12-10',
    peso,
    animais: { lote_id: 'L1', sexo, categoria },
  });

  it('projeta dias até o peso-alvo pelo GMD do lote', () => {
    const [l] = projetar([
      p('A', '2026-11-20', 420),
      p('A', '2026-12-10', 440), // 1,0 kg/dia
      p('B', '2026-11-20', 400),
      p('B', '2026-12-10', 420),
    ]);
    expect(l).toMatchObject({ nome: 'Lote 1', animais: 2, pesoMedio: 430, gmd: 1, dias: 70 });
  });

  it('o alvo cadastrado no lote vale mais que o da fazenda', () => {
    const [l] = projetar([p('A', '2026-12-10', 510)], [lote({ pesoAlvo: 540 })]);
    expect(l).toMatchObject({ pesoAlvo: 540, dias: null });
  });

  it('lote já no peso-alvo = 0 dia; sem GMD positivo = null', () => {
    expect(projetar([p('A', '2026-12-10', 510)])[0].dias).toBe(0);
    expect(projetar([p('A', '2026-11-20', 400), p('A', '2026-12-10', 400)])[0].dias).toBeNull();
  });

  it('novilha em engorda usa o peso-alvo de fêmea', () => {
    const [l] = projetar([cat('A', 'F', 'Novilha', 430), cat('B', 'F', 'Novilha', 430)]);
    expect(l).toMatchObject({ pesoAlvo: 420, dias: 0 });
  });

  it('lote de matrizes ou de cria não "fecha", mesmo pesado', () => {
    const vacas = [cat('A', 'F', 'Vaca', 520), cat('B', 'F', 'Vaca', 510)];
    expect(projetar(vacas, [lote({ finalidade: 'Cria' })])).toHaveLength(0);
    expect(projetar(vacas, [lote({ finalidade: 'Reprodução' })])).toHaveLength(0);
    expect(projetar(vacas, [lote({ finalidade: null })])).toHaveLength(0);
    // vaca de descarte em engorda ou no confinamento fecha
    expect(projetar(vacas, [lote({ finalidade: 'Descarte' })])).toHaveLength(1);
    expect(projetar(vacas, [lote({ finalidade: null, confinado: true })])).toHaveLength(1);
  });

  it('sem finalidade que diga, decide o gado', () => {
    const mista = [lote({ finalidade: 'Cria e Recria' })];
    expect(projetar([cat('A', 'M', 'Garrote')], mista)).toHaveLength(1);
    expect(projetar([cat('A', 'F', 'Vaca')], mista)).toHaveLength(0);
    expect(projetar([cat('A', 'M', 'Garrote')], [lote({ finalidade: '' })])).toHaveLength(1);
    expect(projetar([cat('A', 'M', 'Garrote')], [lote({ finalidade: 'Recria' })])).toHaveLength(1);
  });

  it('ignora animal sem pesagem nos últimos 90 dias e animal sem lote', () => {
    expect(projetar([p('A', '2026-06-01', 400)])).toHaveLength(0);
    expect(projetar([p('A', '2026-12-10', 400, null)])).toHaveLength(0);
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
