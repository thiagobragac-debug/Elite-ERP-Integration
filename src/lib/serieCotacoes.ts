/**
 * Séries de cotação no tempo real do calendário (MER-06). Um buraco de coleta aparece como buraco: a linha
 * quebra, a faixa é marcada e nenhuma média, banda ou volatilidade é calculada atravessando o vazio.
 */
import { acharLacunas } from './marketIndicators';

const MS_DIA = 86_400_000;
/** Acima disso, o vão entre duas cotações é falha de coleta (feriado prolongado cabe em 6 dias). */
export const TOLERANCIA_LACUNA_DIAS = 6;
/** Uma janela com menos que isso dos dias úteis não vira média. */
const COBERTURA_MINIMA = 0.6;

export interface PontoCotacao {
  date: string;
  value: number;
}

/** Meio-dia UTC: o dia não muda com o fuso do navegador. */
export const tsDaData = (iso: string): number => Date.parse(`${iso.split('T')[0]}T12:00:00Z`);

/** "15/12" ou "15/12/26" a partir do eixo de tempo. */
export const rotuloDoTs = (ts: number, comAno = false): string =>
  new Date(ts).toLocaleDateString('pt-BR', {
    day: '2-digit',
    month: '2-digit',
    ...(comAno ? { year: '2-digit' as const } : {}),
    timeZone: 'UTC',
  });

export type PontoNoTempo<T> = T & { ts: number };

/**
 * Põe cada ponto no eixo de tempo e insere um ponto vazio no começo de cada lacuna longa, para o gráfico
 * interromper a linha em vez de ligar os dois lados.
 */
export function quebrarNasLacunas<T extends { date: string }>(
  pontos: T[],
  toleranciaDias = TOLERANCIA_LACUNA_DIAS
): (PontoNoTempo<T> | { ts: number; date: string; vazio: true })[] {
  const out: (PontoNoTempo<T> | { ts: number; date: string; vazio: true })[] = [];
  pontos.forEach((p, i) => {
    const ts = tsDaData(p.date);
    if (i > 0) {
      const antes = tsDaData(pontos[i - 1].date);
      if ((ts - antes) / MS_DIA > toleranciaDias) {
        const t = antes + MS_DIA;
        out.push({ ts: t, date: new Date(t).toISOString().slice(0, 10), vazio: true });
      }
    }
    out.push({ ...p, ts });
  });
  return out;
}

/** Faixas sem coleta DENTRO da série, para sombrear no gráfico. */
export function faixasSemColeta(datas: string[]): { x1: number; x2: number; dias: number }[] {
  if (datas.length < 2) {
    return [];
  }
  const fim = [...datas].sort()[datas.length - 1];
  return acharLacunas(datas, { fim, toleranciaDias: TOLERANCIA_LACUNA_DIAS }).map((l) => ({
    x1: tsDaData(l.de) - MS_DIA,
    x2: tsDaData(l.ate) + MS_DIA,
    dias: l.dias,
  }));
}

/** Segunda a sexta na janela de `dias` dias corridos que termina em `ts`. */
function diasUteisNaJanela(ts: number, dias: number): number {
  let n = 0;
  for (let i = 0; i < dias; i++) {
    const dow = new Date(ts - i * MS_DIA).getUTCDay();
    if (dow !== 0 && dow !== 6) {
      n++;
    }
  }
  return n;
}

/** Valores de cada janela móvel de dias corridos; null quando falta cotação demais nela. */
function janelas(pontos: PontoCotacao[], dias: number): (number[] | null)[] {
  let ini = 0;
  return pontos.map((p, i) => {
    const ts = tsDaData(p.date);
    while (tsDaData(pontos[ini].date) <= ts - dias * MS_DIA) {
      ini++;
    }
    const valores = pontos.slice(ini, i + 1).map((x) => x.value);
    return valores.length >= diasUteisNaJanela(ts, dias) * COBERTURA_MINIMA ? valores : null;
  });
}

const media = (v: number[]) => v.reduce((a, b) => a + b, 0) / v.length;

/** Média móvel por dias corridos (7, 30...). */
export const mediaMovelDias = (pontos: PontoCotacao[], dias: number): (number | null)[] =>
  janelas(pontos, dias).map((v) => (v ? media(v) : null));

/** Bandas de Bollinger: média ± 2 desvios em 28 dias corridos (= 20 dias úteis). */
export const bandasBollinger = (
  pontos: PontoCotacao[],
  dias = 28
): ({ superior: number; inferior: number } | null)[] =>
  janelas(pontos, dias).map((v) => {
    if (!v) {
      return null;
    }
    const m = media(v);
    const dp = Math.sqrt(media(v.map((x) => (x - m) ** 2)));
    return { superior: m + 2 * dp, inferior: m - 2 * dp };
  });

/**
 * Volatilidade anualizada (%): desvio-padrão dos retornos diários (log) × √252. O retorno que atravessa uma
 * lacuna de coleta não é diário e fica de fora.
 */
export function volatilidadeAnual(pontos: PontoCotacao[]): number | null {
  const ret: number[] = [];
  for (let i = 1; i < pontos.length; i++) {
    const a = pontos[i - 1];
    const b = pontos[i];
    const vao = (tsDaData(b.date) - tsDaData(a.date)) / MS_DIA;
    if (a.value > 0 && b.value > 0 && vao <= TOLERANCIA_LACUNA_DIAS) {
      ret.push(Math.log(b.value / a.value));
    }
  }
  if (ret.length < 2) {
    return null;
  }
  const m = media(ret);
  const variancia = ret.reduce((acc, x) => acc + (x - m) ** 2, 0) / (ret.length - 1);
  return Math.sqrt(variancia) * Math.sqrt(252) * 100;
}

/**
 * Série diária (uma posição por dia do ano): fim de semana e feriado repetem a última cotação, que é a que
 * vale nesses dias; lacuna longa, começo e fim da série continuam vazios.
 */
export function preencherVaosCurtos(
  valores: (number | null | undefined)[],
  toleranciaDias = TOLERANCIA_LACUNA_DIAS
): (number | null)[] {
  const out: (number | null)[] = valores.map((v) => v ?? null);
  let ultimo = -1;
  out.forEach((v, i) => {
    if (v === null) {
      return;
    }
    if (ultimo >= 0 && i - ultimo > 1 && i - ultimo <= toleranciaDias) {
      out.fill(out[ultimo], ultimo + 1, i);
    }
    ultimo = i;
  });
  return out;
}
