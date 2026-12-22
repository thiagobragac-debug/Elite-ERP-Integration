/** FRO-22: razão entre duas séries de periodicidades diferentes, usando a última cotação anterior. */
type Ponto = { date: string; value: number | string };

export function razaoSeries(numerador: Ponto[], denominador: Ponto[]) {
  const den = [...denominador].sort((a, b) => a.date.localeCompare(b.date));
  let i = 0;
  let ultimo: number | null = null;
  return [...numerador]
    .sort((a, b) => a.date.localeCompare(b.date))
    .flatMap((p) => {
      while (i < den.length && den[i].date <= p.date) {
        ultimo = Number(den[i++].value);
      }
      return ultimo && ultimo > 0 ? [{ date: p.date, value: Number(p.value) / ultimo }] : [];
    });
}

/** Posição do atual entre mínima e máxima (0 a 100); série constante ou de um ponto = 100. */
export function posicaoNaFaixa(
  atual: number | null,
  min: number | null,
  max: number | null
): number {
  if (atual === null || min === null || max === null) {
    return 0;
  }
  return max > min ? ((atual - min) / (max - min)) * 100 : 100;
}
