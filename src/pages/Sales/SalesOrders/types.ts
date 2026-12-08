/**
 * Shared types for SalesOrders module
 *
 * `pedidos_venda` guarda hoje: número, cliente, UM produto (id, quantidade, unidade), valor total,
 * data e status. Itens múltiplos, logística (GTA, transportadora) e comissão ainda não têm
 * colunas/tabelas: não são coletados nem exibidos aqui para não prometer o que não é gravado.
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
  // Calculados na consulta
  parceiros?: {
    nome: string;
  };
  produto_nome?: string;
}

export interface SalesOrderFormData {
  orderNumber: string;
  clientId: string;
  productId: string;
  quantity: number;
  unit: string;
  unitPrice: number;
  totalValue: number;
  date: string;
  status: SalesOrderStatus;
}

export interface SalesFilterValues {
  status: string;
  dateStart: string;
  dateEnd: string;
}

export interface SparklineData {
  value: number;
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
