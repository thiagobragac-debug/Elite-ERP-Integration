import { supabase } from '../../lib/supabase';
import type { ReportHandler } from '../../types/reports';
import { fmtBRL as fmt, withTimeout } from '../../utils/report-utils';

/**
 * DRE gerencial por competência (exercício corrente, de 1º de janeiro até hoje).
 *
 * Regras:
 *  - Competência = data de emissão do título; sem emissão, a data em que foi lançado.
 *    (Baixa/pagamento NÃO muda o período: é o que separa a DRE do fluxo de caixa.)
 *  - Valor = valor ORIGINAL do título (valor_original; sem ele, valor_total), sem juros/multa da baixa.
 *    Compensar adiantamento reduz só o saldo (valor_total), nunca a receita/despesa da competência (INT-03).
 *    Cancelados ficam fora.
 *  - Amortização de financiamento não é despesa e fica fora (contas a pagar com financiamento_id).
 *  - NÃO soma o rateio de maquinário/frete da Frota: o custo das OS, do posto e das transportadoras
 *    já entra pelas contas a pagar, e somar o rateio contaria duas vezes. O CPV gerencial dos animais
 *    vendidos aparece à parte, só como informação.
 */

export interface TituloDre {
  valor_total: number | string | null;
  valor_original?: number | string | null;
  status?: string | null;
  data_emissao?: string | null;
  created_at?: string | null;
  financiamento_id?: string | null;
  categorias_sistema?: { nome?: string | null } | null;
}

export interface LinhaDre {
  id: string;
  linha: string;
  valor: number | null;
  pct: number | null;
  nivel: 'secao' | 'item' | 'total';
}

export interface ResultadoDre {
  receita: number;
  despesas: number;
  resultado: number;
  margem: number | null;
  linhas: LinhaDre[];
}

/** Data de competência (yyyy-mm-dd) do título. */
export const competenciaDoTitulo = (t: TituloDre): string | null => {
  const d = t.data_emissao || (t.created_at ? String(t.created_at).slice(0, 10) : null);
  return d ? String(d).slice(0, 10) : null;
};

const agrupar = (titulos: TituloDre[], inicio: string, fim: string) => {
  const porCategoria = new Map<string, number>();
  let total = 0;
  for (const t of titulos) {
    if (String(t.status || '').toUpperCase() === 'CANCELADO') {
      continue;
    }
    if (t.financiamento_id) {
      continue;
    }
    const comp = competenciaDoTitulo(t);
    if (!comp || comp < inicio || comp > fim) {
      continue;
    }
    const v = Number(t.valor_original ?? t.valor_total ?? 0);
    if (!Number.isFinite(v) || v === 0) {
      continue;
    }
    const nome = t.categorias_sistema?.nome?.trim() || 'Sem categoria';
    porCategoria.set(nome, (porCategoria.get(nome) || 0) + v);
    total += v;
  }
  const itens = [...porCategoria.entries()]
    .map(([nome, valor]) => ({ nome, valor: Math.round(valor * 100) / 100 }))
    .sort((a, b) => b.valor - a.valor);
  return { itens, total: Math.round(total * 100) / 100 };
};

export const montarDre = (
  receber: TituloDre[],
  pagar: TituloDre[],
  inicio: string,
  fim: string
): ResultadoDre => {
  const rec = agrupar(receber, inicio, fim);
  const des = agrupar(pagar, inicio, fim);
  const receita = rec.total;
  const despesas = des.total;
  const resultado = Math.round((receita - despesas) * 100) / 100;
  const pct = (v: number) => (receita > 0 ? Math.round((v / receita) * 1000) / 10 : null);
  const linhas: Omit<LinhaDre, 'id'>[] = [
    { linha: 'RECEITA BRUTA', valor: receita, pct: receita > 0 ? 100 : null, nivel: 'secao' },
    ...rec.itens.map((i) => ({
      linha: i.nome,
      valor: i.valor,
      pct: pct(i.valor),
      nivel: 'item' as const,
    })),
    { linha: '(−) DESPESAS E CUSTOS', valor: despesas, pct: pct(despesas), nivel: 'secao' },
    ...des.itens.map((i) => ({
      linha: i.nome,
      valor: i.valor,
      pct: pct(i.valor),
      nivel: 'item' as const,
    })),
    { linha: '(=) RESULTADO DO PERÍODO', valor: resultado, pct: pct(resultado), nivel: 'total' },
  ];
  return {
    receita,
    despesas,
    resultado,
    margem: receita > 0 ? Math.round((resultado / receita) * 1000) / 10 : null,
    linhas: linhas.map((l, i) => ({ ...l, id: `dre-${i}` })),
  };
};

const pctTxt = (p: number | null) => (p === null ? '—' : `${p.toFixed(1).replace('.', ',')}%`);

/** Relatório "DRE Gerencial (competência)". */
export const dreCompetencia: ReportHandler = async (tenantId, fazendaId) => {
  const columns = [
    {
      header: 'Linha',
      accessor: (r: LinhaDre) => (r.nivel === 'item' ? `   ${r.linha}` : r.linha),
    },
    { header: 'Valor', accessor: (r: LinhaDre) => (r.valor === null ? '—' : fmt(r.valor)) },
    { header: '% da receita', accessor: (r: LinhaDre) => pctTxt(r.pct) },
  ];
  try {
    const ano = new Date().getFullYear();
    const inicio = `${ano}-01-01`;
    const fim = new Date().toISOString().slice(0, 10);
    const escopo = fazendaId ? { fazenda_id: fazendaId } : { tenant_id: tenantId };
    const colsPagar =
      'valor_total,valor_original,status,data_emissao,created_at,financiamento_id,categorias_sistema(nome)';
    const colsReceber =
      'valor_total,valor_original,status,data_emissao,created_at,categorias_sistema(nome)';

    const [recRes, pagRes, cpvRes] = await Promise.all([
      withTimeout(
        supabase
          .from('contas_receber')
          .select(colsReceber)
          .match(escopo)
          .limit(20000) as unknown as Promise<any>
      ),
      withTimeout(
        supabase
          .from('contas_pagar')
          .select(colsPagar)
          .match(escopo)
          .limit(20000) as unknown as Promise<any>
      ),
      withTimeout(
        supabase
          .from('vw_frota_cpv_vendidos')
          .select('mes, cpv_total')
          .eq('tenant_id', tenantId)
          .gte('mes', inicio) as unknown as Promise<any>
      ).catch(() => ({ data: null })),
    ]);
    if (recRes.error) {
      throw recRes.error;
    }
    if (pagRes.error) {
      throw pagRes.error;
    }

    const dre = montarDre(recRes.data || [], pagRes.data || [], inicio, fim);
    const cpvAno = (cpvRes?.data || []).reduce(
      (a: number, r: any) => a + Number(r.cpv_total || 0),
      0
    );
    const trend = dre.resultado >= 0 ? ('up' as const) : ('down' as const);

    return {
      data: dre.linhas,
      columns,
      totalCount: dre.linhas.length,
      stats: [
        {
          id: 'dre-receita',
          label: 'Receita bruta',
          subtitle: `Competência ${ano} (até hoje)`,
          sparkline: [],
          value: fmt(dre.receita),
          change: 'Títulos a receber, por emissão',
          trend: 'neutral' as const,
          color: '#10b981',
          progress: 100,
        },
        {
          id: 'dre-despesas',
          label: 'Despesas e custos',
          subtitle: `Competência ${ano} (até hoje)`,
          sparkline: [],
          value: fmt(dre.despesas),
          change: 'Títulos a pagar, por emissão',
          trend: 'neutral' as const,
          color: '#ef4444',
          progress: dre.receita > 0 ? Math.min(100, (dre.despesas / dre.receita) * 100) : 0,
        },
        {
          id: 'dre-resultado',
          label: 'Resultado do período',
          subtitle: 'Receita − despesas',
          sparkline: [],
          value: fmt(dre.resultado),
          change: dre.margem === null ? 'Sem receita no período' : `Margem ${pctTxt(dre.margem)}`,
          trend,
          color: '#3b82f6',
          progress: dre.margem === null ? 0 : Math.min(100, Math.max(0, dre.margem)),
        },
        {
          id: 'dre-cpv',
          label: 'CPV dos animais vendidos',
          subtitle: 'Informativo — já está nas despesas, não é somado',
          sparkline: [],
          value: cpvAno > 0 ? fmt(cpvAno) : '---',
          change: 'Maquinário + frete + despesa de venda',
          trend: 'neutral' as const,
          color: '#f59e0b',
          progress: 0,
        },
      ],
    };
  } catch (error: any) {
    console.error('Error:', error);
    return { data: [], stats: [], columns, totalCount: 0 };
  }
};
