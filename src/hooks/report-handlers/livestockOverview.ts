import { supabase } from '../../lib/supabase';
import type { ReportHandler } from '../../types/reports';
import { applyScope, withTimeout, fmtDateBR } from '../../utils/report-utils';
import { getTodayStr } from '../../utils/date';
import { parseLocalDate } from '../../utils/zootecnia';
import { fetchAllRows } from '../../utils/supabasePaging';
import { estacaoDoAno, fatorSeca } from '../../utils/pastagem';
import { analisarCiclo } from '../../utils/reproducao';
import { fetchParametrosPecuaria } from '../useParametrosPecuaria';
import {
  diasGestacaoPorRaca,
  PRESSAO_IDEAL_MIN_PCT,
  PRESSAO_ATENCAO_PCT,
  PRESSAO_LIMITE_PCT,
} from '../../constants/livestock';
import { dashboardOverview } from './bovinocultura';

/**
 * Dashboard de Bovinocultura (Painel do rebanho) — regras de negócio dos KPIs.
 *
 * Envolve `dashboardOverview` (que segue sendo a base) e corrige o que ele errava:
 *  - Rebanho (cabeças) / Animais em Carência → RPC `get_dashboard_resumo` (só animais NA
 *    fazenda; carência de ABATE por animal, mesma regra do embarque no romaneio).
 *    Sem a RPC, estoque cai p/ contagem direta correta e a carência fica "indisponível".
 *  - Fila de Manejo → inclui ATRASADOS (antes sumiam), datas em dia local (sem UTC),
 *    tipo normalizado (o banco guarda 'vacina' minúsculo) e destino p/ navegação.
 *  - Taxa de Lotação → mostra a pressão sobre a CAPACIDADE (antes só o número solto).
 *  - GMD → quando não há pesagem nos 30 dias, diz isso (e a data da última), em vez de
 *    "Sem pesagens registradas" havendo histórico.
 *  - Taxa de Prenhez → mesma regra da tela de Reprodução (prenhas ÷ matrizes com
 *    diagnóstico, último toque), em `meta.prenhez`. A RPC antiga procurava
 *    resultado='Positivo', que não existe nos dados reais, e nunca mostrava nada.
 */
type Resumo = { cabecas: number; ativos: number; quarentena: number; carencia_animais: number };

const safe = async <T>(fn: () => Promise<T>, rotulo: string): Promise<T | null> => {
  try {
    return await fn();
  } catch (e) {
    console.warn(`[livestockOverview] ${rotulo} falhou:`, e);
    return null;
  }
};

const MS_DIA = 86_400_000;

export async function buscarResumo(tenantId: string, fazendaId?: string): Promise<Resumo | null> {
  const viaRpc = await safe(async () => {
    const { data, error } = await withTimeout(
      supabase.rpc('get_dashboard_resumo', {
        p_tenant_id: tenantId,
        p_fazenda_id: fazendaId ?? null,
      }) as unknown as Promise<any>
    );
    if (error) {
      console.warn('[livestockOverview] get_dashboard_resumo indisponível:', error.message);
      return null;
    }
    return (data as Resumo) ?? null;
  }, 'resumo');
  if (viaRpc) {
    return viaRpc;
  }
  return safe(async () => {
    const fallback = await withTimeout(
      applyScope(
        supabase
          .from('animais')
          .select('id', { count: 'exact', head: true })
          .is('deleted_at', null)
          .in('status', ['ATIVO', 'QUARENTENA']),
        tenantId,
        fazendaId
      ) as unknown as Promise<any>
    );
    if (fallback.error) {
      return null;
    }
    return { cabecas: fallback.count || 0, ativos: 0, quarentena: 0, carencia_animais: NaN };
  }, 'contagem direta');
}

export async function buscarFila(tenantId: string, fazendaId?: string) {
  return safe(async () => {
    const { data, error } = await withTimeout(
      applyScope(
        supabase
          .from('sanidade')
          .select('id, produto, titulo, tipo, data_manejo, animal_id, lotes:lote_id(nome)')
          .in('status', ['PENDENTE', 'AGENDADO'])
          .is('deleted_at', null)
          .order('data_manejo', { ascending: true })
          .limit(15),
        tenantId,
        fazendaId
      ) as unknown as Promise<any>
    );
    if (error) {
      throw new Error(error.message);
    }
    const hoje = parseLocalDate(getTodayStr()) ?? new Date();
    const itens = (data || []).map((m: any, i: number) => {
      const dia = parseLocalDate(m.data_manejo);
      const diff = dia ? Math.round((dia.getTime() - hoje.getTime()) / MS_DIA) : null;
      const lote = Array.isArray(m.lotes) ? m.lotes[0] : m.lotes;
      const atrasado = diff !== null && diff < 0;
      const data_label =
        diff === null
          ? '---'
          : atrasado
            ? `Atrasado há ${-diff} dia${-diff > 1 ? 's' : ''}`
            : diff === 0
              ? 'Hoje'
              : diff === 1
                ? 'Amanhã'
                : `em ${diff} dias`;
      return {
        id: m.id || String(i),
        type: String(m.tipo || '').toLowerCase() === 'vacina' ? 'VACINA' : 'MANEJO',
        title: m.produto || m.titulo || 'Manejo agendado',
        target: lote?.nome || (m.animal_id ? 'Animal individual' : 'Rebanho geral'),
        date: data_label,
        overdue: atrasado,
        priority:
          diff !== null && diff <= 0 ? 'high' : diff !== null && diff <= 3 ? 'medium' : 'low',
        href: '/bovinocultura/sanidade',
      };
    });
    return itens;
  }, 'fila de manejo');
}

export async function buscarLotacao(tenantId: string, fazendaId?: string) {
  return safe(async () => {
    const { data, error } = await withTimeout(
      supabase.rpc('get_paddock_lotation_summary', {
        p_tenant_id: tenantId,
        p_fazenda_id: fazendaId ?? null,
      }) as unknown as Promise<any>
    );
    if (error) {
      throw new Error(error.message);
    }
    return data as {
      ua_total?: number;
      capacidade_total?: number;
      media_lotacao?: number;
      pastos_total?: number;
    };
  }, 'lotação');
}

export async function buscarUltimaPesagem(
  tenantId: string,
  fazendaId?: string
): Promise<string | null> {
  const r = await safe(async () => {
    // Só pesagens de animais ativos no cadastro (inner join): pesagem de animal excluído não conta.
    const { data, error } = await withTimeout(
      applyScope(
        supabase
          .from('pesagens')
          .select('data_pesagem, animais!inner(deleted_at)')
          .is('deleted_at', null)
          .is('animais.deleted_at', null),
        tenantId,
        fazendaId
      )
        .order('data_pesagem', { ascending: false })
        .limit(1) as unknown as Promise<any>
    );
    if (error) {
      throw new Error(error.message);
    }
    return (data?.[0]?.data_pesagem as string | undefined) ?? null;
  }, 'última pesagem');
  return r ?? null;
}

/** GMD do rebanho = ganho total ÷ dias-animal (RPC get_dashboard_gmd); null se a RPC não existe. */
export async function buscarGmdCard(tenantId: string, fazendaId?: string) {
  return safe(async () => {
    const { data, error } = await withTimeout(
      supabase.rpc('get_dashboard_gmd', {
        p_tenant_id: tenantId,
        p_fazenda_id: fazendaId ?? null,
        p_dias: 30,
      }) as unknown as Promise<any>
    );
    if (error) {
      console.warn('[livestockOverview] get_dashboard_gmd indisponível:', error.message);
      return null;
    }
    return data as { gmd: number | null; animais: number; intervalos: number } | null;
  }, 'gmd do card');
}

export async function calcularPrenhez(tenantId: string, fazendaId?: string) {
  return safe(async () => {
    const parametros = await fetchParametrosPecuaria(tenantId);
    const gestacaoDias = (raca?: string | null) =>
      diasGestacaoPorRaca(raca, parametros.gestacaoPorRaca);
    const bruto = await fetchAllRows<any>((a, b) => {
      const q = applyScope(
        supabase
          .from('eventos_reprodutivos')
          .select(
            'id, animal_id, tipo_evento, resultado, data_evento, dias_gestacao, data_cobertura, created_at, animais(raca)'
          ),
        tenantId,
        fazendaId
      );
      return withTimeout(
        q
          .is('deleted_at', null)
          .or('status.eq.completed,status.is.null')
          .order('data_evento', { ascending: false })
          .order('id')
          .range(a, b) as unknown as Promise<any>
      );
    });
    const historico = bruto.map((e: any) => ({
      ...e,
      animais: Array.isArray(e.animais) ? e.animais[0] : e.animais,
    }));
    const analise = analisarCiclo(historico, gestacaoDias, getTodayStr());
    const prenhas = analise.ativas.length;
    const diagnosticadas = prenhas + analise.vazias;
    return {
      taxa: diagnosticadas > 0 ? (prenhas / diagnosticadas) * 100 : null,
      prenhas,
      diagnosticadas,
    };
  }, 'prenhez');
}

const fmt1 = (n: number) => n.toFixed(1).replace('.', ',');

export const livestockOverview: ReportHandler = async (tenantId, fazendaId, ...rest) => {
  const base = await dashboardOverview(tenantId, fazendaId, ...rest);
  if (!base.stats?.length) {
    return base;
  }

  const parametros = await fetchParametrosPecuaria(tenantId).catch(() => null);
  const [resumo, fila, lotacao, ultimaPesagem, prenhez, gmdCard] = await Promise.all([
    buscarResumo(tenantId, fazendaId),
    buscarFila(tenantId, fazendaId),
    buscarLotacao(tenantId, fazendaId),
    buscarUltimaPesagem(tenantId, fazendaId),
    calcularPrenhez(tenantId, fazendaId),
    buscarGmdCard(tenantId, fazendaId),
  ]);

  const stats = base.stats.map((s: any) => {
    if (s.label === 'Rebanho (cabeças)' && resumo) {
      const cabecas = Number(resumo.cabecas || 0);
      const quarentena = Number(resumo.quarentena || 0);
      return {
        ...s,
        value: cabecas > 0 ? `${cabecas.toLocaleString('pt-BR')} Cabeças` : '---',
        change:
          cabecas > 0
            ? quarentena > 0
              ? `${quarentena} em quarentena`
              : 'Na fazenda agora'
            : 'Sem animais',
      };
    }

    if (s.label === 'Animais em Carência' && resumo) {
      const ok = Number.isFinite(Number(resumo.carencia_animais));
      const n = ok ? Number(resumo.carencia_animais) : 0;
      return {
        ...s,
        value: ok ? String(n) : '---',
        change: !ok ? 'Indisponível' : n > 0 ? 'Abate bloqueado' : 'Todos liberados',
        trend: !ok ? ('neutral' as const) : n > 0 ? ('down' as const) : ('up' as const),
        color: !ok ? '#94a3b8' : n > 0 ? '#ef4444' : '#10b981',
        periodLabel: 'Carência de abate',
      };
    }

    if (s.label === 'Taxa de Lotação' && lotacao && Number(lotacao.capacidade_total) > 0) {
      // Na seca vale a capacidade reduzida (mesma regra do relatório e dos cards de pasto)
      const cap =
        Number(lotacao.capacidade_total) *
        (parametros && estacaoDoAno(new Date(), parametros) === 'seca' ? fatorSeca(parametros) : 1);
      const ua = Number(lotacao.ua_total || 0);
      const media = Number(lotacao.media_lotacao || 0);
      const pct = (ua / cap) * 100;
      const faixa =
        pct < PRESSAO_IDEAL_MIN_PCT
          ? 'subutilizado'
          : pct <= PRESSAO_ATENCAO_PCT
            ? 'pressão adequada'
            : pct <= PRESSAO_LIMITE_PCT
              ? 'atenção'
              : 'sobrelotado';
      const cor =
        pct < PRESSAO_IDEAL_MIN_PCT
          ? '#3b82f6'
          : pct <= PRESSAO_ATENCAO_PCT
            ? '#10b981'
            : pct <= PRESSAO_LIMITE_PCT
              ? '#f59e0b'
              : '#ef4444';
      return {
        ...s,
        value: `${media.toFixed(2).replace('.', ',')} UA/ha`,
        subtitle: `${ua.toFixed(1).replace('.', ',')} UA para ${cap.toFixed(0)} UA de capacidade`,
        change: `${pct.toFixed(0)}% da capacidade · ${faixa}`,
        trend: pct > PRESSAO_LIMITE_PCT ? ('down' as const) : ('neutral' as const),
        color: cor,
      };
    }

    if (s.label === 'GMD Médio (Rebanho)') {
      // Valor coerente com o gráfico (ganho ÷ dias-animal, sem excluídos nem outliers).
      if (gmdCard && gmdCard.gmd !== null && gmdCard.gmd !== undefined) {
        return {
          ...s,
          value: `${Number(gmdCard.gmd).toFixed(3).replace('.', ',')} kg/dia`,
          subtitle: `Ganho ÷ dias-animal · ${gmdCard.animais} ${gmdCard.animais > 1 ? 'animais' : 'animal'}, últimos 30 dias`,
          change:
            Number(gmdCard.animais) < 5
              ? `Amostra pequena: só ${gmdCard.animais} ${gmdCard.animais > 1 ? 'animais' : 'animal'} pesado(s)`
              : 'Performance global',
          trend:
            Number(gmdCard.animais) < 5
              ? ('neutral' as const)
              : Number(gmdCard.gmd) > 0
                ? ('up' as const)
                : ('down' as const),
        };
      }
      if (gmdCard && gmdCard.gmd === null && ultimaPesagem) {
        return {
          ...s,
          value: '---',
          subtitle: `Sem pesagens válidas nos últimos 30 dias · última em ${fmtDateBR(ultimaPesagem)}`,
          change: 'Pesar para atualizar',
          trend: 'neutral' as const,
        };
      }
      if (s.value === '---' && ultimaPesagem) {
        return {
          ...s,
          subtitle: `Sem pesagens nos últimos 30 dias · última em ${fmtDateBR(ultimaPesagem)}`,
          change: 'Pesar para atualizar',
        };
      }
      // Vírgula decimal (pt-BR): o handler base devolvia "0.842 kg/dia".
      if (typeof s.value === 'string') {
        return { ...s, value: s.value.replace(/^(-?\d+)\.(\d+)/, '$1,$2') };
      }
    }
    return s;
  });

  return {
    ...base,
    data: fila ?? base.data,
    totalCount: fila ? fila.length : base.totalCount,
    stats,
    meta: {
      ...((base as any).meta || {}),
      atrasados: fila ? fila.filter((f: any) => f.overdue).length : 0,
      prenhez: prenhez
        ? {
            taxa: prenhez.taxa,
            texto: prenhez.taxa === null ? null : `${fmt1(prenhez.taxa)}%`,
            prenhas: prenhez.prenhas,
            diagnosticadas: prenhez.diagnosticadas,
          }
        : null,
    },
  };
};
