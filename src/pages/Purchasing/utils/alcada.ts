/**
 * Mensagens da alçada de compras (PCT-06). O servidor decide e recusa com um código no começo
 * ("ALCADA:", "PEDIDO_TRAVADO:", "NOTA_SEM_PEDIDO:", "SOLICITACAO_NAO_APROVADA:"); aqui o código sai e
 * fica o texto que diz o que fazer.
 */
export const traduzErroAlcada = (mensagem: string): string => {
  const texto = String(mensagem || '');
  if (/ALCADA:/.test(texto)) {
    return 'A situação do pedido é definida pela Central de Aprovações e pelas notas de entrada. Para desistir da compra, cancele o pedido.';
  }
  if (/PEDIDO_TRAVADO:/.test(texto)) {
    return 'Pedido já recebido ou cancelado não pode ser alterado. Faça um pedido novo.';
  }
  if (/SOLICITACAO_NAO_APROVADA:/.test(texto)) {
    return 'A solicitação ainda não foi aprovada na triagem. Peça a quem aprova compras para liberá-la antes da cotação.';
  }
  return texto.replace(/^[A-Z_]{5,}:\s*/, '');
};

/** Resultado da gravação do pedido: o servidor devolve a situação; "aguardando" = foi para a Central. */
export const pedidoFoiParaAprovacao = (status: string | null | undefined): boolean =>
  status === 'pending_approval';
