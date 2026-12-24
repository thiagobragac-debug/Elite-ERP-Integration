import { supabase } from '../../lib/supabase';
import type { ReportHandler } from '../../types/reports';
import { getTodayStr } from '../../utils/date';
import { montarDre, type LinhaDre, type LinhaServidorDre } from '../../utils/dre';
import { fmtBRL as fmt, withTimeout } from '../../utils/report-utils';
import { lerTudo } from '../../utils/supabasePaging';
import { avisoSemCustoOrigem } from '../../utils/valorImplantacao';

const pctTxt = (p: number | null) => (p === null ? '—' : `${p.toFixed(1).replace('.', ',')}%`);

/**
 * Relatório "DRE Gerencial (competência)", do começo do ano até hoje. Usa a mesma conta da tela
 * Financeiro > Resultado (DRE) (`financeiro_dre` no servidor), que tem período, caixa e colunas por mês.
 */
export const dreCompetencia: ReportHandler = async (
  tenantId,
  fazendaId,
  _page,
  _pageSize,
  filters = {}
) => {
  const columns = [
    {
      header: 'Linha',
      accessor: (r: LinhaDre) =>
        r.nivel === 'item'
          ? `   ${r.linha}`
          : r.nivel === 'info'
            ? `${r.linha} (não entra no resultado)`
            : r.linha,
    },
    { header: 'Valor', accessor: (r: LinhaDre) => fmt(r.valor), align: 'right' as const },
    {
      header: '% da receita líquida',
      accessor: (r: LinhaDre) => pctTxt(r.pct),
      align: 'right' as const,
    },
  ];
  if (!tenantId) {
    return { data: [], stats: [], columns, totalCount: 0 };
  }
  const iso = /^\d{4}-\d{2}-\d{2}$/;
  const fimPadrao = getTodayStr();
  const fim = iso.test(String(filters.dateEnd ?? '')) ? String(filters.dateEnd) : fimPadrao;
  const inicio = iso.test(String(filters.dateStart ?? ''))
    ? String(filters.dateStart)
    : `${fim.slice(0, 4)}-01-01`;
  const args = { p_inicio: inicio, p_fim: fim, p_fazenda: fazendaId || null };
  // uma linha por conta e por mês: período de vários anos passa de mil linhas
  const lerLinhas = (fn: 'financeiro_dre' | 'financeiro_dre_economico') =>
    withTimeout(
      lerTudo<LinhaServidorDre>(
        supabase.rpc(fn, args).order('mes').order('grupo').order('linha') as any
      )
    );
  const [{ data, error }, economico, origem] = await Promise.all([
    lerLinhas('financeiro_dre'),
    // Segunda fase (depreciação e rebanho) e conferência do custo: se falharem, o relatório sai e diz o que falta
    lerLinhas('financeiro_dre_economico').catch((e) => ({ data: [], error: e })),
    withTimeout(
      supabase.rpc('vendas_sem_custo_origem' as never, args as never) as unknown as Promise<any>
    ).catch((e) => ({ data: null, error: e })),
  ]);
  if (error) {
    // quem chama mostra o erro: devolver vazio faria parecer que não houve movimento
    throw error;
  }
  const avisos = [
    economico.error
      ? 'DRE incompleto: não foi possível calcular a depreciação das máquinas e a variação do valor do rebanho. Gere de novo antes de usar o resultado.'
      : '',
    origem.error
      ? 'Não foi possível conferir se há animal vendido sem custo de origem.'
      : avisoSemCustoOrigem(origem.data?.sem_custo, origem.data?.vendidos),
  ].filter(Boolean);
  const dre = montarDre(data, inicio, fim, 'COMPETENCIA', economico.data);
  const periodo = `${inicio.split('-').reverse().join('/')} a ${fim.split('-').reverse().join('/')}`;
  const stat = (id: string, label: string, valor: number, change: string, color: string) => ({
    id,
    label,
    subtitle: `Competência de ${periodo}`,
    sparkline: [],
    value: fmt(valor),
    change,
    trend: 'neutral' as const,
    color,
    progress: 100,
  });
  return {
    data: dre.linhas,
    columns,
    totalCount: dre.linhas.length,
    meta: { periodo: `Competência de ${periodo}`, avisos },
    stats: [
      stat(
        'dre-receita',
        'Receita líquida',
        dre.receitaLiquida,
        `Bruta ${fmt(dre.receitaBruta)}`,
        '#10b981'
      ),
      stat('dre-custos', 'Custos', dre.custos, 'Gado vendido, insumos e perdas', '#f59e0b'),
      stat('dre-despesas', 'Despesas', dre.despesas, 'Contas a pagar, por emissão', '#ef4444'),
      {
        ...stat(
          'dre-resultado',
          'Resultado do período',
          dre.resultado,
          dre.margemPct === null ? 'Sem receita no período' : `${pctTxt(dre.margemPct)} da receita`,
          '#3b82f6'
        ),
        trend: dre.resultado >= 0 ? ('up' as const) : ('down' as const),
      },
    ],
  };
};
