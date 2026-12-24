/** Peças comuns dos relatórios que somam o conjunto inteiro (REL-05). */
import type { ColunaRelatorio, ReportData, ReportStat } from '../../types/reports';

export const br = (d: unknown) =>
  d ? String(d).slice(0, 10).split('-').reverse().join('/') : '---';

export const num = (v: unknown, casas = 0, fixas = 0): string =>
  v === null || v === undefined || !Number.isFinite(Number(v))
    ? '---'
    : Number(v).toLocaleString('pt-BR', {
        minimumFractionDigits: fixas,
        maximumFractionDigits: casas,
      });

export const kg = (v: unknown, casas = 0) => (Number(v) > 0 ? `${num(v, casas)} kg` : '---');
export const gmd = (v: number | null) => (v === null ? '---' : `${num(v, 3, 3)} kg/dia`);
export const reais = (v: unknown) => (v === null || v === undefined ? '---' : `R$ ${num(v, 2, 2)}`);

const ISO = /^\d{4}-\d{2}-\d{2}$/;
export const dataDoFiltro = (v: unknown): string | null =>
  ISO.test(String(v ?? '').slice(0, 10)) ? String(v).slice(0, 10) : null;

/** Busca digitada: sem acento e sem diferenciar maiúscula. */
export const semAcento = (s: unknown) =>
  String(s ?? '')
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .trim();

export const cartao = (label: string, value: string, subtitle: string): ReportStat =>
  ({
    id: label,
    label,
    subtitle,
    value,
    change: subtitle,
    trend: 'neutral',
    color: '#10b981',
    sparkline: [],
  }) as ReportStat;

export const somaDe = <T>(linhas: T[], de: (l: T) => unknown): number =>
  linhas.reduce((t, l) => t + (Number(de(l)) || 0), 0);

/** Recorta a página de um conjunto que já foi todo lido. */
export const paginado = (
  linhas: Record<string, unknown>[],
  page: number,
  pageSize: number,
  resto: { columns: ColunaRelatorio[]; stats: ReportStat[]; meta?: Record<string, unknown> }
): Partial<ReportData> => ({
  ...resto,
  data: linhas
    .slice((page - 1) * pageSize, page * pageSize)
    .map((l, i) => ({ id: `${(page - 1) * pageSize + i}`, ...l })),
  totalCount: linhas.length,
});

/** Uma consulta secundária do relatório: se `falhou`, os `cartoes` que dependem dela ficam sem valor. */
interface Parte {
  falhou: unknown;
  oQue: string;
  cartoes?: string[];
}

/** Falha de consulta secundária nunca vira zero: o cartão fica sem valor e o relatório diz o que faltou. */
export function comFalhas<T extends Partial<ReportData>>(relatorio: T, partes: Parte[]): T {
  const falhas = partes.filter((p) => p.falhou);
  if (falhas.length === 0) {
    return relatorio;
  }
  const sem = new Set(falhas.flatMap((p) => p.cartoes ?? []));
  return {
    ...relatorio,
    stats: relatorio.stats?.map((s) =>
      sem.has(s.label)
        ? {
            ...s,
            value: '---',
            change: 'Não foi possível carregar',
            trend: 'neutral',
            progress: 0,
            sparkline: [],
          }
        : s
    ),
    meta: {
      ...relatorio.meta,
      avisos: [
        ...(relatorio.meta?.avisos ?? []),
        ...falhas.map((p) => `Não foi possível carregar ${p.oQue}. Atualize antes de usar.`),
      ],
    },
  };
}

export const semParametros = (p: { lidos: boolean }): Parte => ({
  falhou: !p.lidos,
  oQue: 'os parâmetros da fazenda (valem os padrões do sistema)',
});
