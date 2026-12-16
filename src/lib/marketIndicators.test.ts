import { describe, expect, it } from 'vitest';
import {
  acharLacunas,
  arrobaVivaParaCarcaca,
  compararComCepea,
  dataBR,
  formatarCotacao,
  lerNumeroBR,
  resumoRelacao,
  serieRelacao,
  valorAMercado,
} from './marketIndicators';

describe('acharLacunas', () => {
  it('ignora fim de semana e feriado curto', () => {
    const datas = ['2026-12-01', '2026-12-02', '2026-12-03', '2026-12-04', '2026-12-08'];
    expect(acharLacunas(datas, { fim: '2026-12-08' })).toEqual([]);
  });

  it('acha o buraco no meio da série', () => {
    const r = acharLacunas(['2026-09-24', '2026-09-25', '2026-12-04'], { fim: '2026-12-04' });
    expect(r).toHaveLength(1);
    expect(r[0]).toMatchObject({ de: '2026-09-26', ate: '2026-12-03', dias: 70 });
  });

  it('acha o buraco do começo do período (série de 30 dias com 1 ponto)', () => {
    const r = acharLacunas(['2026-12-04'], { inicio: '2026-11-07', fim: '2026-12-07' });
    expect(r).toHaveLength(1);
    expect(r[0].de).toBe('2026-11-07');
    expect(r[0].ate).toBe('2026-12-03');
  });

  it('avisa quando a série está desatualizada no fim', () => {
    const r = acharLacunas(['2026-11-20'], { fim: '2026-12-07' });
    expect(r).toHaveLength(1);
    expect(r[0].de).toBe('2026-11-21');
  });

  it('série vazia não gera aviso', () => {
    expect(acharLacunas([])).toEqual([]);
  });
});

describe('formatação', () => {
  it('moeda em pt-BR com duas casas', () => {
    expect(formatarCotacao(3687.71).replace(/\s/g, ' ')).toBe('R$ 3.687,71');
    expect(formatarCotacao(null)).toBe('---');
  });
  it('data sem deslocar por fuso', () => {
    expect(dataBR('2026-12-04')).toBe('04/12/2026');
    expect(dataBR('2026-12-04T23:30:00+00:00')).toBe('04/12/2026');
  });
});

describe('lerNumeroBR', () => {
  it.each([
    ['397,50', 397.5],
    ['1.234,50', 1234.5],
    ['1.000', 1000],
    ['1.500', 1500],
    ['397.50', 397.5],
    ['3.687,71', 3687.71],
    ['300', 300],
  ])('%s -> %d', (txt, esperado) => {
    expect(lerNumeroBR(txt)).toBe(esperado);
  });
  it('vazio e lixo viram NaN', () => {
    expect(lerNumeroBR('')).toBeNaN();
    expect(lerNumeroBR('abc')).toBeNaN();
  });
});

describe('relação de troca', () => {
  const bezerro = [
    { date: '2026-12-01', value: 3600 },
    { date: '2026-12-02', value: 3700 },
    { date: '2026-12-03', value: 3800 },
  ];
  const boi = [
    { date: '2026-12-02', value: 370 },
    { date: '2026-12-03', value: 380 },
    { date: '2026-12-04', value: 390 },
  ];
  it('só usa datas em que as duas séries existem', () => {
    const s = serieRelacao(bezerro, boi);
    expect(s.map((p) => p.date)).toEqual(['2026-12-02', '2026-12-03']);
    expect(s[0].value).toBeCloseTo(10, 6);
    expect(s[1].value).toBeCloseTo(10, 6);
  });
  it('ignora denominador zero', () => {
    expect(
      serieRelacao([{ date: '2026-12-01', value: 10 }], [{ date: '2026-12-01', value: 0 }])
    ).toEqual([]);
  });
  it('resume média, desvio e posição', () => {
    const r = resumoRelacao([
      { date: '2026-01-01', value: 8 },
      { date: '2026-02-01', value: 10 },
      { date: '2026-03-01', value: 12 },
    ]);
    expect(r).not.toBeNull();
    expect(r!.media).toBe(10);
    expect(r!.atual).toBe(12);
    expect(r!.desvioMediaPct).toBeCloseTo(20, 6);
    expect(r!.posicaoPct).toBe(100);
  });
  it('série vazia -> null', () => {
    expect(resumoRelacao([])).toBeNull();
  });
});

describe('comparação com a CEPEA', () => {
  it('@ viva vira @ de carcaça pelo rendimento', () => {
    // R$ 200/@ viva, rendimento 50% -> R$ 200/kg-vivo... 200/30*15/0,5 = 200
    expect(arrobaVivaParaCarcaca(200, 50)).toBeCloseTo(200, 6);
    // rendimento 52%: 200 × 0,5 ÷ 0,52 = 192,31
    expect(arrobaVivaParaCarcaca(200, 52)).toBeCloseTo(192.3077, 3);
  });
  it('preço em carcaça compara direto', () => {
    const r = compararComCepea(390, 'carcaca', 397.5)!;
    expect(r.diferenca).toBeCloseTo(-7.5, 6);
    expect(r.diferencaPct).toBeCloseTo(-1.8868, 3);
  });
  it('preço em @ viva é convertido antes de comparar', () => {
    const r = compararComCepea(200, 'viva', 192.3077, 52)!;
    expect(r.diferencaPct).toBeCloseTo(0, 3);
  });
  it('entradas inválidas -> null', () => {
    expect(compararComCepea(0, 'carcaca', 397.5)).toBeNull();
    expect(compararComCepea(390, 'carcaca', 0)).toBeNull();
    expect(compararComCepea(200, 'viva', 397.5, 0)).toBeNull();
  });
});

describe('valorAMercado', () => {
  it('multiplica arrobas pela cotação e recusa o que não é arroba de boi', () => {
    expect(valorAMercado(100, '@', 'Boi gordo', 300)).toEqual({ valor: 30000, precoArroba: 300 });
    expect(valorAMercado(100, 'KG', 'Boi gordo', 300)).toBeNull();
    expect(valorAMercado(100, '@', 'Milho', 300)).toBeNull();
    expect(valorAMercado(0, '@', 'Boi gordo', 300)).toBeNull();
    expect(valorAMercado(100, '@', 'Boi gordo', null)).toBeNull();
  });
});
