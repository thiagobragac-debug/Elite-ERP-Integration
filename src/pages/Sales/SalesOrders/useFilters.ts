/**
 * Hook for managing filters and search state
 */

import { useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { usePersistentState } from '../../../hooks/usePersistentState';
import type { SalesFilterValues, SalesOrderStatus, SalesTabType } from './types';

/** Situações que cada aba traz do servidor. */
export const situacoesDaAba = (aba: SalesTabType): SalesOrderStatus[] =>
  aba === 'CLOSED' ? ['delivered'] : ['pending', 'canceled'];

export function useFilters() {
  const [searchParams, setSearchParams] = useSearchParams();
  const activeTab = (searchParams.get('tab') as SalesTabType) || 'OPEN';

  const [searchTerm, setSearchTerm] = useState('');
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'SalesOrders_showAdvancedFilters',
    false
  );

  const [filterValues, gravarFiltros] = useState<SalesFilterValues>({
    status: 'all',
    dateStart: '',
    dateEnd: '',
  });

  const irParaAba = (tab: SalesTabType) => {
    setSearchParams(
      (prev) => {
        const n = new URLSearchParams(prev);
        n.set('tab', tab);
        return n;
      },
      { replace: true }
    );
  };

  const contradiz = (tab: SalesTabType, status: string) =>
    status !== 'all' && !situacoesDaAba(tab).includes(status as SalesOrderStatus);

  // A situação do filtro e a aba andam juntas: "Entregues" na aba dos pendentes dava lista vazia.
  const setFilterValues = (valores: SalesFilterValues) => {
    gravarFiltros(valores);
    if (contradiz(activeTab, valores.status)) {
      irParaAba(valores.status === 'delivered' ? 'CLOSED' : 'OPEN');
    }
  };
  const handleTabChange = (tab: SalesTabType) => {
    if (contradiz(tab, filterValues.status)) {
      gravarFiltros((v) => ({ ...v, status: 'all' }));
    }
    irParaAba(tab);
  };

  return {
    activeTab,
    searchTerm,
    setSearchTerm,
    showAdvancedFilters,
    setShowAdvancedFilters,
    filterValues,
    setFilterValues,
    handleTabChange,
  };
}
