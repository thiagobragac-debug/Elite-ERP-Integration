/** BOV-B-16: mesma tolerância de `apply_nutrition_feed` (±30% do previsto). */
export const TOLERANCIA_TRATO = 0.3;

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
