/**
 * Shared types for SalesOrders module
 *
 * pedidos_venda guarda o cabeçalho (número, cliente, data, status, valor, logística, pagamento,
 * comissão) e pedidos_venda_itens guarda os itens (produto, quantidade, preço, desconto).
 */

export type SalesOrderStatus = 'pending' | 'delivered' | 'canceled';

export interface SalesOrder {
  id: string;
  tenant_id?: string;
  fazenda_id?: string;
  numero_pedido: string;
  cliente_id: string;
  produto_id?: string | null;
  quantidade: number | null;
  unidade: string | null;
  valor_total: number;
  data_pedido: string;
  status: SalesOrderStatus;
  created_at?: string;
  transportadora?: string | null;
  placa_veiculo?: string | null;
  numero_gta?: string | null;
  forma_pagamento?: string | null;
  contrato_id?: string | null;
  comissao_percentual?: number | null;
  comissionado_id?: string | null;
  comissao_base?: 'BRUTO' | 'LIQUIDO' | null;
  comissao_modo?: 'NA_EMISSAO' | 'PROPORCIONAL' | null;
  observacoes?: string | null;
  data_entrega_prevista?: string | null;
  // Calculados na consulta
  parceiros?: {
    nome: string;
  };
  produto_nome?: string;
  itens_count?: number;
}

export interface SalesOrderItemInput {
  produto_id: string;
  nome: string;
  unidade: string;
  quantidade: number;
  preco_unitario: number;
  desconto: number;
}

export interface SalesOrderFormData {
  orderNumber: string;
  clientId: string;
  date: string;
  status: SalesOrderStatus;
  items: SalesOrderItemInput[];
  transportadora: string;
  placa_veiculo: string;
  numero_gta: string;
  forma_pagamento: string;
  contrato_id: string;
  comissao: number;
  comissionado_id?: string;
  comissao_base?: 'BRUTO' | 'LIQUIDO';
  comissao_modo?: 'NA_EMISSAO' | 'PROPORCIONAL';
  data_entrega_prevista: string;
  observacoes: string;
}

export interface SalesFilterValues {
  status: string;
  dateStart: string;
  dateEnd: string;
}

export interface SparklineData {
  /** null = mês sem base para o cálculo */
  value: number | null;
  label: string;
}

export interface RecordWithDate {
  [key: string]: any;
}

export interface HistoryItem {
  id: string;
  date: string;
  title: string;
  subtitle: string;
  entity_type?: string;
  entity_id?: string;
  action?: string;
  user_id?: string;
  created_at?: string;
  value?: string;
  status?: 'success' | 'warning' | 'info';
  userName?: string;
  userAvatar?: string;
}

export type SalesTabType = 'OPEN' | 'CLOSED';

export interface SalesStats {
  label: string;
  value: string | number;
  icon: any;
  color: string;
  progress: number;
  change: string;
  periodLabel: string;
  sparkline: SparklineData[];
  trend?: 'up' | 'down' | 'neutral';
}
