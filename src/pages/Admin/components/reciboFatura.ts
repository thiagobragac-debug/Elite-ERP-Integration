/** Regras do recibo de fatura da assinatura (SAAS-18): status em minúsculas do banco e número legível. */
export type SituacaoFatura = 'pago' | 'atrasado' | 'pendente';

export function situacaoDaFatura(status: unknown): SituacaoFatura {
  const s = String(status ?? '').toLowerCase();
  if (['pago', 'paid', 'received', 'confirmed'].includes(s)) {
    return 'pago';
  }
  if (['atrasado', 'overdue'].includes(s)) {
    return 'atrasado';
  }
  return 'pendente';
}

/** Número da fatura com 6 dígitos (nº sequencial da fatura); sem número, usa o começo do id. */
export function numeroDaFatura(invoice: { invoice_number?: unknown; id?: string }): string {
  const n = Number(invoice.invoice_number);
  if (Number.isFinite(n) && n > 0) {
    return String(Math.trunc(n)).padStart(6, '0');
  }
  return String(invoice.id ?? '').split('-')[0] || '—';
}
