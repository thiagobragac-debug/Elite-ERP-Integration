/** EST-19: ponto de pedido sugerido = consumo médio diário x prazo de reposição (+ dias de segurança). */
export function pontoPedidoSugerido(
  consumoDiario: number | null | undefined,
  prazoDias: number | null | undefined,
  diasSeguranca = 0
): number | null {
  const consumo = Number(consumoDiario);
  const prazo = Number(prazoDias);
  if (!(consumo > 0) || !(prazo > 0)) {
    return null;
  }
  return Math.ceil(consumo * (prazo + diasSeguranca) - 1e-9);
}
