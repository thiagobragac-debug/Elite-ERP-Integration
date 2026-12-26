/**
 * Normaliza um array de sparkline:
 * 1. Garante que todos os pontos tenham label (string vazia se ausente)
 * 2. Valor que não é número finito vira null: a barra fica apagada, nunca zero
 * 3. Interpola para no mínimo 15 pontos se o array for muito curto
 */
export function normalizeSparkline(
  input?: { value: number | null; label?: string }[],
  interpolate = false
): { value: number | null; label: string }[] {
  if (!input || !input.some((s) => typeof s.value === 'number' && isFinite(s.value))) {
    return [];
  }

  const withLabels = input.map((s) => ({
    value: typeof s.value === 'number' && isFinite(s.value) ? s.value : null,
    label: s.label ?? '',
  }));

  const pontos = withLabels.filter((s): s is { value: number; label: string } => s.value !== null);
  if (!interpolate || withLabels.length >= 5) {
    return withLabels;
  }

  const targetCount = 15;

  if (pontos.length === 1) {
    return Array(targetCount)
      .fill(null)
      .map(() => ({ ...pontos[0] }));
  }

  const result: { value: number; label: string }[] = [];
  for (let i = 0; i < targetCount; i++) {
    const t = i / (targetCount - 1);
    const srcIdx = t * (pontos.length - 1);
    const lo = Math.floor(srcIdx);
    const hi = Math.min(lo + 1, pontos.length - 1);
    const frac = srcIdx - lo;
    const interpolatedValue = pontos[lo].value + (pontos[hi].value - pontos[lo].value) * frac;
    result.push({
      value: interpolatedValue,
      label: pontos[hi].label || pontos[lo].label || '',
    });
  }
  return result;
}
