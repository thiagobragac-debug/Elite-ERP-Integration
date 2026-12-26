import React, { useState } from 'react';
import { Search, Download } from 'lucide-react';
import { Paginacao } from './Paginacao';
import './ModernTable.css';

interface Column<T> {
  header: string;
  accessor: keyof T | ((item: T) => React.ReactNode);
  width?: string;
  align?: 'left' | 'center' | 'right';
  /** Chave de ordenação no servidor: o cabeçalho vira clicável quando a tabela recebe onSort. */
  sortKey?: string;
}

interface ModernTableProps<T> {
  title?: string;
  data: T[];
  columns: Column<T>[];
  /** Só para abrir algo que não está nos botões da linha; sem ele, a linha aciona Dossiê/Detalhes ou Editar. */
  onRowClick?: (item: T) => void;
  onExport?: () => void;
  actions?: (item: T) => React.ReactNode;
  searchPlaceholder?: string;
  loading?: boolean;
  hideHeader?: boolean;
  selectable?: boolean;
  isSelectable?: (item: T) => boolean;
  selectedItems?: (string | number)[];
  onSelectionChange?: (selectedIds: (string | number)[]) => void;
  // Server-side pagination support
  totalCount?: number;
  currentPage?: number;
  onPageChange?: (page: number) => void;
  itemsPerPage?: number;
  onlyPagination?: boolean;
  /** Escolha de itens por página, no rodapé. */
  opcoesPorPagina?: React.ComponentProps<typeof Paginacao>['opcoes'];
  emptyState?: React.ReactNode;
  /** No celular, cada linha vira um cartão com "rótulo: valor" em vez de rolar a tabela de lado. */
  mobileCards?: boolean;
  sort?: { key: string; dir: 'asc' | 'desc' };
  onSort?: (key: string) => void;
}

import { EmptyState } from '../Feedback/EmptyState';
import { formatNumber } from '../../utils/format';
import { cliqueNaLinha } from '../../lib/cliqueNaLinha';

function ModernTableComponent<T extends { id: string | number }>({
  title: _title,
  data,
  columns,
  onRowClick,
  onExport,
  actions,
  searchPlaceholder = 'Buscar registros...',
  loading = false,
  hideHeader = true,
  selectable = false,
  isSelectable = () => true,
  selectedItems = [],
  onSelectionChange,
  totalCount,
  currentPage: externalPage,
  onPageChange,
  itemsPerPage = 10,
  onlyPagination = false,
  opcoesPorPagina,
  emptyState,
  mobileCards = true,
  sort,
  onSort,
}: ModernTableProps<T>) {
  const [searchTerm, setSearchTerm] = useState('');
  const [internalPage, setInternalPage] = useState(1);

  const currentPage = externalPage ?? internalPage;
  const setCurrentPage = onPageChange ?? setInternalPage;

  // Reset internal pagination when search term changes
  const resetKey = `${searchTerm}|${onPageChange ? 1 : 0}`;
  const [prevResetKey, setPrevResetKey] = useState(resetKey);
  if (prevResetKey !== resetKey) {
    setPrevResetKey(resetKey);
    if (!onPageChange) {
      setInternalPage(1);
    }
  }

  const safeData = Array.isArray(data) ? data : [];

  // Only filter client-side if we are NOT using server-side pagination
  const filteredData = React.useMemo(() => {
    if (onPageChange) {
      return safeData;
    }
    return safeData.filter((item) => {
      if (!item) {
        return false;
      }
      const lowerSearch = searchTerm.toLowerCase();
      return Object.values(item).some(
        (val) =>
          val !== null && val !== undefined && String(val).toLowerCase().includes(lowerSearch)
      );
    });
  }, [safeData, searchTerm, onPageChange]);

  const effectiveTotal = totalCount ?? filteredData.length;

  const paginatedData = onPageChange
    ? filteredData
    : filteredData.slice((currentPage - 1) * itemsPerPage, currentPage * itemsPerPage);

  const handleToggleAll = () => {
    if (!onSelectionChange) {
      return;
    }
    const selectableItems = paginatedData.filter((item) => isSelectable(item));
    if (selectedItems.length === selectableItems.length && selectableItems.length > 0) {
      onSelectionChange([]);
    } else {
      onSelectionChange(selectableItems.map((item) => item.id));
    }
  };

  const handleToggleRow = (id: string | number) => {
    if (!onSelectionChange) {
      return;
    }
    const newSelection = selectedItems.includes(id)
      ? selectedItems.filter((item) => item !== id)
      : [...selectedItems, id];
    onSelectionChange(newSelection);
  };

  const renderValue = (item: T, col: Column<T>) => {
    const rawValue =
      typeof col.accessor === 'function' ? col.accessor(item) : (item[col.accessor] as any);

    if (typeof rawValue === 'number') {
      return formatNumber(rawValue);
    }
    return rawValue;
  };

  const paginacao = (
    <Paginacao
      pagina={currentPage}
      total={effectiveTotal}
      porPagina={itemsPerPage}
      aoMudar={setCurrentPage}
      carregando={loading}
      solta={onlyPagination}
      opcoes={opcoesPorPagina}
    />
  );

  if (onlyPagination) {
    return paginacao;
  }

  return (
    <div className="modern-table-container animate-slide-up">
      {!hideHeader && (
        <div className="table-header-row">
          {/* com páginas no servidor a busca só veria a página aberta: quem usa a tabela oferece a sua */}
          {!onPageChange && (
            <div className="search-box">
              <Search size={20} />
              <input
                type="text"
                placeholder={searchPlaceholder}
                value={searchTerm}
                onChange={(e) => setSearchTerm(e.target.value)}
              />
            </div>
          )}
          <div className="table-actions">
            {onExport && (
              <button className="icon-btn-secondary" title="Exportar para Excel" onClick={onExport}>
                <Download size={20} />
              </button>
            )}
          </div>
        </div>
      )}

      <div className="table-wrapper">
        <table
          className={`modern-table${mobileCards ? ' mobile-cards' : ''}${loading ? ' carregando' : ''}`}
          aria-busy={loading}
          {...(onRowClick ? {} : cliqueNaLinha)}
        >
          <thead>
            <tr>
              {selectable && (
                <th style={{ width: '40px' }}>
                  <input
                    type="checkbox"
                    checked={
                      paginatedData.length > 0 && selectedItems.length === paginatedData.length
                    }
                    onChange={handleToggleAll}
                  />
                </th>
              )}
              {columns.map((col, idx) => (
                <th
                  key={idx}
                  className={`align-${col.align || 'left'}`}
                  style={{ width: col.width }}
                >
                  {col.sortKey && onSort ? (
                    <button
                      type="button"
                      onClick={() => onSort(col.sortKey as string)}
                      aria-label={`Ordenar por ${col.header}`}
                      style={{
                        background: 'none',
                        border: 0,
                        padding: 0,
                        font: 'inherit',
                        color: 'inherit',
                        cursor: 'pointer',
                      }}
                    >
                      {col.header}
                      {sort?.key === col.sortKey ? (sort.dir === 'asc' ? ' ▲' : ' ▼') : ''}
                    </button>
                  ) : (
                    col.header
                  )}
                </th>
              ))}
              {actions && (
                <th className="actions-th" style={{ width: '100px', textAlign: 'center' }}>
                  Ações
                </th>
              )}
            </tr>
          </thead>
          <tbody>
            {loading
              ? Array(itemsPerPage)
                  .fill(0)
                  .map((_, i) => (
                    <tr key={`skeleton-${i}`} className="skeleton-row">
                      {/* uma faixa só: colunas vazias têm outra largura e trocavam de lugar ao chegar os dados */}
                      <td colSpan={columns.length + (selectable ? 1 : 0) + (actions ? 1 : 0)}>
                        <div className="skeleton-line" />
                      </td>
                    </tr>
                  ))
              : paginatedData.map((item, _idx) => (
                  <tr
                    key={item.id}
                    onClick={() => onRowClick?.(item)}
                    className={`${onRowClick ? 'clickable' : ''} ${selectedItems.includes(item.id) ? 'selected' : ''}`}
                  >
                    {selectable && (
                      <td
                        onClick={(e) => {
                          e.stopPropagation();
                          if (isSelectable(item)) {
                            handleToggleRow(item.id);
                          }
                        }}
                      >
                        {isSelectable(item) ? (
                          <input
                            type="checkbox"
                            checked={selectedItems.includes(item.id)}
                            onChange={() => {}}
                          />
                        ) : (
                          <div style={{ width: '16px', height: '16px' }} />
                        )}
                      </td>
                    )}
                    {columns.map((col, j) => (
                      <td
                        key={j}
                        className={`align-${col.align || 'left'}`}
                        data-label={col.header}
                      >
                        {renderValue(item, col)}
                      </td>
                    ))}
                    {actions && (
                      <td className="actions-cell">
                        <div className="actions-wrapper" onClick={(e) => e.stopPropagation()}>
                          {actions(item)}
                        </div>
                      </td>
                    )}
                  </tr>
                ))}
          </tbody>
        </table>

        {!loading &&
          paginatedData.length === 0 &&
          (emptyState ? (
            emptyState
          ) : (
            <div style={{ padding: '40px 0' }}>
              <EmptyState
                icon={Search}
                title="Nenhum registro encontrado"
                description={
                  searchTerm
                    ? 'Tente ajustar seus filtros de busca para encontrar o que procura.'
                    : 'Ainda não há dados disponíveis para exibição.'
                }
              />
            </div>
          ))}
      </div>

      {paginacao}
    </div>
  );
}

export const ModernTable = React.memo(ModernTableComponent) as <T extends { id: string | number }>(
  props: ModernTableProps<T>
) => React.ReactElement;
