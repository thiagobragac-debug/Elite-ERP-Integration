/**
 * Accounts Payable Table Component
 * Displays the list of accounts with actions
 */

import React from 'react';
import { useNavigate } from 'react-router-dom';
import {
  Check,
  FileText,
  Edit3,
  Trash2,
  Ban,
  Building2,
  CreditCard,
  Undo2,
  Paperclip,
  Layers,
  Link2,
  CalendarClock,
} from 'lucide-react';
import { ModernTable } from '../../../components/DataTable/ModernTable';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import { formatDateBR } from '../../../utils/date';
import {
  estaBaixado,
  estaEmAberto,
  temBaixaParcial,
  diasParaVencer,
  origemDoTitulo,
  temOrigem,
  rotaDaOrigem,
} from '../titulos';
import type { Account } from './types';

interface AccountsTableProps {
  bills: Account[];
  loading: boolean;
  totalCount: number;
  currentPage: number;
  onPageChange: (page: number) => void;
  itemsPerPage: number;
  selectedItems: (string | number)[];
  onSelectionChange: (ids: (string | number)[]) => void;
  onMarkAsPaid: (id: string) => void;
  onReverse: (bill: Account) => void;
  onAttach: (bill: Account) => void;
  onSplit: (bill: Account) => void;
  onPostpone?: (bill: Account) => void;
  /** perfil sem permissão de escrita no Financeiro: só consulta, dossiê e anexos (leitura) */
  readOnly?: boolean;
  onViewDetails: (bill: Account) => void;
  onEdit: (bill: Account) => void;
  onDelete: (id: string) => void;
  onCancelTitulo?: (id: string) => void;
  onCreateNew: () => void;
  /** Falha de carga: mostra o erro no lugar de "nenhuma conta" (que levava a relançar títulos). */
  error?: string | null;
  onRetry?: () => void;
}

export const AccountsTable: React.FC<AccountsTableProps> = ({
  bills,
  loading,
  totalCount,
  currentPage,
  onPageChange,
  itemsPerPage,
  selectedItems,
  onSelectionChange,
  onMarkAsPaid,
  onReverse,
  onAttach,
  onSplit,
  onPostpone,
  readOnly = false,
  onViewDetails,
  onEdit,
  onDelete,
  onCancelTitulo,
  onCreateNew,
  error,
  onRetry,
}) => {
  const navigate = useNavigate();
  const columns = [
    {
      header: 'Vencimento',
      accessor: (item: Account) => {
        // Coluna DATE ('YYYY-MM-DD') lida como data local: `new Date('2027-01-06')` é UTC e
        // aparecia um dia antes (e deslocava o "dias restantes").
        const dueDate = new Date(`${String(item.data_vencimento).slice(0, 10)}T00:00:00`);
        const today = new Date();
        today.setHours(0, 0, 0, 0);
        const diffTime = dueDate.getTime() - today.getTime();
        const diffDays = Math.ceil(diffTime / (1000 * 60 * 60 * 24));
        const isOverdue = diffDays < 0 && estaEmAberto(item.status);

        return (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
            <span
              style={{
                color: isOverdue ? '#e11d48' : 'hsl(var(--text-main))',
                fontWeight: 800,
                fontSize: '12px',
              }}
            >
              {dueDate.toLocaleDateString('pt-BR')}
            </span>
            {estaEmAberto(item.status) && (
              <span
                className={`status-pill ${diffDays <= 0 ? 'danger' : 'info'}`}
                style={{ fontSize: '9px', padding: '2px 4px', width: 'fit-content' }}
              >
                {diffDays === 0
                  ? 'HOJE'
                  : diffDays < 0
                    ? `${Math.abs(diffDays)}d ATRASO`
                    : `${diffDays}d REST`}
              </span>
            )}
          </div>
        );
      },
      align: 'left' as const,
    },
    {
      header: 'Identificação Título',
      accessor: (item: Account) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span className="main-text" style={{ fontWeight: 700, color: 'hsl(var(--text-main))' }}>
            {item.descricao || 'Sem descrição'}
          </span>
          <span
            className="sub-meta"
            style={{
              color: '#94a3b8',
              fontSize: '9px',
              fontWeight: 700,
            }}
          >
            DOC: {(item as any).documento || item.id?.slice(0, 8).toUpperCase() || 'N/A'}
            {item.centro_custo ? ` · ${item.centro_custo}` : ''}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Parceiro / Credor',
      accessor: (item: Account) => (
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: '6px',
            color: 'hsl(var(--text-main))',
            fontWeight: 600,
            fontSize: '12px',
          }}
        >
          <Building2 size={14} color="#94a3b8" />
          <span>{item.parceiros?.nome || item.parceiro || 'Geral'}</span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Categoria & Método',
      accessor: (item: Account) => (
        <div
          style={{
            display: 'flex',
            flexDirection: 'column',
            gap: '2px',
            alignItems: 'center',
            justifyContent: 'center',
          }}
        >
          <span
            style={{
              fontSize: '12px',
              fontWeight: 600,
              color: 'hsl(var(--text-main))',
            }}
          >
            {item.categoria || 'Geral'}
          </span>
          <span
            className="sub-meta"
            style={{
              color: '#94a3b8',
              fontSize: '9px',
              fontWeight: 700,
            }}
          >
            {item.metodo_pagamento || 'Boleto'}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Valor Bruto BRL',
      accessor: (item: Account) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span
            style={{
              fontSize: '12px',
              fontWeight: 900,
              color: 'hsl(var(--text-main))',
              textAlign: 'center',
            }}
          >
            {Number(item.valor_total).toLocaleString('pt-BR', {
              style: 'currency',
              currency: 'BRL',
            })}
            {estaEmAberto(item.status) && Number(item.valor_pago || 0) > 0 && (
              <span
                style={{ display: 'block', fontSize: '10px', fontWeight: 600, color: '#64748b' }}
              >
                Parcial:{' '}
                {Number(item.valor_pago).toLocaleString('pt-BR', {
                  style: 'currency',
                  currency: 'BRL',
                })}{' '}
                de{' '}
                {Number(item.valor_original ?? item.valor_total).toLocaleString('pt-BR', {
                  style: 'currency',
                  currency: 'BRL',
                })}
              </span>
            )}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Situação',
      accessor: (item: Account) => {
        const baixado = estaBaixado(item.status);
        const dias = diasParaVencer(item.data_vencimento);
        const atrasado = !baixado && item.status !== 'CANCELADO' && dias !== null && dias < 0;
        const rotulo = baixado
          ? 'PAGO'
          : item.status === 'CANCELADO'
            ? 'CANCELADO'
            : atrasado
              ? 'ATRASADO'
              : 'EM ABERTO';
        return (
          <div style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', gap: 2 }}>
            <span className={`status-pill ${baixado ? 'active' : atrasado ? 'danger' : 'warning'}`}>
              {rotulo}
            </span>
            {baixado && item.data_pagamento && (
              <span style={{ fontSize: 9, color: '#94a3b8', fontWeight: 700 }}>
                em {formatDateBR(item.data_pagamento)}
              </span>
            )}
          </div>
        );
      },
      align: 'center' as const,
    },
  ];

  return (
    <ModernTable
      emptyState={
        error ? (
          <EmptyState
            title="Não foi possível carregar"
            description={error}
            actionLabel="Tentar de novo"
            onAction={onRetry}
            icon={CreditCard}
          />
        ) : (
          <EmptyState
            title="Nenhuma conta a pagar"
            description="Não há obrigações financeiras registradas para esta unidade. Registre uma nova conta para iniciar o controle de pagamentos."
            actionLabel="Nova Conta"
            onAction={onCreateNew}
            icon={CreditCard}
          />
        )
      }
      data={bills}
      columns={columns}
      loading={loading}
      hideHeader={true}
      totalCount={totalCount}
      currentPage={currentPage}
      onPageChange={onPageChange}
      itemsPerPage={itemsPerPage}
      selectable={!readOnly}
      isSelectable={(item) => estaEmAberto(item.status)}
      selectedItems={selectedItems}
      onSelectionChange={(ids) => {
        const selectableIds = bills.filter((b) => estaEmAberto(b.status)).map((b) => b.id);
        const onlySelectableSelected = ids.filter((id) => selectableIds.includes(id as string));
        onSelectionChange(onlySelectableSelected);
      }}
      actions={(item) => (
        <div className="modern-actions">
          {!readOnly && estaEmAberto(item.status) && (
            <button
              className="action-dot success"
              onClick={() => onMarkAsPaid(item.id)}
              title="Liquidar"
            >
              <Check size={18} />
            </button>
          )}
          {!readOnly && (estaBaixado(item.status) || temBaixaParcial(item)) && (
            <button
              className="action-dot edit"
              onClick={() => onReverse(item)}
              title={
                temBaixaParcial(item) ? 'Estornar o último pagamento parcial' : 'Estornar pagamento'
              }
            >
              <Undo2 size={18} />
            </button>
          )}
          <button className="action-dot info" onClick={() => onViewDetails(item)} title="Dossiê">
            <FileText size={18} />
          </button>
          <button className="action-dot info" onClick={() => onAttach(item)} title="Anexos">
            <Paperclip size={18} />
          </button>
          {!readOnly && item.status !== 'CANCELADO' && (
            <button
              className="action-dot info"
              onClick={() => onSplit(item)}
              title="Ratear entre lotes"
            >
              <Layers size={18} />
            </button>
          )}
          {!readOnly && estaEmAberto(item.status) && (
            <button className="action-dot edit" onClick={() => onEdit(item)} title="Editar">
              <Edit3 size={18} />
            </button>
          )}
          {!readOnly && onPostpone && estaEmAberto(item.status) && (
            <button
              className="action-dot edit"
              onClick={() => onPostpone(item)}
              title="Prorrogar vencimento"
              aria-label="Prorrogar vencimento"
            >
              <CalendarClock size={18} />
            </button>
          )}
          {!readOnly &&
            onCancelTitulo &&
            !estaBaixado(item.status) &&
            item.status !== 'CANCELADO' &&
            !temOrigem(item) && (
              <button
                className="action-dot delete"
                onClick={() => onCancelTitulo(item.id)}
                title="Cancelar com motivo"
                aria-label="Cancelar com motivo"
              >
                <Ban size={18} />
              </button>
            )}
          {!readOnly && !estaBaixado(item.status) && !temOrigem(item) && (
            <button className="action-dot delete" onClick={() => onDelete(item.id)} title="Excluir">
              <Trash2 size={18} />
            </button>
          )}
          {!readOnly && !estaBaixado(item.status) && temOrigem(item) && (
            <button
              className="action-dot info"
              disabled={!rotaDaOrigem(item)}
              onClick={() => {
                const rota = rotaDaOrigem(item);
                if (rota) {
                  navigate(rota);
                }
              }}
              title={`Abrir origem: ${origemDoTitulo(item)}. Exclua ou altere por lá.`}
              aria-label="Abrir a origem do título"
            >
              <Link2 size={18} />
            </button>
          )}
        </div>
      )}
    />
  );
};
