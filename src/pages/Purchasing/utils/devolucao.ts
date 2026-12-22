/** EST-07: quanto de cada item da nota ainda pode ser devolvido (unidade base). */
export function restanteDevolucao(
  itens: { id: string; quantidade_estoque: number | string }[],
  devolucoes: { tipo: string; itens: { item_id: string; quantidade: number }[] | null }[]
): Record<string, number> {
  const restante: Record<string, number> = {};
  for (const i of itens) {
    restante[i.id] = Number(i.quantidade_estoque) || 0;
  }
  for (const d of devolucoes) {
    if (d.tipo !== 'DEVOLUCAO') {
      continue;
    }
    for (const x of d.itens || []) {
      if (x.item_id in restante) {
        restante[x.item_id] = Math.max(
          0,
          Math.round((restante[x.item_id] - Number(x.quantidade)) * 1e6) / 1e6
        );
      }
    }
  }
  return restante;
}

/** EST-04: pedido sem cotação acima do limite da empresa (0 = desligado) pede justificativa. */
export function exigeJustificativaSemCotacao(
  limite: number,
  total: number,
  cotacaoId: string | null | undefined
): boolean {
  return !cotacaoId && limite > 0 && total > limite;
}
