/** Traduz as mensagens técnicas do razão de estoque para algo que o usuário entenda. */
export function traduzErroEstoque(mensagem?: string): string {
  const m = mensagem || 'Erro desconhecido';
  const saldo =
    /NEGATIVE_STOCK_PREVENTION:.*?Saldo atual: ([\d.,-]+).*?Quantidade solicitada: ([\d.,-]+)/.exec(
      m
    );
  if (saldo) {
    return `estoque insuficiente neste depósito (saldo ${saldo[1]}, solicitado ${saldo[2]}).`;
  }
  if (m.includes('NEGATIVE_STOCK_PREVENTION')) {
    return 'estoque insuficiente neste depósito.';
  }
  const regra = /REGRA_DEPOSITO_(?:CATEGORIA|CAPACIDADE): (.*)$/s.exec(m);
  if (regra) {
    return regra[1].trim();
  }
  if (m.includes('DEPOSITO_OBRIGATORIO')) {
    return 'informe o depósito da movimentação.';
  }
  if (m.includes('DATA_FUTURA')) {
    return 'a data da entrada está no futuro. Use a data em que o produto chegou.';
  }
  if (m.includes('TIPO_INVALIDO')) {
    return 'tipo de movimentação inválido.';
  }
  if (m.includes('PERIOD_CLOSED') || m.includes('AUTO_LOCKED')) {
    return 'o período contábil dessa data está fechado.';
  }
  return m;
}
