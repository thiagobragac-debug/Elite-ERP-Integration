/** BOV-B-16: mesma tolerância de `apply_nutrition_feed` (±30% do previsto). */
const TOLERANCIA_TRATO = 0.3;

interface TratoConferivel {
  previsto_kg?: number | null;
  insumos?: Array<{ quantidade: number }>;
}

/** Desvio do fornecido sobre o previsto (0,5 = 50% acima), ou null se está dentro da tolerância. */
export function desvioDoPrevisto(trato: TratoConferivel): number | null {
  const previsto = Number(trato.previsto_kg) || 0;
  if (previsto <= 0) {
    return null;
  }
  const fornecido = (trato.insumos ?? []).reduce((t, i) => t + (Number(i.quantidade) || 0), 0);
  const desvio = (fornecido - previsto) / previsto;
  // folga para o arredondamento da divisão por insumo
  return Math.abs(desvio) > TOLERANCIA_TRATO + 1e-9 ? desvio : null;
}

/** Mesmo limite de `apply_nutrition_feed`: matéria seca acima disto (% do peso vivo) dificilmente é consumo real. */
const LIMITE_MS_PCT_PV = 3.5;

/**
 * Matéria seca do trato em % do peso vivo quando passa do limite, ou null. Sem o número da matéria seca, das
 * cabeças ou do peso não há o que conferir (o servidor também não confere).
 */
export function materiaSecaExcessiva(trato: {
  kg: number;
  percentualMs?: number | null;
  cabecas?: number | null;
  pesoMedio?: number | null;
}): number | null {
  const ms = Number(trato.percentualMs) || 0;
  const cabecas = Number(trato.cabecas) || 0;
  const peso = Number(trato.pesoMedio) || 0;
  if (!(trato.kg > 0) || ms <= 0 || cabecas <= 0 || peso <= 0) {
    return null;
  }
  const pct = Math.round(((trato.kg * ms) / 100 / cabecas / peso) * 1000) / 10;
  return pct > LIMITE_MS_PCT_PV ? pct : null;
}
