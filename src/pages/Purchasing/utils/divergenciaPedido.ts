const brl = (v: number) =>
  Number(v).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
const num = (v: number) => Number(v).toLocaleString('pt-BR', { maximumFractionDigits: 4 });

/** Texto legível das divergências devolvidas por rpc_conferir_nota_pedido (COM-05). */
export function textoDivergenciasPedido(lista: any[]): string[] {
  return (lista || []).map((d) => {
    switch (d?.tipo) {
      case 'PRODUTO_FORA_DO_PEDIDO':
        return `${d.produto}: produto que não está no pedido`;
      case 'QTD_ACIMA':
        return `${d.produto}: quantidade ${num(d.nota)} acima do pedido (${num(d.pedido)})`;
      case 'PRECO_ACIMA':
        return `${d.produto}: preço ${brl(d.nota)} acima do pedido (${brl(d.pedido)})`;
      case 'FRETE_ACIMA':
        return `Frete ${brl(d.nota)} acima do pedido (${brl(d.pedido)})`;
      default:
        return String(d?.tipo || 'Divergência');
    }
  });
}
