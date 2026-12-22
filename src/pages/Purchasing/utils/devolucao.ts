/** EST-07: quanto de cada item da nota ainda pode ser devolvido (unidade base). */
export function restanteDevolucao(
  itens: { id: string; quantidade_estoque: number | string }[],
  devolucoes: { tipo: string; itens: { item_id: string; quantidade: number }[] | null }[],
  recebimento?: RecebimentoDaNota | null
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
  if (recebimento) {
    limitarAoRecebido(restante, itens, devolucoes, recebimento);
  }
  return restante;
}

export type RecebimentoDaNota = {
  resolucao: string | null;
  recebimentos_compra_itens: { produto_id: string; quantidade: number | string }[];
};

/** Mesma regra do banco: não se devolve o que nunca chegou na descarga. */
function limitarAoRecebido(
  restante: Record<string, number>,
  itens: { id: string; produto_id?: string | null; is_storable?: boolean | null }[],
  devolucoes: { tipo: string; itens: { item_id: string; quantidade: number }[] | null }[],
  recebimento: RecebimentoDaNota
) {
  if (recebimento.resolucao === 'entregue') {
    return;
  }
  const chegou: Record<string, number> = {};
  for (const r of recebimento.recebimentos_compra_itens) {
    chegou[r.produto_id] = (chegou[r.produto_id] || 0) + Number(r.quantidade);
  }
  for (const d of devolucoes.filter((x) => x.tipo === 'DEVOLUCAO')) {
    for (const x of d.itens || []) {
      const produto = itens.find((i) => i.id === x.item_id)?.produto_id;
      if (produto && produto in chegou) {
        chegou[produto] -= Number(x.quantidade);
      }
    }
  }
  for (const i of itens) {
    if (i.is_storable !== false && i.produto_id) {
      restante[i.id] = Math.max(0, Math.min(restante[i.id], chegou[i.produto_id] || 0));
    }
  }
}

/** EST-04: pedido sem cotação acima do limite da empresa (0 = desligado) pede justificativa. */
export function exigeJustificativaSemCotacao(
  limite: number,
  total: number,
  cotacaoId: string | null | undefined
): boolean {
  return !cotacaoId && limite > 0 && total > limite;
}
