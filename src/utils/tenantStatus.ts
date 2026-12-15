/**
 * Status do cliente (`tenants.status`) — SAAS-06.
 * O banco só aceita estes quatro valores, em minúsculas. O gatilho `tenants_normaliza_status` traduz os antigos
 * ('Ativo', 'Trial', 'Suspenso', 'Bloqueio Parcial'); aqui a tela faz o mesmo para nunca comparar texto solto.
 */
export type StatusCliente = 'ativo' | 'somente_leitura' | 'suspenso' | 'cancelado';

export const STATUS_CLIENTE_ROTULO: Record<StatusCliente, string> = {
  ativo: 'Ativo',
  somente_leitura: 'Somente consulta',
  suspenso: 'Suspenso',
  cancelado: 'Cancelado',
};

export function normalizarStatusCliente(status: unknown): StatusCliente {
  switch (
    String(status ?? '')
      .trim()
      .toLowerCase()
  ) {
    case 'somente_leitura':
    case 'bloqueio parcial':
      return 'somente_leitura';
    case 'suspenso':
    case 'bloqueado':
      return 'suspenso';
    case 'cancelado':
      return 'cancelado';
    default:
      return 'ativo';
  }
}

/** Cliente que não pode lançar nada (o servidor recusa a escrita), mas ainda consulta. */
export function clienteSoConsulta(status: unknown): boolean {
  const s = normalizarStatusCliente(status);
  return s === 'somente_leitura' || s === 'cancelado';
}
