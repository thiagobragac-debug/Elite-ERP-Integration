export type ReportStat = {
  id?: string;
  label: string;
  value: string | number;
  change: string;
  trend: 'up' | 'down' | 'neutral';
  color?: string;
  progress?: number;
  periodLabel?: string;
  /** Histórico do próprio indicador; null = mês sem base para o cálculo. */
  sparkline?: { value: number | null; label?: string }[];
  /** O número tem filtro ou regra que o histórico não acompanha: o cartão fica sem barras. */
  semHistorico?: boolean;
  icon?: any;
};

export type ColunaRelatorio = {
  header: string;
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  accessor: string | ((linha: any) => any);
  align?: 'left' | 'center' | 'right';
  /** REL-02: soma no fim do PDF, sobre todas as linhas do relatório. */
  soma?: {
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    de: (linha: any) => number | null | undefined;
    como: (total: number) => string;
  };
};

export type ReportData = {
  data: any[];
  stats: ReportStat[];
  columns: any[];
  totalCount?: number;
  healthScore?: number;
  /**
   * Dados auxiliares do handler (ex.: contagem por aba) que não cabem em data/stats.
   * `periodo`: texto do período que o relatório de fato usou, quando não é o escolhido (ex.: "Posição em 30/11/2026").
   * `avisos`: o que ficou de fora ou não bateu; aparece na tela e no PDF.
   */
  meta?: Record<string, any>;
  loading?: boolean;
  error?: string | null;
};

export type ReportHandler = (
  tenantId: string,
  fazendaId?: string,
  page?: number,
  pageSize?: number,
  filters?: any
) => Promise<Partial<ReportData> & { totalCount?: number }>;
