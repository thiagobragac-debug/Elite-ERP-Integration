/** Índice sazonal (MER-09): média de cada mês ÷ média do ano × 100, tirada de vários anos completos. */

export interface LinhaDiaria {
  /** 'MM-DD' */
  key: string;
  [ano: string]: unknown;
}

export interface IndiceMes {
  mes: number; // 1..12
  media: number;
  min: number;
  max: number;
  anos: number;
}

export interface ResultadoSazonal {
  anosUsados: string[];
  meses: IndiceMes[];
  /** por ano: índice de cada mês (12 posições) */
  porAno: Record<string, number[]>;
}

export const MINIMO_ANOS_COMPLETOS = 3;

/** Médias mensais do ano; null se algum mês do ano não tem cotação (ano incompleto). */
const mediasMensais = (linhas: LinhaDiaria[], ano: string): number[] | null => {
  const soma = new Array(12).fill(0);
  const qtd = new Array(12).fill(0);
  for (const l of linhas) {
    const v = l[ano];
    if (typeof v === 'number' && Number.isFinite(v) && v > 0) {
      const m = Number(l.key.slice(0, 2)) - 1;
      if (m >= 0 && m < 12) {
        soma[m] += v;
        qtd[m] += 1;
      }
    }
  }
  if (qtd.some((q) => q === 0)) {
    return null;
  }
  return soma.map((s, i) => s / qtd[i]);
};

export function calcularIndiceSazonal(
  linhas: LinhaDiaria[],
  anos: string[]
): ResultadoSazonal | null {
  const porAno: Record<string, number[]> = {};
  for (const ano of anos) {
    const med = mediasMensais(linhas, ano);
    if (!med) {
      continue;
    }
    const mediaAno = med.reduce((a, b) => a + b, 0) / 12;
    if (mediaAno > 0) {
      porAno[ano] = med.map((m) => (m / mediaAno) * 100);
    }
  }
  const anosUsados = Object.keys(porAno).sort();
  if (anosUsados.length < MINIMO_ANOS_COMPLETOS) {
    return null;
  }
  const meses: IndiceMes[] = [];
  for (let i = 0; i < 12; i++) {
    const vals = anosUsados.map((a) => porAno[a][i]);
    meses.push({
      mes: i + 1,
      media: vals.reduce((a, b) => a + b, 0) / vals.length,
      min: Math.min(...vals),
      max: Math.max(...vals),
      anos: vals.length,
    });
  }
  return { anosUsados, meses, porAno };
}

const NOMES = ['jan', 'fev', 'mar', 'abr', 'mai', 'jun', 'jul', 'ago', 'set', 'out', 'nov', 'dez'];
export const nomeMes = (mes: number): string => NOMES[mes - 1] || String(mes);

/** CSV (separador ;, decimal vírgula) da tabela de índices e da série por ano. */
export function csvIndiceSazonal(r: ResultadoSazonal): string {
  const f = (n: number) => n.toFixed(1).replace('.', ',');
  const linhas = ['Mês;Índice médio;Mínimo;Máximo;Anos'];
  for (const m of r.meses) {
    linhas.push([nomeMes(m.mes), f(m.media), f(m.min), f(m.max), m.anos].join(';'));
  }
  linhas.push('');
  linhas.push(['Ano', ...NOMES].join(';'));
  for (const a of r.anosUsados) {
    linhas.push([a, ...r.porAno[a].map(f)].join(';'));
  }
  return linhas.join('\n');
}
