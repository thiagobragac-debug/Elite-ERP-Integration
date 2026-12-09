/**
 * Shared types for AccountsPayable module
 */

export interface Account {
  id: string;
  tenant_id?: string;
  descricao: string;
  valor_total: number;
  data_vencimento: string;
  categoria_id?: string | null;
  categoria?: string;
  fornecedor_id?: string | null;
  parceiro?: string;
  metodo_pagamento?: string;
  /** destino do gasto (bovinocultura, lavoura, frota...), herdado da nota de compra */
  centro_custo?: string | null;
  /** gravado: PENDENTE | PAGO | CANCELADO. "Atrasado" é calculado pelo vencimento. */
  status: 'PENDENTE' | 'PAGO' | 'CANCELADO';
  data_pagamento?: string | null;
  data_emissao?: string | null;
  documento?: string | null;
  conta_bancaria_id?: string | null;
  valor_baixado?: number | null;
  /** valor cheio do título e o que já foi baixado/compensado (valor_total é o saldo enquanto pendente) */
  valor_original?: number | null;
  valor_pago?: number | null;
  juros_multa?: number | null;
  desconto?: number | null;
  nota_entrada_id?: string | null;
  compra_id?: string | null;
  parceiros?: {
    nome: string;
  };
}

export interface FilterValues {
  status: string;
  minAmount: number;
  maxAmount: number;
  dateStart: string;
  dateEnd: string;
}

export interface HistoryItem {
  id: string;
  date: string;
  title: string;
  subtitle: string;
  value?: string;
  status?: 'success' | 'warning' | 'info';
  userName?: string;
  userAvatar?: string;
}

export type TabType = 'TODAS' | 'PENDENTE' | 'PAGO';
