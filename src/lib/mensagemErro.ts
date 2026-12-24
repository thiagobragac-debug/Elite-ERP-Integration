/** Texto do erro do servidor sem o código interno do começo ("CURRAL_COM_TRATO: este curral..."). */
export const mensagemErro = (err: unknown, vazio = 'erro desconhecido'): string =>
  String((err as { message?: string } | null)?.message || vazio).replace(/^[A-Z_]{5,}:\s*/, '');
