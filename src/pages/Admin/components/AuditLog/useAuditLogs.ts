/**
 * Hook for fetching and managing audit log data
 * Requirements: 6.1, 6.2, 6.3, 6.4, 6.5
 */

import {
  fetchReportDataById,
  LIMITE_EXPORTACAO,
  useReportData,
} from '../../../../hooks/useReportData';
import { paginarExportacao } from '../../../../hooks/report-handlers/paginarExportacao';
import type { UseAuditLogsOptions, UseAuditLogsResult, LogEntry, AuditStats } from './types';

/**
 * Todos os registros do filtro, para exportar. Páginas de 200: cada uma resolve os brincos das pesagens
 * numa consulta por lista de códigos, que não cabe no endereço com 1.000 de uma vez.
 */
export const buscarAuditoriaCompleta = (
  tenantId: string,
  filters: UseAuditLogsOptions['filters']
) =>
  paginarExportacao(
    (page, pageSize) =>
      fetchReportDataById(
        'audit-logs',
        tenantId,
        undefined,
        page,
        pageSize,
        filters as unknown as Record<string, unknown>
      ),
    LIMITE_EXPORTACAO,
    200
  );

export function useAuditLogs(options: UseAuditLogsOptions): UseAuditLogsResult {
  const { page, pageSize, filters } = options;

  const {
    data: logs,
    stats,
    totalCount,
    loading,
    error,
  } = useReportData('audit-logs', {
    page,
    pageSize,
    filters: filters as unknown as Record<string, unknown>,
  });

  return {
    logs: (logs || []) as unknown as LogEntry[],
    stats: (stats || []) as unknown as AuditStats[],
    totalCount: totalCount || 0,
    loading,
    error: error ? (typeof error === 'string' ? new Error(error) : (error as Error)) : null,
  };
}
