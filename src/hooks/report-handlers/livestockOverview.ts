import { concordar, quantos } from '../../lib/concordar';
import { supabase } from '../../lib/supabase';
import type { ReportHandler } from '../../types/reports';
import { applyScope, withTimeout, fmtDateBR, FALHA_AO_CARREGAR } from '../../utils/report-utils';
import { getTodayStr, hojeMaisDiasBrasilia } from '../../utils/date';
import { parseLocalDate } from '../../utils/zootecnia';
import { fetchAllRows } from '../../utils/supabasePaging';
import { capacidadeEfetiva, pressaoDePastejo } from '../../utils/pastagem';
import { analisarCiclo } from '../../utils/reproducao';
import { fetchParametrosPecuaria } from '../useParametrosPecuaria';
import {
  daMesmaEspecie,
  diasGestacaoPorRaca,
  filtroDeEspecie,
  soDaEspecie,
} from '../../constants/especies';
import { STATUS_REBANHO_VIVO } from '../../utils/animalUtils';
import { num } from './base';
import { cartoesDoPainelRebanho } from './bovinocultura';

/**
 * Dashboard de Bovinocultura (Painel do rebanho) — regras de negócio dos KPIs.
 *
 * Uma leva só de consultas: cada informação é pedida uma vez e os cartões são montados com o que veio
 * (`cartoesDoPainelRebanho`). Regras que valem aqui:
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

/*
 * As funções buscar* lançam o erro (PNL-03): quem chama decide. O Painel mostra "não foi possível carregar"; o painel
 * da Bovinocultura usa `safe` e segue com o que houver. Devolver null no erro fazia a falha virar "sem dado".
 */
export async function buscarResumo(
  tenantId: string,
  fazendaId?: string,
  especieId?: string | null
): Promise<Resumo | null> {
  const { data, error } = await withTimeout(
    supabase.rpc('get_dashboard_resumo', {
      p_tenant_id: tenantId,
      p_fazenda_id: fazendaId ?? null,
      ...filtroDeEspecie(especieId),
    }) as unknown as Promise<any>
  );
  if (!error && data) {
    return data as Resumo;
  }
  if (error) {
    console.warn('[livestockOverview] get_dashboard_resumo indisponível:', error.message);
    if (error.code === '42501') {
      throw new Error(error.message);
    }
  }
  const vivos = supabase
    .from('animais')
    .select('id', { count: 'exact', head: true })
    .is('deleted_at', null)
    .in('status', [...STATUS_REBANHO_VIVO]);
  const direta = await withTimeout(
    applyScope(
      especieId ? vivos.eq('especie_id', especieId) : vivos,
      tenantId,
      fazendaId
    ) as unknown as Promise<any>
  );
  if (direta.error) {
    throw new Error(direta.error.message);
  }
  return { cabecas: direta.count || 0, ativos: 0, quarentena: 0, carencia_animais: NaN };
}

async function buscarFila(tenantId: string, fazendaId?: string, especieId?: string | null) {
  return safe(async () => {
    const { data, error } = await withTimeout(
      applyScope(
        supabase
          .from('sanidade')
          .select(
            especieId
              ? 'id, produto, titulo, tipo, data_manejo, animal_id, lotes:lote_id(nome, especie_id), animais:animal_id(especie_id)'
              : 'id, produto, titulo, tipo, data_manejo, animal_id, lotes:lote_id(nome)'
          )
          .in('status', ['PENDENTE', 'AGENDADO'])
          .is('deleted_at', null)
          .order('data_manejo', { ascending: true })
          // a espécie vem do animal ou do lote: lê mais e corta depois de separar
          .limit(especieId ? 300 : 15),
        tenantId,
        fazendaId
      ) as unknown as Promise<any>
    );
    if (error) {
      throw new Error(error.message);
    }
    const hoje = parseLocalDate(getTodayStr()) ?? new Date();
    const um = (x: any) => (Array.isArray(x) ? x[0] : x);
    const daCriacao = (data || [])
      .filter((m: any) =>
        daMesmaEspecie(especieId)({
          especie_id: um(m.animais)?.especie_id ?? um(m.lotes)?.especie_id,
        })
      )
      .slice(0, 15);
    const itens = daCriacao.map((m: any, i: number) => {
      const dia = parseLocalDate(m.data_manejo);
      const diff = dia ? Math.round((dia.getTime() - hoje.getTime()) / MS_DIA) : null;
      const lote = um(m.lotes);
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
                : `em ${quantos(diff, 'dia', 'dias')}`;
      return {
        id: m.id || String(i),
        type: String(m.tipo || '').toLowerCase() === 'vacina' ? 'VACINA' : 'MANEJO',
        title: m.produto || m.titulo || 'Manejo agendado',
        target: lote?.nome || (m.animal_id ? 'Animal individual' : 'Rebanho geral'),
        date: data_label,
        overdue: atrasado,
        priority:
          diff !== null && diff <= 0 ? 'high' : diff !== null && diff <= 3 ? 'medium' : 'low',
        href: '/rebanho/sanidade',
      };
    });
    return itens;
  }, 'fila de manejo');
}

export async function buscarLotacao(tenantId: string, fazendaId?: string) {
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
}

export async function buscarUltimaPesagem(
  tenantId: string,
  fazendaId?: string,
  especieId?: string | null
): Promise<string | null> {
  // Só pesagens de animais ativos no cadastro (inner join): pesagem de animal excluído não conta.
  const { data, error } = await withTimeout(
    soDaEspecie(
      applyScope(
        supabase
          .from('pesagens')
          .select('data_pesagem, animais!inner(deleted_at)')
          .is('deleted_at', null)
          .is('animais.deleted_at', null),
        tenantId,
        fazendaId
      ),
      especieId
    )
      .order('data_pesagem', { ascending: false })
      .limit(1) as unknown as Promise<any>
  );
  if (error) {
    throw new Error(error.message);
  }
  return (data?.[0]?.data_pesagem as string | undefined) ?? null;
}

/** GMD do rebanho = ganho total ÷ dias-animal (RPC get_dashboard_gmd). */
export async function buscarGmdCard(
  tenantId: string,
  fazendaId?: string,
  especieId?: string | null
) {
  const { data, error } = await withTimeout(
    supabase.rpc('get_dashboard_gmd', {
      p_tenant_id: tenantId,
      p_fazenda_id: fazendaId ?? null,
      p_dias: 30,
      ...filtroDeEspecie(especieId),
    }) as unknown as Promise<any>
  );
  if (error) {
    throw new Error(error.message);
  }
  return data as { gmd: number | null; animais: number; intervalos: number } | null;
}

export async function calcularPrenhez(
  tenantId: string,
  fazendaId?: string,
  especieId?: string | null
) {
  // PNL-05: a mesma conta da tela de Reprodução, feita no servidor; sem ela, lê o histórico e calcula aqui.
  const { data: painel, error: erroPainel } = await withTimeout(
    supabase.rpc('reproducao_painel', {
      p_fazenda_id: fazendaId ?? null,
      p_busca: null,
      p_perto_parto: false,
      p_limite: 0,
      p_offset: 0,
      p_event_ids: [],
      ...filtroDeEspecie(especieId),
    }) as unknown as Promise<any>
  );
  if (!erroPainel && painel) {
    const prenhas = Number(painel.total_prenhas || 0);
    const diagnosticadas = prenhas + Number(painel.vazias || 0);
    return {
      taxa: diagnosticadas > 0 ? (prenhas / diagnosticadas) * 100 : null,
      prenhas,
      diagnosticadas,
    };
  }
  const parametros = await fetchParametrosPecuaria(tenantId);
  const gestacaoDias = (raca?: string | null, especieId?: string | null) =>
    diasGestacaoPorRaca(raca, parametros.gestacaoPorRaca, especieId);
  const bruto = await fetchAllRows<any>((a, b) => {
    const q = applyScope(
      supabase
        .from('eventos_reprodutivos')
        .select(
          'id, animal_id, tipo_evento, resultado, data_evento, dias_gestacao, data_cobertura, created_at, animais(raca, especie_id)'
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
  const todos = bruto.map((e: any) => ({
    ...e,
    animais: Array.isArray(e.animais) ? e.animais[0] : e.animais,
  }));
  const historico = especieId ? todos.filter((e) => e.animais?.especie_id === especieId) : todos;
  const analise = analisarCiclo(historico, gestacaoDias, getTodayStr());
  const prenhas = analise.ativas.length;
  const diagnosticadas = prenhas + analise.vazias;
  return {
    taxa: diagnosticadas > 0 ? (prenhas / diagnosticadas) * 100 : null,
    prenhas,
    diagnosticadas,
  };
}

const fmt1 = (n: number) => n.toFixed(1).replace('.', ',');

/** Dia (dd/mm/aaaa) do último manejo realizado nos últimos 60 dias: uma linha, não a lista inteira. */
async function buscarUltimoManejo(
  tenantId: string,
  fazendaId?: string,
  especieId?: string | null
): Promise<string | null> {
  const { data, error } = await withTimeout(
    applyScope(
      soDaEspecie(
        supabase
          .from('sanidade')
          // o manejo de lote não guarda a espécie; cada animal tratado guarda
          .select(especieId ? 'data_manejo, sanidade_animais!inner(especie_id)' : 'data_manejo')
          .eq('status', 'REALIZADO')
          .gte('data_manejo', hojeMaisDiasBrasilia(-60)),
        especieId,
        'sanidade_animais.especie_id'
      ),
      tenantId,
      fazendaId
    )
      .order('data_manejo', { ascending: false })
      .limit(1) as unknown as Promise<any>
  );
  if (error) {
    throw new Error(error.message);
  }
  const dia = data?.[0]?.data_manejo as string | undefined;
  return dia ? fmtDateBR(dia) : null;
}

/** Ganho pela conta antiga: só serve de reserva quando a conta nova (get_dashboard_gmd) não respondeu. */
async function buscarGmdAntigo(
  tenantId: string,
  fazendaId?: string,
  especieId?: string | null
): Promise<number> {
  const { data, error } = await withTimeout(
    supabase.rpc('calculate_herd_gmd', {
      p_tenant_id: tenantId,
      p_fazenda_id: fazendaId,
      ...filtroDeEspecie(especieId),
    }) as unknown as Promise<any>
  );
  if (error) {
    throw new Error(error.message);
  }
  return Number(data || 0);
}

export const livestockOverview: ReportHandler = async (
  tenantId,
  fazendaId,
  _page,
  _pageSize,
  filters = {}
) => {
  const especieId = filters.especieId as string | null | undefined;
  const [parametros, resumo, fila, lotacao, ultimaPesagem, prenhez, gmdCard, ultimoManejo] =
    await Promise.all([
      fetchParametrosPecuaria(tenantId).catch(() => null),
      safe(() => buscarResumo(tenantId, fazendaId, especieId), 'resumo'),
      buscarFila(tenantId, fazendaId, especieId),
      safe(() => buscarLotacao(tenantId, fazendaId), 'lotação'),
      safe(() => buscarUltimaPesagem(tenantId, fazendaId, especieId), 'última pesagem'),
      safe(() => calcularPrenhez(tenantId, fazendaId, especieId), 'prenhez'),
      safe(() => buscarGmdCard(tenantId, fazendaId, especieId), 'gmd do card'),
      safe(() => buscarUltimoManejo(tenantId, fazendaId, especieId), 'último manejo'),
    ]);

  // Nada do rebanho respondeu: é falha de carregamento, não um painel de traços.
  if (!resumo && !lotacao && !gmdCard) {
    return { data: [], stats: [], columns: [], totalCount: 0, error: FALHA_AO_CARREGAR };
  }

  // a conta nova respondeu (com valor, ou sem valor mas com a data da última pesagem): a antiga não é pedida
  const contaNovaBasta =
    !!gmdCard &&
    ((gmdCard.gmd !== null && gmdCard.gmd !== undefined) ||
      (gmdCard.gmd === null && !!ultimaPesagem));
  const gmdAntigo = contaNovaBasta
    ? null
    : await safe(() => buscarGmdAntigo(tenantId, fazendaId, especieId), 'gmd antigo');
  const pesouNosUltimos30 =
    !!ultimaPesagem && String(ultimaPesagem).slice(0, 10) >= hojeMaisDiasBrasilia(-30);
  const base = {
    stats: cartoesDoPainelRebanho({
      resumo,
      gmdGlobal: gmdAntigo ?? 0,
      mediaLotacao: Number(lotacao?.media_lotacao || 0),
      ultimaPesagem30d: pesouNosUltimos30 ? fmtDateBR(ultimaPesagem as string) : null,
      ultimoManejo60d: ultimoManejo,
    }),
    columns: [],
  };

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
      const { capacidade: cap, seca } = capacidadeEfetiva(
        lotacao.capacidade_total,
        parametros ?? {}
      );
      const ua = Number(lotacao.ua_total || 0);
      const media = Number(lotacao.media_lotacao || 0);
      const { pct, faixa, cor, sobrelotado } = pressaoDePastejo(ua, cap);
      return {
        ...s,
        value: `${num(media, 2, 2)} UA/ha`,
        subtitle: `${ua.toFixed(1).replace('.', ',')} UA para ${cap.toFixed(0)} UA de capacidade${seca ? ' na seca' : ''}`,
        change: `${pct.toFixed(0)}% da capacidade · ${faixa}`,
        trend: sobrelotado ? ('down' as const) : ('neutral' as const),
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
              ? concordar(
                  `Amostra pequena: só ${gmdCard.animais} ${gmdCard.animais > 1 ? 'animais' : 'animal'} pesado(s)`
                )
              : Number(gmdCard.gmd) > 0
                ? 'Ganhando peso'
                : Number(gmdCard.gmd) < 0
                  ? 'Perdendo peso'
                  : 'Sem ganho',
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
    data: fila ?? [],
    totalCount: fila ? fila.length : 0,
    stats,
    meta: {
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
