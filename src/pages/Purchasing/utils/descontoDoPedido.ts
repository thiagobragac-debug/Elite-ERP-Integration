/** Desconto do pedido que ainda não foi usado por outra nota dele (recebimento parcial). Nunca negativo. */
export function descontoQueFalta(
  doPedido: number | string | null | undefined,
  notas: { desconto?: number | string | null }[]
): number {
  const usado = notas.reduce((soma, n) => soma + Number(n.desconto || 0), 0);
  return Math.max(0, Math.round((Number(doPedido || 0) - usado) * 100) / 100);
}
