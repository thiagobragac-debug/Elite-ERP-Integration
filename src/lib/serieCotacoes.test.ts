import { describe, expect, it } from 'vitest';
import {
  bandasBollinger,
  faixasSemColeta,
  mediaMovelDias,
  preencherVaosCurtos,
  quebrarNasLacunas,
  rotuloDoTs,
  volatilidadeAnual,
} from './serieCotacoes';

/** Cotações de segunda a sexta entre duas datas. */
const uteis = (de: string, ate: string, valor = (i: number) => 300 + i) => {
  const out: { date: string; value: number }[] = [];
  for (let t = Date.parse(de); t <= Date.parse(ate); t += 86_400_000) {
    const d = new Date(t);
    if (d.getUTCDay() % 6 !== 0) {
      out.push({ date: d.toISOString().slice(0, 10), value: valor(out.length) });
    }
  }
  return out;
};
// o buraco real da série: 25/09 a 04/12/2026
const comBuraco = [...uteis('2026-08-03', '2026-09-25'), ...uteis('2026-12-04', '2026-12-14')];

describe('lacuna de coleta (MER-06)', () => {
  it('a linha quebra em 25/09 e recomeça em 04/12', () => {
    const g = quebrarNasLacunas(comBuraco);
    const vazios = g.filter((p) => 'vazio' in p);
    expect(vazios).toHaveLength(1);
    expect(vazios[0].date).toBe('2026-09-26');
    const i = g.indexOf(vazios[0]);
    expect(g[i - 1].date).toBe('2026-09-25');
    expect(g[i + 1].date).toBe('2026-12-04');
  });
  it('fim de semana e feriado prolongado não quebram', () => {
    expect(quebrarNasLacunas(uteis('2026-08-03', '2026-08-31')).some((p) => 'vazio' in p)).toBe(
      false
    );
  });
  it('a faixa sombreada vai da última à primeira cotação em volta do buraco', () => {
    const [f, ...resto] = faixasSemColeta(comBuraco.map((p) => p.date));
    expect(resto).toHaveLength(0);
    expect([rotuloDoTs(f.x1), rotuloDoTs(f.x2)]).toEqual(['25/09', '04/12']);
    expect(f.dias).toBe(70);
    expect(faixasSemColeta(['2026-12-14'])).toEqual([]);
  });
});

describe('médias por dias corridos', () => {
  it('média de 30 dias não existe nos primeiros dias depois do buraco', () => {
    const m = mediaMovelDias(comBuraco, 30);
    expect(m[comBuraco.findIndex((p) => p.date === '2026-09-25')]).not.toBeNull();
    expect(m[comBuraco.findIndex((p) => p.date === '2026-12-04')]).toBeNull();
    expect(m[m.length - 1]).toBeNull();
  });
  it('média de 7 dias usa só a semana corrida', () => {
    const s = uteis('2026-08-03', '2026-08-14'); // 300..309
    const m = mediaMovelDias(s, 7);
    expect(m[m.length - 1]).toBe((305 + 306 + 307 + 308 + 309) / 5);
    expect(m[0]).toBeNull();
  });
  it('bandas de Bollinger com preço parado colam na média', () => {
    const b = bandasBollinger(uteis('2026-08-03', '2026-09-25', () => 300));
    expect(b[b.length - 1]).toEqual({ superior: 300, inferior: 300 });
  });
});

describe('volatilidadeAnual', () => {
  it('o salto através do buraco não conta como retorno diário', () => {
    const parado = [
      ...uteis('2026-09-01', '2026-09-25', () => 300),
      ...uteis('2026-12-04', '2026-12-14', () => 390),
    ];
    expect(volatilidadeAnual(parado)).toBe(0);
  });
  it('sem retornos suficientes não calcula', () => {
    expect(volatilidadeAnual(uteis('2026-12-07', '2026-12-08'))).toBeNull();
  });
});

describe('preencherVaosCurtos', () => {
  it('repete a sexta no fim de semana e deixa a lacuna longa vazia', () => {
    const longa = Array(10).fill(null);
    expect(preencherVaosCurtos([null, 10, null, null, 12, ...longa, 15, null])).toEqual([
      null,
      10,
      10,
      10,
      12,
      ...longa,
      15,
      null,
    ]);
  });
});
