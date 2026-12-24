/**
 * OrdersTable Component - Table view for sales orders
 */

import React from 'react';
import { History, Edit3, Trash2, Calendar, FileText } from 'lucide-react';
import { ModernTable } from '../../../components/DataTable/ModernTable';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import type { SalesOrder } from './types';
import { formatDateBR } from '../../../utils/date';

interface OrdersTableProps {
  orders: SalesOrder[];
  loading: boolean;
  onViewHistory: (order: SalesOrder) => void;
  onEdit: (order: SalesOrder) => void;
  onDelete: (id: string) => void;
  onCreateNew: () => void;
  podeEscrever?: boolean;
  podeExcluir?: boolean;
}

export const OrdersTable: React.FC<OrdersTableProps> = ({
  orders,
  loading,
  onViewHistory,
  onEdit,
  onDelete,
  onCreateNew,
  podeEscrever = true,
  podeExcluir = true,
}) => {
  const columns = [
    {
      header: 'Pedido',
      accessor: (item: SalesOrder) => (
        <div
          className="table-cell-title text-left"
          style={{ display: 'flex', flexDirection: 'column', gap: '2px' }}
        >
          <span className="main-text" style={{ fontWeight: 800, color: 'hsl(var(--text-main))' }}>
            {item.numero_pedido || `#${item.id?.slice(0, 8).toUpperCase()}`}
          </span>
          <span className="sub-meta" style={{ fontSize: '9px', color: '#94a3b8', fontWeight: 700 }}>
            ID {item.id?.slice(0, 8).toUpperCase()}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Cliente',
      accessor: (item: SalesOrder) => (
        <span className="main-text" style={{ fontWeight: 700, color: 'hsl(var(--text-main))' }}>
          {item.parceiros?.nome || 'Não informado'}
        </span>
      ),
      align: 'left' as const,
    },
    {
      header: 'Data do Pedido',
      accessor: (item: SalesOrder) => (
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            gap: '4px',
            fontSize: '12px',
            color: 'hsl(var(--text-muted))',
            fontWeight: 600,
          }}
        >
          <Calendar size={13} color="#94a3b8" />
          <span>{formatDateBR(item.data_pedido)}</span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Produto / Quantidade',
      accessor: (item: SalesOrder) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px' }}>
          <span style={{ fontWeight: 600, color: 'hsl(var(--text-main))', fontSize: '12px' }}>
            {item.produto_nome || '—'}
          </span>
          <span style={{ fontSize: '10px', color: '#64748b', fontWeight: 700 }}>
            {item.quantidade
              ? `${Number(item.quantidade).toLocaleString('pt-BR')} ${item.unidade || ''}`.trim()
              : (item.itens_count ?? 0) > 1
                ? 'Vários itens'
                : 'Quantidade não informada'}
            {item.numero_gta ? ` • GTA ${item.numero_gta}` : ''}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Valor',
      accessor: (item: SalesOrder) => (
        <span
          className="main-text"
          style={{ fontWeight: 800, color: 'hsl(var(--text-main))', fontSize: '13px' }}
        >
          {Number(item.valor_total).toLocaleString('pt-BR', {
            style: 'currency',
            currency: 'BRL',
          })}
        </span>
      ),
      align: 'right' as const,
    },
    {
      header: 'Situação',
      accessor: (item: SalesOrder) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span
            className={`status-pill ${item.status === 'delivered' ? 'active' : item.status === 'pending' ? 'warning' : 'info'}`}
          >
            {item.status === 'delivered'
              ? 'Entregue'
              : item.status === 'pending'
                ? 'Pendente'
                : 'Cancelado'}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
  ];

  return (
    <ModernTable
      emptyState={
        <EmptyState
          title="Nenhum pedido de venda"
          description="Nenhum pedido registrado para esta unidade. Inicie criando um novo pedido de venda."
          actionLabel="Novo Pedido"
          onAction={onCreateNew}
          icon={FileText}
        />
      }
      data={orders}
      columns={columns}
      loading={loading}
      hideHeader={true}
      actions={(item) => (
        <div className="modern-actions">
          <button className="action-dot info" onClick={() => onViewHistory(item)} title="Histórico">
            <History size={18} />
          </button>
          {podeEscrever && (
            <button className="action-dot edit" onClick={() => onEdit(item)} title="Editar">
              <Edit3 size={18} />
            </button>
          )}
          {podeExcluir && (
            <button className="action-dot delete" onClick={() => onDelete(item.id)} title="Excluir">
              <Trash2 size={18} />
            </button>
          )}
        </div>
      )}
    />
  );
};
