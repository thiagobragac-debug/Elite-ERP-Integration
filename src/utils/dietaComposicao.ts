// NUT-04: composição da dieta (MS, PB, NDT) a partir dos ingredientes e unidade do consumo esperado.

export type UnidadeConsumo = 'PCT_PV' | 'G_CAB_DIA' | 'G_KG_PV';

export const UNIDADES_CONSUMO: { value: UnidadeConsumo; label: string; sufixo: string }[] = [
  { value: 'PCT_PV', label: '% do peso vivo (matéria seca)', sufixo: '% do Peso Vivo (MS)' },
  { value: 'G_CAB_DIA', label: 'g por cabeça por dia', sufixo: 'g/cab/dia' },
  { value: 'G_KG_PV', label: 'g por kg de peso vivo por dia', sufixo: 'g/kg PV/dia' },
];

/** Unidade do consumo esperado; dieta antiga (sem a coluna) de sal mineral segue em g/cab/dia. */
export function unidadeConsumo(
  dieta?: { tipo?: string | null; consumo_unidade?: string | null } | null
): UnidadeConsumo {
  const u = dieta?.consumo_unidade;
  if (u === 'PCT_PV' || u === 'G_CAB_DIA' || u === 'G_KG_PV') {
    // coluna nova vem 'PCT_PV' por padrão: sal mineral antigo sem backfill continua em g/cab/dia
    return u === 'PCT_PV' && dieta?.tipo === 'Sal Mineral' ? 'G_CAB_DIA' : u;
  }
  return dieta?.tipo === 'Sal Mineral' ? 'G_CAB_DIA' : 'PCT_PV';
}

/** Rótulo curto da unidade (g/cab, g/kg PV, % PV). */
export const rotuloConsumo = (
  d?: { tipo?: string | null; consumo_unidade?: string | null } | null
): string => ({ PCT_PV: '% PV', G_CAB_DIA: 'g/cab', G_KG_PV: 'g/kg PV' })[unidadeConsumo(d)];

export interface IngredienteComposicao {
  quantidade: number;
  ms_pct?: number | null;
  pb_pct_ms?: number | null;
  ndt_pct_ms?: number | null;
  fdn_pct_ms?: number | null;
  volumoso?: boolean | null;
}

export interface ComposicaoDieta {
  /** Todos os ingredientes com quantidade têm MS cadastrada: a MS da dieta é calculada. */
  msCompleta: boolean;
  /** MS da dieta, % da matéria natural: Σ(q·ms) ÷ Σq. */
  ms: number | null;
  /** PB, % da MS: Σ(q·ms·pb) ÷ Σ(q·ms). Só se todos têm PB. */
  pb: number | null;
  ndt: number | null;
  /** FDN, % da MS: só com FDN em todos os ingredientes. */
  fdn: number | null;
  /** Volumoso, % da MS: só se algum ingrediente está marcado como volumoso. */
  volumosoPct: number | null;
  /** Inclusão de cada ingrediente na MS da dieta (%), na ordem recebida; null sem MS. */
  inclusaoMsPct: (number | null)[];
  semMs: number;
}

const num = (v: unknown): number | null => {
  const n = Number(v);
  return v === null || v === undefined || v === '' || !Number.isFinite(n) ? null : n;
};

export function composicaoDieta(ingredientes: IngredienteComposicao[]): ComposicaoDieta {
  const lista = ingredientes.filter((i) => (Number(i.quantidade) || 0) > 0);
  const totalQ = lista.reduce((s, i) => s + Number(i.quantidade), 0);
  const semMs = lista.filter((i) => !((num(i.ms_pct) ?? 0) > 0)).length;
  const vazio: ComposicaoDieta = {
    msCompleta: false,
    ms: null,
    pb: null,
    ndt: null,
    fdn: null,
    volumosoPct: null,
    inclusaoMsPct: ingredientes.map(() => null),
    semMs,
  };
  if (lista.length === 0 || totalQ <= 0 || semMs > 0) {
    return vazio;
  }
  const msTotal = lista.reduce((s, i) => s + Number(i.quantidade) * (num(i.ms_pct) as number), 0);
  const ms = msTotal / totalQ;
  const ponderado = (campo: 'pb_pct_ms' | 'ndt_pct_ms' | 'fdn_pct_ms'): number | null => {
    if (lista.some((i) => num(i[campo]) === null)) {
      return null;
    }
    const soma = lista.reduce(
      (s, i) => s + Number(i.quantidade) * (num(i.ms_pct) as number) * (num(i[campo]) as number),
      0
    );
    return msTotal > 0 ? soma / msTotal : null;
  };
  return {
    msCompleta: true,
    ms,
    pb: ponderado('pb_pct_ms'),
    ndt: ponderado('ndt_pct_ms'),
    fdn: ponderado('fdn_pct_ms'),
    volumosoPct:
      lista.some((i) => i.volumoso) && msTotal > 0
        ? (lista
            .filter((i) => i.volumoso)
            .reduce((s, i) => s + Number(i.quantidade) * (num(i.ms_pct) as number), 0) /
            msTotal) *
          100
        : null,
    inclusaoMsPct: ingredientes.map((i) =>
      (Number(i.quantidade) || 0) > 0 && msTotal > 0
        ? ((Number(i.quantidade) * (num(i.ms_pct) ?? 0)) / msTotal) * 100
        : null
    ),
    semMs: 0,
  };
}

/**
 * kg de matéria natural por dia a partir do consumo esperado e da unidade.
 *  PCT_PV: % do PV em MS (divide pela MS da dieta); G_CAB_DIA: g/cab; G_KG_PV: g/kg PV (× peso médio × cabeças ÷ 1000).
 */
export function kgMnDia(
  unidade: UnidadeConsumo,
  consumo: number,
  cabecas: number,
  pesoMedio: number,
  msPct: number | null | undefined
): number | null {
  if (!(consumo > 0) || !(cabecas > 0)) {
    return null;
  }
  if (unidade === 'G_CAB_DIA') {
    return (consumo * cabecas) / 1000;
  }
  if (!(pesoMedio > 0)) {
    return null;
  }
  if (unidade === 'G_KG_PV') {
    return (consumo * pesoMedio * cabecas) / 1000;
  }
  const ms = Number(msPct) > 0 ? Number(msPct) / 100 : 1;
  return ((consumo / 100) * pesoMedio * cabecas) / ms;
}
