import { useMemo } from 'react';
import { useQuery } from '@tanstack/react-query';
import { useFarmFilter } from './useFarmFilter';
import { isValidUUID } from '../utils/validation';
import type { ReportData, ReportStat } from '../types/reports';
import { handlers, LEEM_TUDO, SEGUEM_CRIACAO } from './report-handlers';
import { withTimeoutResilience, getGenericMockData } from '../utils/resilience';

import { paginarExportacao } from './report-handlers/paginarExportacao';
import { cartoesFixos } from '../components/Cards/cartaoSemDados';
import {
  cartoesDoRelatorio,
  comHistorico,
  useHistoricoIndicadores,
} from './useHistoricoIndicadores';

/** Linhas por arquivo exportado: acima disso o navegador trava ao montar o arquivo. */
export const LIMITE_EXPORTACAO = 10000;

/** Aviso único para os dois caminhos de exportação (lista e visualizador). */
export const avisoExportacaoCortada = `O arquivo traz só as primeiras ${LIMITE_EXPORTACAO.toLocaleString('pt-BR')} linhas. Reduza o período ou escolha uma fazenda para exportar tudo.`;

const MEDIA = /peso médio|média|gmd|cobertura|custo|diária|desfrute|mortalidade/i;

/** Com todas as criações juntas só contagem e soma têm sentido: média de boi com ovelha não é peso de ninguém. */
export const semMedias = (stats: ReportStat[]): ReportStat[] =>
  stats.map((s) =>
    MEDIA.test(s.label)
      ? {
          ...s,
          value: '---',
          change: 'Escolha uma criação',
          subtitle: 'Escolha uma criação',
          progress: undefined,
        }
      : s
  );

export const fetchReportDataById = async (
  reportId: string,
  tenantId: string,
  fazendaId?: string,
  page = 1,
  pageSize = 20,
  filters: Record<string, unknown> = {}
): Promise<ReportData> => {
  if (!isValidUUID(tenantId)) {
    console.error('[fetchReportDataById] Invalid tenantId:', tenantId);
    return { data: [], stats: [], columns: [], totalCount: 0 };
  }

  const handler = handlers[reportId];

  if (!handler) {
    console.warn(`[fetchReportDataById] Report ID ${reportId} not found in registry.`);
    return { data: [], stats: [], columns: [], totalCount: 0, error: 'Relatório não encontrado.' };
  }

  const fetchPromise = (async (): Promise<ReportData> => {
    const result = await handler(tenantId, fazendaId, page, pageSize, filters);
    return {
      data: result.data || [],
      // especieId vazio = a pessoa pediu todas as criações juntas
      stats: filters.especieId === '' ? semMedias(result.stats || []) : result.stats || [],
      columns: result.columns || [],
      totalCount: result.totalCount || result.data?.length || 0,
      meta: result.meta,
      error: result.error,
    };
  })();

  // Cada consulta já tem limite no servidor; aqui é o tempo total, maior para quem soma o rebanho inteiro
  return await withTimeoutResilience(
    fetchPromise,
    { ...getGenericMockData(reportId), totalCount: 0 },
    LEEM_TUDO.has(reportId) ? 45000 : 10000
  );
};

/** Todas as linhas do relatório, página a página, para exportar/imprimir (FRO-18). */
export const fetchReportForExport = async (
  reportId: string,
  tenantId: string,
  fazendaId: string | undefined,
  filters: Record<string, unknown>,
  limite = LIMITE_EXPORTACAO
): Promise<ReportData & { truncado?: boolean }> => {
  if (LEEM_TUDO.has(reportId)) {
    const r = await fetchReportDataById(reportId, tenantId, fazendaId, 1, limite, filters);
    return { ...r, truncado: (r.totalCount ?? 0) > r.data.length };
  }
  return paginarExportacao(
    (page, pageSize) => fetchReportDataById(reportId, tenantId, fazendaId, page, pageSize, filters),
    limite
  );
};

interface UseReportOptions {
  page?: number;
  pageSize?: number;
  filters?: Record<string, unknown>;
  /** false em quem não desenha as barras (visualizador de relatórios): o histórico nem é consultado. */
  barras?: boolean;
}

interface UseReportDataReturn {
  data: Array<Record<string, unknown>>;
  stats: Array<Record<string, unknown>>;
  columns: Array<Record<string, unknown>>;
  totalCount: number;
  meta: Record<string, any>;
  healthScore: number;
  loading: boolean;
  error: string | null;
  refresh: () => void;
}

export const useReportData = (
  reportId: string | null,
  options: UseReportOptions | number = 1,
  pageSizeParam = 20
): UseReportDataReturn => {
  const { activeTenantId, activeFarmId, especieId } = useFarmFilter();

  const isObjectOptions = typeof options === 'object' && options !== null;
  const page = isObjectOptions ? (options as UseReportOptions).page || 1 : (options as number);
  const pageSize = isObjectOptions ? (options as UseReportOptions).pageSize || 20 : pageSizeParam;
  const daTela = isObjectOptions ? (options as UseReportOptions).filters || {} : {};
  // As telas do Rebanho seguem a criação aberta sem precisar pedir; quem manda `especieId` decide por si.
  const filters =
    especieId && reportId && SEGUEM_CRIACAO.has(reportId) && !('especieId' in daTela)
      ? { ...daTela, especieId }
      : daTela;

  const { data, isLoading, error, refetch } = useQuery({
    queryKey: [
      'report',
      reportId,
      activeTenantId,
      activeFarmId,
      page,
      pageSize,
      JSON.stringify(filters),
    ],
    queryFn: async () => {
      if (!reportId || !activeTenantId) {
        return { data: [], stats: [], columns: [], totalCount: 0 };
      }
      const result = await fetchReportDataById(
        reportId,
        activeTenantId,
        activeFarmId || undefined,
        page,
        pageSize,
        filters
      );
      return result;
    },
    enabled: !!reportId && !!activeTenantId,
    // Falha por tempo não fica guardada: ao reabrir a tela a consulta é refeita
    staleTime: (q) => (q.state.data?.error ? 0 : 5 * 60 * 1000),
  });

  const falhou = !!error || !!data?.error;
  // Os 4 cartões da tela ficam no lugar mesmo sem dados ou com a consulta falhando
  const doRelatorio = data?.stats;
  const comBarras = !isObjectOptions || (options as UseReportOptions).barras !== false;
  const cartoes = cartoesDoRelatorio(reportId);
  // só depois da lista: o histórico não disputa o banco com a abertura da tela
  const historico = useHistoricoIndicadores(cartoes, comBarras && !isLoading && !falhou);
  const stats = useMemo(
    () =>
      isLoading
        ? []
        : comHistorico(cartoesFixos(reportId, doRelatorio, falhou), cartoes, historico),
    [isLoading, reportId, doRelatorio, falhou, cartoes, historico]
  );

  return {
    data: data?.data || [],
    stats,
    columns: data?.columns || [],
    totalCount: data?.totalCount || 0,
    meta: (data as any)?.meta || {},
    healthScore: (data as any)?.healthScore || 0,
    loading: isLoading,
    // Também expõe o erro "amigável" devolvido pela camada de resiliência (timeout)
    error: error ? (error as any).message : ((data as any)?.error ?? null),
    refresh: refetch,
  };
};
