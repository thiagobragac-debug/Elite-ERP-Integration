import { supabase } from '../../lib/supabase';
import type { ReportHandler } from '../../types/reports';
import { getTodayStr } from '../../utils/date';
import { montarDre, type LinhaDre, type LinhaServidorDre } from '../../utils/dre';
import { fmtBRL as fmt, withTimeout } from '../../utils/report-utils';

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
    { header: 'Valor', accessor: (r: LinhaDre) => fmt(r.valor) },
    { header: '% da receita líquida', accessor: (r: LinhaDre) => pctTxt(r.pct) },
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
  const { data, error } = await withTimeout(
    supabase.rpc('financeiro_dre', {
      p_inicio: inicio,
      p_fim: fim,
      p_fazenda: fazendaId || null,
    }) as unknown as Promise<any>
  );
  if (error) {
    // quem chama mostra o erro: devolver vazio faria parecer que não houve movimento
    throw error;
  }
  // Segunda fase (depreciação e rebanho): se a consulta falhar, o relatório segue só com a primeira fase.
  const { data: economico } = await withTimeout(
    supabase.rpc('financeiro_dre_economico', {
      p_inicio: inicio,
      p_fim: fim,
      p_fazenda: fazendaId || null,
    }) as unknown as Promise<any>
  );
  const dre = montarDre(
    (data || []) as LinhaServidorDre[],
    inicio,
    fim,
    'COMPETENCIA',
    (economico || []) as LinhaServidorDre[]
  );
  const stat = (id: string, label: string, valor: number, change: string, color: string) => ({
    id,
    label,
    subtitle: `Competência de ${inicio.split('-').reverse().join('/')} a ${fim.split('-').reverse().join('/')}`,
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
