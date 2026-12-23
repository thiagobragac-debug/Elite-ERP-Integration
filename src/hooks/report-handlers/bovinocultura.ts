import { supabase } from '../../lib/supabase';
import type { ReportHandler } from '../../types/reports';
import { fetchParametrosPecuaria } from '../useParametrosPecuaria';
import { gmdDoPar } from '../../utils/curral';
import { estacaoDoAno, fatorSeca } from '../../utils/pastagem';
import {
  diasGestacaoPorRaca,
  normalizePastureStatus,
  PASTURE_STATUS,
  PASTURE_STATUS_LABEL,
  uaFromPeso,
  capacidadeTotalUA,
} from '../../constants/livestock';
import {
  computeGmd,
  parseLocalDate,
  daysBetween,
  calcLiberacaoCarencia,
  carenciaAbateEfetiva,
  toLocalISODate,
} from '../../utils/zootecnia';
import {
  cartaoConsumoMs,
  cartaoConversao,
  cartaoSuplemento,
  type IndicadoresNutricao,
} from '../../utils/indicadoresNutricao';
import { calcularIndicadoresLote } from '../../utils/loteIndicadores';
import { getTodayStr, hojeBrasilia, hojeMaisDiasBrasilia } from '../../utils/date';
import { analisarCiclo, taxaPrenhezSobreExpostas } from '../../utils/reproducao';
import { fetchAllRows, chunk, lerTudo } from '../../utils/supabasePaging';
import { aplicarCustoAtual } from '../../utils/dietaCustoAtual';
import { valoresDoTipo } from '../../constants/sanidade';
import {
  CATEGORIAS_CALCULADAS,
  normalizarTexto,
  categoriaExibidaDaLinha,
} from '../../utils/animalUtils';
import { Beef, Scale, Skull, TrendingUp, Activity, Map as MapIcon, Calendar } from 'lucide-react';
import {
  todayBR,
  monthYearBR,
  fmtDateBR,
  latestDate,
  withTimeout,
  buildSparkline,
  applyScope,
} from '../../utils/report-utils';

// ─────────────────────────────────────────────────────────────
// Bovinocultura: Performance Ponderal (GMD)
// ─────────────────────────────────────────────────────────────
export const performancePonderal: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters = {}
) => {
  const columns = [
    { header: 'Animal / Brinco', accessor: 'brinco' },
    { header: 'Peso Atual', accessor: 'evolucao' },
    { header: 'GMD Calculado', accessor: 'gmd' },
    { header: 'Última Pesagem', accessor: 'data' },
  ];

  try {
    const from = (page - 1) * pageSize;
    const to = from + pageSize - 1;
    const scope = fazendaId ? { fazenda_id: fazendaId } : { tenant_id: tenantId };

    const [pesagensRes, gmdRes, weightRes] = await Promise.all([
      withTimeout(
        (() => {
          let q = supabase
            .from('pesagens')
            .select('id, animal_id, data_pesagem, peso, animais(brinco, lote_id)', {
              count: 'exact',
            })
            .match(scope);
          if (filters.dateStart) {
            q = q.gte('data_pesagem', filters.dateStart);
          }
          if (filters.dateEnd) {
            q = q.lte('data_pesagem', filters.dateEnd);
          }
          return q
            .order('data_pesagem', { ascending: false })
            .range(from, to) as unknown as Promise<any>;
        })()
      ),
      withTimeout(
        supabase.rpc('calculate_herd_gmd', {
          p_tenant_id: tenantId,
          p_fazenda_id: fazendaId,
        }) as unknown as Promise<any>
      ),
      withTimeout(
        supabase.rpc('get_herd_total_weight', {
          p_tenant_id: tenantId,
          p_fazenda_id: fazendaId,
        }) as unknown as Promise<any>
      ),
    ]);

    if (pesagensRes.error) {
      throw pesagensRes.error;
    }

    const pesagens = pesagensRes.data || [];
    // null = RPC sem dados; valores negativos (perda de peso) são resultados reais.
    const gmdGlobalBruto = gmdRes.data == null ? null : Number(gmdRes.data);
    const temGmdGlobal =
      gmdGlobalBruto !== null && Number.isFinite(gmdGlobalBruto) && gmdGlobalBruto !== 0;
    const gmdGlobal = temGmdGlobal ? (gmdGlobalBruto as number) : 0;
    const pesoTotal = Number(weightRes.data || 0);

    // GMD por animal: (peso atual - peso anterior) / dias entre pesagens
    // Se não há pesagem anterior, exibe '---' (sem Math.random)
    const enrichedData = pesagens.map((curr: any, idx: number) => {
      const prev = pesagens.slice(idx + 1).find((w: any) => w.animal_id === curr.animal_id);
      let gmdVal: number | null = null;
      if (prev) {
        gmdVal = computeGmd(
          Number(curr.peso),
          curr.data_pesagem,
          Number(prev.peso),
          prev.data_pesagem
        );
      }
      const animal = Array.isArray(curr.animais) ? curr.animais[0] : curr.animais;
      return {
        id: curr.id,
        brinco: animal?.brinco || '---',
        evolucao: curr.peso ? `${Number(curr.peso).toFixed(1)} kg` : '---',
        gmd: gmdVal !== null ? `${gmdVal.toFixed(3)} kg/dia` : '---',
        data: parseLocalDate(curr.data_pesagem)?.toLocaleDateString('pt-BR') ?? '---',
      };
    });

    // GMD projetado = GMD atual * 1.05 (projeção de 5% melhora no próximo ciclo)
    const gmdProjetado = gmdGlobal > 0 ? gmdGlobal * 1.05 : null;
    const _lastWeighDate1 = pesagens.length > 0 ? fmtDateBR(pesagens[0].data_pesagem) : null;

    return {
      data: enrichedData,
      columns,
      stats: [
        {
          label: 'GMD Médio Global',
          subtitle: _lastWeighDate1
            ? `Última pesagem em ${_lastWeighDate1}`
            : `Calculado em ${todayBR()}`,
          sparkline: buildSparkline(pesagens, 'data_pesagem', 'peso'),
          value: temGmdGlobal ? `${gmdGlobal.toFixed(3)} kg/dia` : '---',
          change: !temGmdGlobal
            ? 'Sem pesagens'
            : gmdGlobal < 0
              ? 'Rebanho perdendo peso'
              : 'Calculado do rebanho',
          trend: 'neutral' as const,
          icon: TrendingUp,
          color: 'hsl(var(--success))',
        },
        {
          label: 'Peso Total Rebanho',
          subtitle: _lastWeighDate1
            ? `Apurado em ${_lastWeighDate1}`
            : `Inventário em ${todayBR()}`,
          sparkline: buildSparkline(pesagens, 'data_pesagem', 'peso'),
          value: pesoTotal > 0 ? `${(pesoTotal / 1000).toFixed(1)} ton` : '---',
          change: pesoTotal > 0 ? 'Soma pesagens' : 'Sem dados',
          trend: 'neutral' as const,
          icon: Scale,
          color: 'hsl(var(--brand))',
        },
        {
          label: 'Total Pesagens',
          subtitle: _lastWeighDate1
            ? `Última pesagem em ${_lastWeighDate1}`
            : 'Sem pesagens registradas',
          sparkline: buildSparkline(pesagens, 'data_pesagem', null),
          value:
            pesagensRes.count !== null && pesagensRes.count > 0 ? String(pesagensRes.count) : '---',
          change: pesagensRes.count > 0 ? 'Registros no período' : 'Sem pesagens',
          trend: 'neutral' as const,
          icon: Activity,
          color: 'hsl(var(--warning))',
        },
        {
          label: 'GMD Projetado',
          subtitle: 'Proje\u00e7\u00e3o baseada em hist\u00f3rico',
          sparkline: buildSparkline(pesagens, 'data_pesagem', 'peso'),
          value: gmdProjetado ? `${gmdProjetado.toFixed(3)} kg/dia` : '---',
          change: gmdProjetado ? 'Projeção +5% próx. ciclo' : 'Sem base de cálculo',
          trend: gmdProjetado ? ('up' as const) : ('neutral' as const),
          icon: TrendingUp,
          color: 'hsl(var(--success))',
        },
      ],
      totalCount: pesagensRes.count || 0,
    };
  } catch (error: any) {
    console.error('Error:', error);
    return { data: [], stats: [], columns, totalCount: 0 };
  }
};

// ─────────────────────────────────────────────────────────────
// Bovinocultura: Sanidade Animal
// ─────────────────────────────────────────────────────────────
export const sanidadeAnimal: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters: Record<string, unknown> = {}
) => {
  const columns = [
    { header: 'Manejo / Vacina', accessor: 'vacina' },
    { header: 'Alvo', accessor: 'targetName' },
    { header: 'Tipo', accessor: 'targetType' },
    { header: 'Lote Aplicado', accessor: 'lote' },
    { header: 'Data Manejo', accessor: 'data' },
    {
      header: 'Carência',
      accessor: (row: any) => (row.carenciaAbateDias ? `${row.carenciaAbateDias} dias` : 'Isento'),
    },
    {
      header: 'Status Consumo',
      accessor: (row: any) =>
        row.isBlocked ? `⚠️ Bloqueado (${row.diasRestantes}d)` : '✅ Liberado',
    },
  ];

  try {
    const from = (page - 1) * pageSize;
    const scope = fazendaId ? { fazenda_id: fazendaId } : { tenant_id: tenantId };
    const today = new Date();

    // ── Filtros no SERVIDOR (busca, status, tipo, período, carência, bloqueados) ──
    // Antes só a página de 12 registros era filtrada no navegador.
    const fStatus = filters.status && filters.status !== 'all' ? String(filters.status) : '';
    const fTipo = filters.tipo && filters.tipo !== 'all' ? String(filters.tipo) : '';
    // "Protocolo" já não é um tipo (SAN-05): é a ORIGEM do manejo; o filtro vira a aba de protocolos.
    const fTab = filters.tab === 'PROTOCOLOS' || fTipo.toLowerCase() === 'protocolo';
    const fStart = /^\d{4}-\d{2}-\d{2}$/.test(String(filters.dateStart ?? ''))
      ? String(filters.dateStart)
      : '';
    const fEnd = /^\d{4}-\d{2}-\d{2}$/.test(String(filters.dateEnd ?? ''))
      ? String(filters.dateEnd)
      : '';
    const fMinCar = Math.max(0, Math.floor(Number(filters.minCarencia) || 0));
    const fTerm = String(filters.searchTerm ?? '').trim();

    // O banco guarda o tipo ora em minúsculas, ora em maiúsculas (legado) — a fonte única dos
    // valores e sinônimos é src/constants/sanidade.ts (SAN-11); o filtro compara sem diferenciar caixa.
    const fTipos = fTipo && fTipo.toLowerCase() !== 'protocolo' ? valoresDoTipo(fTipo) : null;

    // Busca, bloqueados e demais filtros rodam no BANCO (sanidade_listar_filtrado): antes os ids
    // voltavam pela URL (limite de 200 por tipo / 1000 linhas / tamanho da URL).
    const listPromise = (
      supabase.rpc('sanidade_listar_filtrado', {
        p_tenant_id: tenantId,
        p_fazenda_id: fazendaId ?? null,
        p_termo: fTerm || null,
        p_apenas_bloqueados: !!filters.onlyBlocked,
        p_status: fStatus || null,
        p_tipos: fTipos,
        p_aba_protocolos: fTab,
        p_data_ini: fStart || null,
        p_data_fim: fEnd || null,
        p_min_carencia: fMinCar,
        p_hoje: toLocalISODate(today),
        p_limit: pageSize,
        p_offset: from,
      }) as unknown as Promise<any>
    ).then((res: any) => ({
      data: res.data?.rows ?? [],
      count: Number(res.data?.total ?? 0),
      error: res.error,
    }));

    const [sanidadeRes, statsRes, animalTotalRes, carenciaAtiva, calendario] = await Promise.all([
      withTimeout(listPromise),
      withTimeout(
        supabase.rpc('get_sanitary_coverage', {
          p_tenant_id: tenantId,
          p_fazenda_id: fazendaId,
        }) as unknown as Promise<any>
      ),
      withTimeout(
        supabase
          .from('animais')
          .select('id', { count: 'exact', head: true })
          .match(scope) as unknown as Promise<any>
      ),
      // Carência de ABATE no rebanho todo (não só na página de 12). Se falhar, o KPI mostra
      // "---" (indisponível) em vez de "0 em carência" — nunca um zero falso.
      fetchCarenciaAbate(tenantId, fazendaId).catch((e) => {
        console.error('[sanidade] carência de abate indisponível', e);
        return null;
      }),
      // E-05: com calendário cadastrado, a cobertura é a parte dele que está cumprida
      Promise.resolve(
        (supabase as any).rpc('sanidade_cobertura_calendario', { p_fazenda_id: fazendaId || null })
      )
        .then((r: any) =>
          Number(r?.data?.aplicaveis) > 0
            ? { total: Number(r.data.aplicaveis), pendentes: Number(r.data.pendentes) || 0 }
            : null
        )
        .catch(() => null),
    ]);

    if (sanidadeRes.error) {
      throw sanidadeRes.error;
    }

    const registros = sanidadeRes.data || [];
    const cobertura = Number(statsRes.data?.cobertura || 0);
    const aplicacoesMes = Number(statsRes.data?.aplicacoes_mes || 0);
    const custoUA = Number(statsRes.data?.custo_ua || 0);
    const totalAnimais = Number(statsRes.data?.animais_total ?? animalTotalRes.count ?? 0);
    const carenciaDisponivel = carenciaAtiva !== null;
    const animaisEmCarencia = carenciaAtiva?.animalIds.size ?? 0;
    const lotesEmCarencia = carenciaAtiva?.loteIds.size ?? 0;

    // Fetch product names since sanidade.produto stores UUIDs but lacks FK
    const uuidRegex = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
    const productIds = registros
      .map((r: any) => r.produto)
      .filter((p: string) => p && uuidRegex.test(p));
    const uniqueProductIds = [...new Set(productIds)];
    const produtosMap: Record<string, string> = {};

    if (uniqueProductIds.length > 0) {
      const prodRes = await supabase.from('produtos').select('id, nome').in('id', uniqueProductIds);
      if (prodRes.data) {
        prodRes.data.forEach((p: any) => {
          produtosMap[p.id] = p.nome;
        });
      }
    }

    const alertasCarencia = animaisEmCarencia + lotesEmCarencia;

    // "Último manejo" = o realizado mais recente; agendamentos (PENDENTE/futuros) não contam.
    const _hojeISO = toLocalISODate(new Date());
    const _realizados = registros
      .filter(
        (r: any) =>
          String(r.status ?? '').toUpperCase() === 'REALIZADO' &&
          r.data_manejo &&
          String(r.data_manejo) <= _hojeISO
      )
      .map((r: any) => String(r.data_manejo))
      .sort();
    const _lastManejoDate =
      _realizados.length > 0 ? fmtDateBR(_realizados[_realizados.length - 1]) : null;

    return {
      data: registros.map((s: any) => {
        // Data local (sem deslocamento de fuso) e carência EFETIVA (maior entre
        // carencia_dias e carencia_abate_dias) — mesma regra do romaneio no banco.
        const dataManejo = parseLocalDate(s.data_manejo) ?? new Date();
        const carenciaAbateDias = carenciaAbateEfetiva(s);
        const lib = calcLiberacaoCarencia(s.data_manejo, carenciaAbateDias, today);
        const dataLiberacao = lib?.dataLiberacao ?? dataManejo;
        const diasRestantes = lib ? Math.max(lib.diasRestantes, 0) : 0;
        const isBlocked = !!lib?.bloqueado && s.status === 'REALIZADO';
        const animal = Array.isArray(s.animais) ? s.animais[0] : s.animais;
        const lote = Array.isArray(s.lotes) ? s.lotes[0] : s.lotes;

        // Resolve product name from map, fallback to literal
        const produtoNome =
          s.produto && produtosMap[s.produto]
            ? produtosMap[s.produto]
            : s.produto || s.titulo || '---';
        const animalNomeStr = animal?.nome
          ? `${animal.nome} #${animal.brinco}`
          : animal?.brinco
            ? `#${animal.brinco}`
            : null;

        return {
          ...s,
          produto: produtoNome,
          vacina: produtoNome,
          lote: lote?.nome || '---',
          data: dataManejo.toLocaleDateString('pt-BR'),
          carenciaAbateDias,
          dataLiberacao,
          diasRestantes,
          isBlocked,
          targetName:
            animalNomeStr ||
            lote?.nome ||
            ((s as any).alvo_tipo === 'SELECAO'
              ? `Seleção (${(s as any).alvo_qtd ?? '?'} animais)`
              : 'Manejo Geral'),
          targetType: animal
            ? 'INDIVIDUAL'
            : lote
              ? 'LOTE'
              : (s as any).alvo_tipo === 'SELECAO'
                ? 'SELECAO'
                : 'GERAL',
        };
      }),
      columns,
      stats: [
        {
          label: 'Cobertura Sanitária',
          subtitle: _lastManejoDate
            ? `Último manejo em ${_lastManejoDate}`
            : `Calculado em ${todayBR()}`,
          sparkline: buildSparkline(registros, 'data_manejo', null),
          value: calendario
            ? `${(((calendario.total - calendario.pendentes) / calendario.total) * 100).toFixed(1)}%`
            : cobertura > 0
              ? `${cobertura.toFixed(1)}%`
              : totalAnimais > 0
                ? '0%'
                : '---',
          change: calendario
            ? `do calendário em dia · ${calendario.pendentes} pendência(s)`
            : cobertura > 0
              ? 'Vacinados nos últimos 12 meses'
              : 'Sem vacinas registradas',
          trend:
            cobertura >= 90
              ? ('up' as const)
              : cobertura > 0
                ? ('neutral' as const)
                : ('neutral' as const),
          icon: Activity,
          color: 'hsl(var(--success))',
        },
        {
          label: 'Aplicações (Mês)',
          subtitle: `Refer\u00eancia: ${monthYearBR()}`,
          sparkline: buildSparkline(registros, 'data_manejo', null),
          value: String(aplicacoesMes),
          change: aplicacoesMes > 0 ? 'Manejos realizados no mês' : 'Nenhum manejo no mês',
          trend: 'neutral' as const,
          icon: Scale,
          color: 'hsl(var(--brand))',
        },
        {
          label: 'Custo Sanitário / UA',
          subtitle: `Per\u00edodo: ${monthYearBR()}`,
          sparkline: buildSparkline(registros, 'data_manejo', null),
          value: custoUA > 0 ? `R$ ${custoUA.toFixed(2)}` : 'R$ 0,00',
          change: custoUA > 0 ? 'Por unidade animal' : 'Sem dados de custo',
          trend: 'neutral' as const,
          icon: Skull,
          color: 'hsl(var(--danger))',
        },
        {
          label: 'Em Carência Ativa',
          subtitle: `Abate/venda bloqueados em ${todayBR()}`,
          sparkline: buildSparkline(registros, 'data_manejo', null),
          value: carenciaDisponivel ? String(animaisEmCarencia) : '---',
          change: !carenciaDisponivel
            ? 'Indisponível: falha ao consultar a carência'
            : alertasCarencia > 0
              ? 'Animais bloqueados'
              : 'Todos liberados',
          trend: !carenciaDisponivel
            ? ('neutral' as const)
            : alertasCarencia > 0
              ? ('down' as const)
              : ('up' as const),
          icon: Activity,
          color: !carenciaDisponivel
            ? '#94a3b8'
            : alertasCarencia > 0
              ? 'hsl(var(--danger))'
              : 'hsl(var(--success))',
        },
      ],
      totalCount: sanidadeRes.count || 0,
    };
  } catch (error: any) {
    console.error('Error:', error);
    return {
      data: [],
      stats: [],
      columns,
      totalCount: 0,
      error: error?.message || 'Falha ao carregar os dados',
    };
  }
};

// ─────────────────────────────────────────────────────────────
// Bovinocultura: Manejo de Pastagens
// ─────────────────────────────────────────────────────────────
export const pastagens: ReportHandler = async (tenantId, fazendaId, page = 1, pageSize = 20) => {
  const columns = [
    { header: 'Pasto / Piquete', accessor: 'nome' },
    { header: 'Área', accessor: 'area' },
    { header: 'Capim', accessor: (row: any) => row.tipo_capim || '---' },
    {
      header: 'Capacidade UA/ha',
      accessor: (row: any) =>
        row.capacidade_ua ? `${Number(row.capacidade_ua).toFixed(1)} UA/ha` : '---',
    },
    { header: 'Lotação Atual', accessor: 'lotacao' },
    {
      header: 'Status',
      accessor: (row: any) => PASTURE_STATUS_LABEL[normalizePastureStatus(row.status || '')],
    },
  ];

  try {
    const from = (page - 1) * pageSize;
    const to = from + pageSize - 1;
    const scope = fazendaId ? { fazenda_id: fazendaId } : { tenant_id: tenantId };

    const [pastosRes, summaryRes] = await Promise.all([
      withTimeout(
        supabase
          .from('pastos')
          // Lotação vem de animais.pasto_id (mesma fonte do Remanejar/Associar),
          // não de lotes.pasto_id. Pastos excluídos (deleted_at) ficam de fora.
          .select('*, fazendas(nome), animais(peso_atual, categoria, status, deleted_at)', {
            count: 'exact',
          })
          .match(scope)
          .is('deleted_at', null)
          .order('created_at', { ascending: false })
          .range(from, to) as unknown as Promise<any>
      ),
      withTimeout(
        supabase.rpc('get_paddock_lotation_summary', {
          p_tenant_id: tenantId,
          p_fazenda_id: fazendaId,
        }) as unknown as Promise<any>
      ),
    ]);

    if (pastosRes.error) {
      throw pastosRes.error;
    }

    // Linhas: lotação em UA reais (peso/450) dos animais VIVOS (ATIVO + QUARENTENA, como no
    // resto do sistema e no resumo do banco) ligados ao pasto.
    const pastos = (pastosRes.data || []).map((p: any) => {
      const { animais, fazendas, ...rest } = p;
      const ativos = (animais || []).filter(
        (a: any) =>
          !a.deleted_at && ['ATIVO', 'QUARENTENA'].includes(String(a.status || '').toUpperCase())
      );
      const ua = ativos.reduce(
        (acc: number, a: any) => acc + uaFromPeso(a.peso_atual, a.categoria),
        0
      );
      return {
        ...rest,
        fazenda_nome: fazendas?.nome || null,
        cabecas_alocadas: ativos.length,
        ua_alocada: ua,
      };
    });

    // PCT-19: ocupação/descanso MEDIDOS, altura do capim e custo de manejo realizado (12 meses). Se as
    // migrations ainda não foram aplicadas, a lista segue sem esses campos.
    try {
      const ids = pastos.map((p: any) => p.id);
      if (ids.length > 0) {
        const desde = hojeMaisDiasBrasilia(-365);
        const [ocupRes, manejosRes] = await Promise.all([
          withTimeout(
            supabase
              .from('vw_pasto_ocupacao')
              .select(
                'pasto_id, modulo, ocupado_desde, vazio_desde, dias_ocupado, dias_descanso, dias_ocupacao_alvo, dias_descanso_alvo, altura_entrada_cm, altura_saida_cm, ultima_altura_cm, ultima_altura_em, ultima_altura_momento'
              )
              .in('pasto_id', ids) as unknown as Promise<any>
          ),
          withTimeout(
            supabase
              .from('pasto_manejos')
              .select('pasto_id, custo_total')
              .eq('tenant_id', tenantId)
              .in('pasto_id', ids)
              .gte('data_manejo', desde)
              .is('deleted_at', null) as unknown as Promise<any>
          ),
        ]);
        const ocupPorPasto = new Map<string, any>(
          ((!ocupRes.error && ocupRes.data) || []).map((o: any) => [o.pasto_id, o])
        );
        const custoPorPasto = new Map<string, number>();
        for (const m of (!manejosRes.error && manejosRes.data) || []) {
          custoPorPasto.set(
            m.pasto_id,
            (custoPorPasto.get(m.pasto_id) || 0) + Number(m.custo_total || 0)
          );
        }
        for (const p of pastos) {
          const { pasto_id: _ignorado, ...o } = ocupPorPasto.get(p.id) || {};
          Object.assign(p, o, { manutencao_realizada_12m: custoPorPasto.get(p.id) || 0 });
        }
      }
    } catch (err) {
      console.warn('[pastagens] ocupação medida indisponível:', err);
    }

    // KPIs: o RPC novo traz o total da fazenda inteira (não só desta página).
    // Se a migração ainda não foi aplicada (RPC sem `ua_total`), calcula pelas linhas.
    const summary = summaryRes.data;
    const hasNewSummary = !!summary && !summaryRes.error && summary.ua_total !== undefined;
    const sum = (fn: (p: any) => number) => pastos.reduce((acc: number, p: any) => acc + fn(p), 0);

    const pastosTotal = hasNewSummary ? Number(summary.pastos_total || 0) : pastosRes.count || 0;
    const areaTotal = hasNewSummary
      ? Number(summary.area_total || 0)
      : sum((p) => Number(p.area || 0));
    const uaTotal = hasNewSummary ? Number(summary.ua_total || 0) : sum((p) => p.ua_alocada);
    const capacidadeTotal = hasNewSummary
      ? Number(summary.capacidade_total || 0)
      : sum((p) => capacidadeTotalUA(p.area, p.capacidade_ua));
    const mediaLotacao = hasNewSummary
      ? Number(summary.media_lotacao || 0)
      : areaTotal > 0
        ? uaTotal / areaTotal
        : 0;
    const countStatus = (st: string) =>
      pastos.filter((p: any) => normalizePastureStatus(p.status || '') === st).length;
    const pastosDescanso = hasNewSummary
      ? Number(summary.pastos_descanso || 0)
      : countStatus(PASTURE_STATUS.RESTING);
    const pastosReforma = hasNewSummary
      ? Number(summary.pastos_reforma || 0)
      : countStatus(PASTURE_STATUS.RENOVATION);
    // Na seca configurada, a capacidade que vale é a reduzida (mesma regra dos cards de pasto).
    const parametrosSeca = await fetchParametrosPecuaria(tenantId);
    const naSeca = estacaoDoAno(new Date(), parametrosSeca) === 'seca';
    const capacidadeEfetiva = naSeca
      ? capacidadeTotal * fatorSeca(parametrosSeca)
      : capacidadeTotal;
    const pctCapacidade = capacidadeEfetiva > 0 ? (uaTotal / capacidadeEfetiva) * 100 : 0;

    const _lastPastoDate = pastos.length > 0 ? latestDate(pastos, 'created_at') : null;

    return {
      data: pastos.map((p: any) => ({
        ...p,
        nome: p.nome || '---',
        area: `${Number(p.area || 0).toFixed(2)} ha`,
        lotacao: p.ua_alocada > 0 ? `${p.ua_alocada.toFixed(2)} UA` : '---',
      })),
      columns,
      stats: [
        {
          label: 'Área Total Pasto',
          subtitle: _lastPastoDate ? `Atualizado em ${_lastPastoDate}` : `Cadastro em ${todayBR()}`,
          sparkline: buildSparkline(pastos, 'created_at', 'area'),
          value: areaTotal > 0 ? `${areaTotal.toFixed(0)} ha` : '---',
          change: areaTotal > 0 ? 'Cadastrado' : 'Sem pastos',
          trend: 'neutral' as const,
          icon: MapIcon,
          color: 'hsl(var(--brand))',
        },
        {
          label: 'Média Lotação',
          subtitle: _lastPastoDate
            ? `Calculado em ${_lastPastoDate}`
            : `Verificado em ${todayBR()}`,
          sparkline: buildSparkline(pastos, 'created_at', 'capacidade_ua'),
          value: pastosTotal > 0 ? `${mediaLotacao.toFixed(2)} UA/ha` : '---',
          change:
            pastosTotal === 0
              ? 'Sem pastos'
              : uaTotal > 0
                ? `${Math.round(pctCapacidade)}% da capacidade${naSeca ? ' na seca' : ''} · ${uaTotal.toFixed(1)} UA`
                : 'Sem animais alocados',
          trend: 'neutral' as const,
          icon: Activity,
          color: 'hsl(var(--success))',
        },
        {
          label: 'Pastos em Descanso',
          subtitle:
            pastosReforma > 0
              ? `${pastosReforma} em reforma · ${todayBR()}`
              : `Status em ${todayBR()}`,
          sparkline: buildSparkline(pastos, 'created_at', null),
          value: pastosTotal > 0 ? String(pastosDescanso) : '---',
          change:
            pastosTotal === 0
              ? 'Sem pastos'
              : pastosDescanso > 0
                ? `de ${pastosTotal} total`
                : 'Nenhum em descanso',
          trend: 'neutral' as const,
          icon: TrendingUp,
          color: 'hsl(var(--warning))',
        },
        {
          label: 'Capacidade Suporte',
          subtitle: _lastPastoDate
            ? `Base: dados de ${_lastPastoDate}`
            : `Calculado em ${todayBR()}`,
          sparkline: buildSparkline(pastos, 'created_at', 'capacidade_ua'),
          value: capacidadeTotal > 0 ? `${capacidadeEfetiva.toFixed(0)} UA` : '---',
          change:
            capacidadeTotal <= 0
              ? 'Sem capacidade definida'
              : naSeca
                ? `Seca (${capacidadeTotal.toFixed(0)} UA nas águas)`
                : 'Soma área × cap. UA',
          trend: 'neutral' as const,
          icon: Activity,
          color: 'hsl(var(--brand))',
        },
      ],
      totalCount: pastosRes.count || 0,
    };
  } catch (error: any) {
    console.error('Error:', error);
    // Devolve o erro: sem isso a tela mostrava "nenhum pasto" em vez de falha de carga.
    return {
      data: [],
      stats: [],
      columns,
      totalCount: 0,
      error: error?.message || 'Falha ao carregar os dados',
    };
  }
};

// ─────────────────────────────────────────────────────────────
// Bovinocultura: Confinamento
// ─────────────────────────────────────────────────────────────
export const confinamento: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters = {}
) => {
  // A aba (Ativos/Histórico) filtra NO SERVIDOR: antes o filtro era só no cliente sobre a
  // página de 12, então com >12 ativos o Histórico ficava inalcançável.
  const aba = (filters as Record<string, unknown>)?.tab;
  const columns = [
    { header: 'Curral', accessor: 'nome_curral' },
    { header: 'Lote', accessor: (row: any) => row.lotes?.nome || '---' },
    {
      header: 'Data Entrada',
      accessor: (row: any) => parseLocalDate(row.data_inicio)?.toLocaleDateString('pt-BR') ?? '---',
    },
    {
      header: 'Peso Entrada',
      accessor: (row: any) =>
        row.peso_entrada ? `${Number(row.peso_entrada).toFixed(1)} kg` : '---',
    },
    {
      header: 'Dias de cocho / meta',
      accessor: (row: any) => `${row.dof || 0} / ${row.dof_alvo || '---'} dias`,
    },
    {
      header: 'Progresso',
      accessor: (row: any) => (row.dof_alvo ? `${Number(row.progress || 0).toFixed(0)}%` : '---'),
    },
    {
      header: 'Peso Projetado',
      accessor: (row: any) =>
        row.projectedWeight ? `${Number(row.projectedWeight).toFixed(1)} kg` : '---',
    },
    {
      header: 'Diária (R$/cab/dia)',
      accessor: (row: any) => (row.cpd ? `R$ ${Number(row.cpd).toFixed(2)}` : '---'),
    },
    {
      header: 'Status',
      accessor: (row: any) =>
        row.status === 'active' || row.status === 'ativo' ? '⚡ Ativo' : '✅ Finalizado',
    },
  ];

  try {
    const from = (page - 1) * pageSize;
    const to = from + pageSize - 1;
    const scope = fazendaId ? { fazenda_id: fazendaId } : { tenant_id: tenantId };

    // Buscar confinamentos + animais confinados reais + custo diário real de nutrição
    let confQuery = supabase
      .from('confinamento')
      .select('*, lotes(id, nome)', { count: 'exact' })
      .match(scope)
      // Excluídos (soft delete) continuam visíveis pela policy global de tenant
      // (policies permissivas se somam): filtrar aqui, senão voltam como "ativos".
      .is('deleted_at', null);
    if (aba === 'HISTORICO') {
      confQuery = confQuery.eq('status', 'archived');
    } else if (aba === 'ATIVOS') {
      confQuery = confQuery.neq('status', 'archived');
    }
    const [confRes, gmdRes, ativosRes] = await Promise.all([
      withTimeout(
        confQuery
          // Ativos primeiro e ordem estável: sem ORDER BY a paginação repetia/pulava linhas.
          .order('status', { ascending: true })
          .order('data_inicio', { ascending: false })
          .order('id', { ascending: true })
          .range(from, to) as unknown as Promise<any>
      ),
      withTimeout(
        supabase.rpc('calculate_herd_gmd', {
          p_tenant_id: tenantId,
          p_fazenda_id: fazendaId,
        }) as unknown as Promise<any>
      ),
      // Todos os currais ATIVOS da unidade (sem paginação) para os KPIs: antes
      // "Currais Ativos" usava o count total (contava encerrados) e "Animais
      // Confinados" só somava a página corrente.
      withTimeout(
        supabase
          .from('confinamento')
          .select('capacidade_animais, data_inicio, lote_id')
          .match(scope)
          .is('deleted_at', null)
          .neq('status', 'archived') as unknown as Promise<any>
      ),
    ]);

    if (confRes.error) {
      throw confRes.error;
    }

    const conf = confRes.data || [];
    const ativos: any[] = ativosRes?.error ? [] : ativosRes?.data || [];
    const currAtivos = ativosRes?.error
      ? conf.filter((c: any) => c.status !== 'archived').length
      : ativos.length;
    const gmdReal = Number(gmdRes.data || 0);

    // GMD medido do próprio lote (função calculate_lotes_gmd). Se a função ainda não
    // existe no banco ou falha, segue só com a meta do planejamento e o GMD do rebanho.
    const gmdPorLote = new Map<string, number>();
    // CONF-09: o cartão "GMD dos confinados" usa TODOS os currais ativos (não só a página) e pondera
    // pelo número de animais pesados; a projeção de cada curral segue usando o GMD do próprio lote.
    const loteIdsPagina = Array.from(
      new Set(
        [...conf, ...ativos]
          .filter((c: any) => c.status !== 'archived' && c.lote_id)
          .map((c: any) => c.lote_id)
      )
    );
    let gmdConfinadosSoma = 0;
    let gmdConfinadosPesos = 0;
    if (loteIdsPagina.length > 0) {
      try {
        const r: any = await withTimeout(
          supabase.rpc('calculate_lotes_gmd', {
            p_tenant_id: tenantId,
            p_lote_ids: loteIdsPagina,
          }) as unknown as Promise<any>
        );
        if (!r.error) {
          for (const row of r.data || []) {
            // GMD negativo (lote perdendo peso) entra: antes sumia e a projeção usava a meta digitada
            if (row.gmd !== null && row.gmd !== undefined && Number.isFinite(Number(row.gmd))) {
              gmdPorLote.set(row.lote_id, Number(row.gmd));
              const pesados = Number(row.animais_pesados) || 0;
              gmdConfinadosSoma += Number(row.gmd) * pesados;
              gmdConfinadosPesos += pesados;
            }
          }
        }
      } catch (e) {
        console.error('confinamento: GMD por lote indisponível', e);
      }
    }

    const gmdConfinados = gmdConfinadosPesos > 0 ? gmdConfinadosSoma / gmdConfinadosPesos : null;

    // ── Animais REAIS do curral ───────────────────────────────────────────────────
    // Vivos (ATIVO + QUARENTENA, não excluídos) do lote vinculado. Antes contava todos os
    // animais que já passaram pelo lote (vendidos/mortos inclusive) e o check-out multiplicava
    // pela capacidade informada no check-in. `animais_base` cai na capacidade só quando o lote
    // não tem animal vivo cadastrado (e a linha avisa: `animais_estimados`).
    const loteIdsConf = Array.from(
      new Set([...conf, ...ativos].map((c: any) => c.lote_id).filter(Boolean))
    ) as string[];
    const animaisVivosPorLote = new Map<string, number>();
    // animal -> lote atual: o trato lançado por animal pode vir sem lote_id (LIVE-28).
    const loteDoAnimal = new Map<string, string>();
    for (const ids of chunk(loteIdsConf, 40)) {
      try {
        const rows = await fetchAllRows<{ id: string; lote_id: string }>(
          (from, to) =>
            supabase
              .from('animais')
              .select('id, lote_id')
              .eq('tenant_id', tenantId)
              .in('lote_id', ids)
              .is('deleted_at', null)
              .in('status', ['ATIVO', 'QUARENTENA'])
              .order('id', { ascending: true })
              .range(from, to) as any
        );
        for (const row of rows) {
          animaisVivosPorLote.set(row.lote_id, (animaisVivosPorLote.get(row.lote_id) ?? 0) + 1);
          loteDoAnimal.set(row.id, row.lote_id);
        }
      } catch (e) {
        console.error('confinamento: contagem de animais do lote indisponível', e);
      }
    }
    const animaisReaisDe = (c: any): number =>
      c.lote_id ? (animaisVivosPorLote.get(c.lote_id) ?? 0) : 0;
    const animaisBaseDe = (c: any): number => {
      const real = animaisReaisDe(c);
      return real > 0 ? real : Number(c.capacidade_animais) || 0;
    };

    const todayStr = getTodayStr();

    // Custo do ciclo. nutricao_animais guarda UMA linha por animal POR TRATO (um animal pode ter
    // vários tratos no dia), então a média das linhas NÃO é o custo por cabeça/dia. O CPD correto
    // é: soma do custo ÷ (animais × dias). Janela de 30 dias (ou desde a entrada, se mais recente)
    // por curral; a média da unidade soma custos e animal-dias dos currais ativos COM consumo
    // lançado (curral sem lançamento não puxa a média para zero).
    const d30 = new Date();
    d30.setDate(d30.getDate() - 30);
    const desde30 = `${d30.getFullYear()}-${String(d30.getMonth() + 1).padStart(2, '0')}-${String(d30.getDate()).padStart(2, '0')}`;
    const inicioMaisAntigo = [...ativos, ...conf.filter((c: any) => c.status !== 'archived')]
      .map((a: any) => String(a.data_inicio || ''))
      .filter(Boolean)
      .sort()[0];
    const desdeNutricao =
      inicioMaisAntigo && inicioMaisAntigo < desde30 ? inicioMaisAntigo : desde30;
    let nutricao: any[] = [];
    try {
      nutricao = await withTimeout(
        fetchAllRows<any>(
          (from, to) =>
            supabase
              .from('nutricao_animais')
              .select('lote_id, animal_id, valor_total_consumido, data_consumo')
              .match(scope)
              .gte('data_consumo', desdeNutricao)
              .order('data_consumo', { ascending: false })
              .order('id', { ascending: true })
              .range(from, to) as unknown as Promise<any>
        )
      );
    } catch (e) {
      console.error('confinamento: nutrição indisponível', e);
    }
    // Custo do ciclo vem do motor único de custo (PCT-14): nutrição, sanidade, reprodução, estoque,
    // maquinário e frete lançados nos animais do lote desde a entrada. Sem permissão do Financeiro
    // a função recusa e o custo do ciclo some (o CPD segue pela nutrição acima).
    let lancamentosCusto: Array<{
      lote_id: string;
      data: string;
      componente: string;
      valor: number;
    }> | null = null;
    if (loteIdsConf.length > 0 && inicioMaisAntigo) {
      try {
        const { data, error } = await supabase.rpc('custo_lotes_lancamentos', {
          p_tenant_id: tenantId,
          p_lote_ids: loteIdsConf,
          p_desde: inicioMaisAntigo,
        });
        if (error) {
          throw error;
        }
        lancamentosCusto = ((data ?? []) as any[]).map((r) => ({
          lote_id: String(r.lote_id),
          data: String(r.data),
          componente: String(r.componente),
          valor: Number(r.valor || 0),
        }));
      } catch (e) {
        // 42501 = perfil sem Financeiro: o custo some de propósito, não é falha para registrar.
        if ((e as { code?: string })?.code !== '42501') {
          console.error('confinamento: custo do ciclo indisponível', e);
        }
        lancamentosCusto = null;
      }
    }
    // Trato por animal sem lote_id: atribui ao lote em que o animal está, para o custo entrar na diária do curral.
    nutricao = nutricao.map((n: any) =>
      !n.lote_id && n.animal_id && loteDoAnimal.has(n.animal_id)
        ? { ...n, lote_id: loteDoAnimal.get(n.animal_id) }
        : n
    );
    const somaValor = (rows: any[]) =>
      rows.reduce((acc: number, n: any) => acc + Number(n.valor_total_consumido || 0), 0);
    const nutricao30 = nutricao.filter((n: any) => String(n.data_consumo) >= desde30);
    // Dias da janela do curral: de max(entrada, hoje-30) até hoje, inclusive.
    const janelaDias = (dataInicio: string | null | undefined): number => {
      const ini = dataInicio && String(dataInicio) > desde30 ? String(dataInicio) : desde30;
      return Math.max(1, (daysBetween(ini, todayStr) ?? 0) + 1);
    };
    const custoJanelaDoCurral = (c: any): number =>
      c.lote_id
        ? somaValor(
            nutricao30.filter(
              (n: any) =>
                n.lote_id === c.lote_id && String(n.data_consumo) >= String(c.data_inicio || '')
            )
          )
        : 0;
    const cpdDoCurral = (c: any): number | null => {
      const custo = custoJanelaDoCurral(c);
      const animais = animaisBaseDe(c);
      return custo > 0 && animais > 0 ? custo / (animais * janelaDias(c.data_inicio)) : null;
    };
    let cpdReal: number | null = null;
    {
      let custo = 0;
      let animalDias = 0;
      for (const c of ativos) {
        const cc = custoJanelaDoCurral(c);
        const an = animaisBaseDe(c);
        if (cc > 0 && an > 0) {
          custo += cc;
          animalDias += an * janelaDias(c.data_inicio);
        }
      }
      cpdReal = animalDias > 0 ? custo / animalDias : null;
    }

    // Animais confinados: vivos do lote; sem animal cadastrado no lote, cai na capacidade.
    const animaisConfinados = ativos.reduce((acc: number, c: any) => acc + animaisBaseDe(c), 0);

    const _lastNutricaoDate = nutricao30.length > 0 ? fmtDateBR(nutricao30[0].data_consumo) : null;
    const _lastConfDate = conf.length > 0 ? latestDate(conf, 'data_inicio') : null;

    return {
      data: conf.map((c: any) => {
        const arquivado = c.status === 'archived';
        // Datas 'YYYY-MM-DD' lidas como dia LOCAL (new Date('YYYY-MM-DD') é UTC e
        // dava 1 dia a mais/menos em GMT-3). Max(0): data_inicio futura não gera DOF.
        const fimCiclo = arquivado ? c.data_fim || todayStr : todayStr;
        const dofCalculado = Math.max(0, daysBetween(c.data_inicio, fimCiclo) ?? 0);
        // Ciclo encerrado: o DOF congela no valor realizado (dof_real do check-out),
        // em vez de continuar crescendo todo dia até "hoje".
        const dof = arquivado ? Number(c.dof_real) || dofCalculado : dofCalculado;
        const progress = c.dof_alvo ? Math.min(100, (dof / c.dof_alvo) * 100) : null;
        // Ciclo encerrado mostra o peso de saída real. Ativo projeta peso entrada +
        // dias × GMD: usa o GMD projetado do próprio curral (meta do planejamento) e,
        // só na falta dele, o GMD medido do rebanho. Antes ficava "---" sempre que não
        // havia pesagens, mesmo com o GMD projetado salvo.
        const gmdMeta = Number(c.gmd_projetado) > 0 ? Number(c.gmd_projetado) : 0;
        // Prioridade: desempenho medido do lote > meta do planejamento > GMD do rebanho.
        const gmdLote = c.lote_id ? (gmdPorLote.get(c.lote_id) ?? 0) : 0;
        let gmdProjecao = 0;
        let gmdOrigem: 'lote' | 'meta' | 'rebanho' | null = null;
        if (gmdLote > 0) {
          gmdProjecao = gmdLote;
          gmdOrigem = 'lote';
        } else if (gmdMeta > 0) {
          gmdProjecao = gmdMeta;
          gmdOrigem = 'meta';
        } else if (gmdReal > 0) {
          gmdProjecao = gmdReal;
          gmdOrigem = 'rebanho';
        }
        const projectedWeight = arquivado
          ? c.peso_final
            ? Number(c.peso_final)
            : null
          : c.peso_entrada && gmdProjecao > 0
            ? Number(c.peso_entrada) + dof * gmdProjecao
            : null;
        // Dias acima da meta de DOF (o `progress` é limitado a 100% e escondia o atraso).
        const diasAtraso =
          !arquivado && c.dof_alvo && dof > Number(c.dof_alvo) ? dof - Number(c.dof_alvo) : 0;
        // CPD do curral: consumo do lote dele nos últimos 30 dias; sem consumo
        // lançado para o lote, usa a média da unidade (cpdOrigem avisa qual).
        const cpdLote = cpdDoCurral(c) ?? undefined;
        const cpd = cpdLote ?? cpdReal;
        // Custo realmente lançado para o lote durante o ciclo, do motor único de custo.
        const custoDoCiclo = (componentes?: string[]): number | null => {
          if (arquivado || !c.lote_id || lancamentosCusto === null) {
            return null;
          }
          return lancamentosCusto
            .filter(
              (l) =>
                l.lote_id === c.lote_id &&
                l.data >= String(c.data_inicio || '') &&
                (!componentes || componentes.includes(l.componente))
            )
            .reduce((acc, l) => acc + l.valor, 0);
        };
        const custoNutricao = custoDoCiclo(['NUTRICAO']);
        const custoSanidade = custoDoCiclo(['SANIDADE']);
        const custoAcumulado = custoDoCiclo();
        return {
          ...c,
          dof,
          progress,
          projectedWeight,
          diasAtraso,
          cpd,
          gmdOrigem: arquivado ? null : gmdOrigem,
          gmd_atual: gmdLote > 0 ? Number(gmdLote.toFixed(2)) : null,
          cpdOrigem: cpdLote !== undefined ? 'lote' : cpdReal !== null ? 'unidade' : null,
          custoAcumulado,
          custoNutricao,
          custoSanidade,
          animais_reais: arquivado ? null : animaisReaisDe(c),
          animais_base: arquivado ? null : animaisBaseDe(c),
          animais_estimados: arquivado ? false : animaisReaisDe(c) === 0,
          status: c.status || 'active',
        };
      }),
      columns,
      stats: [
        {
          label: 'Animais Confinados',
          subtitle: _lastConfDate
            ? `Entrada mais recente: ${_lastConfDate}`
            : `Inventário em ${todayBR()}`,
          sparkline: buildSparkline(conf, 'data_inicio', null),
          value: animaisConfinados > 0 ? String(animaisConfinados) : '---',
          change:
            currAtivos > 0
              ? `Em ${currAtivos} ${currAtivos === 1 ? 'curral ativo' : 'currais ativos'}`
              : 'Sem animais',
          trend: 'neutral' as const,
          icon: Beef,
          color: 'hsl(var(--brand))',
        },
        {
          label: 'GMD dos confinados',
          subtitle: 'Só os animais dos currais ativos',
          sparkline: buildSparkline(conf, 'data_inicio', null),
          value: gmdConfinados !== null ? `${gmdConfinados.toFixed(3)} kg/dia` : '---',
          change:
            gmdConfinados === null
              ? 'Sem pesagens nos currais'
              : gmdConfinados < 0
                ? 'Confinados perdendo peso'
                : 'Média ponderada por animal pesado',
          trend:
            gmdConfinados === null || gmdConfinados === 0
              ? ('neutral' as const)
              : gmdConfinados > 0
                ? ('up' as const)
                : ('down' as const),
          icon: TrendingUp,
          color: 'hsl(var(--success))',
        },
        {
          label: 'Diária (R$/cab/dia)',
          subtitle: _lastNutricaoDate
            ? `Última nutrição: ${_lastNutricaoDate}`
            : 'Sem registro de nutrição',
          sparkline: buildSparkline(nutricao30, 'data_consumo', 'valor_total_consumido'),
          value: cpdReal ? `R$ ${cpdReal.toFixed(2)}` : '---',
          change: cpdReal ? 'Média por cabeça/dia, 30 dias' : 'Sem nutrição registrada',
          trend: 'neutral' as const,
          icon: Activity,
          color: 'hsl(var(--warning))',
        },
        {
          label: 'Currais Ativos',
          subtitle: `Status em ${todayBR()}`,
          sparkline: buildSparkline(conf, 'data_inicio', null),
          value: currAtivos > 0 ? String(currAtivos) : '---',
          change: currAtivos > 0 ? 'Em operação' : 'Sem confinamento',
          trend: 'neutral' as const,
          icon: Scale,
          color: 'hsl(var(--brand))',
        },
      ],
      totalCount: confRes.count || 0,
    };
  } catch (error: any) {
    console.error('Error:', error);
    return {
      data: [],
      stats: [],
      columns,
      totalCount: 0,
      error: error?.message || 'Falha ao carregar os dados',
    };
  }
};

// ─────────────────────────────────────────────────────────────
// Bovinocultura: Dashboard Overview (KPIs + Fila Operacional)
// ─────────────────────────────────────────────────────────────
export const dashboardOverview: ReportHandler = async (tenantId, fazendaId) => {
  try {
    const today = hojeBrasilia();

    const [resumoRes, gmdRes, healthRes, lotacaoRes, pesagensRes, manejosPendentesRes] =
      await Promise.all([
        // Rebanho NA fazenda (ATIVO + QUARENTENA, sem excluídos/vendidos/abatidos) e
        // animais em carência de ABATE — regra única no servidor (mesma do romaneio).
        withTimeout(
          supabase.rpc('get_dashboard_resumo', {
            p_tenant_id: tenantId,
            p_fazenda_id: fazendaId ?? null,
          }) as unknown as Promise<any>
        ),
        withTimeout(
          supabase.rpc('calculate_herd_gmd', {
            p_tenant_id: tenantId,
            p_fazenda_id: fazendaId,
          }) as unknown as Promise<any>
        ),
        withTimeout(
          lerTudo<any>(
            applyScope(
              supabase
                .from('sanidade')
                .select(
                  'data_manejo, carencia_dias, carencia_abate_dias, carencia_leite_dias, status'
                )
                .eq('status', 'REALIZADO')
                .gte('data_manejo', hojeMaisDiasBrasilia(-60)),
              tenantId,
              fazendaId
            ).order('id')
          ) as Promise<any>
        ),
        withTimeout(
          supabase.rpc('get_paddock_lotation_summary', {
            p_tenant_id: tenantId,
            p_fazenda_id: fazendaId,
          }) as unknown as Promise<any>
        ),
        withTimeout(
          applyScope(
            supabase
              .from('pesagens')
              .select('peso, data_pesagem')
              .gte('data_pesagem', hojeMaisDiasBrasilia(-30)),
            tenantId,
            fazendaId
          ) as unknown as Promise<any>
        ),
        // Manejos agendados reais (status PENDENTE ou AGENDADO com data >= hoje)
        withTimeout(
          applyScope(
            supabase
              .from('sanidade')
              .select('id, produto, titulo, lotes:lote_id(nome), data_manejo, tipo')
              .in('status', ['PENDENTE', 'AGENDADO'])
              .gte('data_manejo', today)
              .order('data_manejo', { ascending: true })
              .limit(10),
            tenantId,
            fazendaId
          ) as unknown as Promise<any>
        ),
      ]);

    // Se a RPC ainda não existe no banco (migration 20261206160000 não aplicada) ou falhou,
    // o estoque cai para a contagem direta COM os filtros certos e a carência fica
    // indisponível ("---") — nunca mais um número inflado sem aviso.
    let resumo: {
      cabecas: number;
      ativos: number;
      quarentena: number;
      carencia_animais: number;
    } | null = resumoRes.error || !resumoRes.data ? null : resumoRes.data;
    if (!resumo) {
      console.warn(
        '[dashboardOverview] get_dashboard_resumo indisponível:',
        resumoRes.error?.message
      );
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
      resumo = fallback.error
        ? null
        : { cabecas: fallback.count || 0, ativos: 0, quarentena: 0, carencia_animais: NaN };
    }
    const carenciaDisponivel = !!resumo && Number.isFinite(Number(resumo.carencia_animais));
    const activeWithdrawals = carenciaDisponivel ? Number(resumo!.carencia_animais) : 0;
    const animalCount = Number(resumo?.cabecas || 0);
    const quarentenaCount = Number(resumo?.quarentena || 0);
    const gmdGlobal = Number(gmdRes.data || 0);
    const avgLotation = Number(lotacaoRes.data?.media_lotacao || 0);

    const _lastWeighDateOv =
      pesagensRes.data?.length > 0 ? latestDate(pesagensRes.data, 'data_pesagem') : null;
    const _lastHealthDateOv =
      healthRes.data?.length > 0 ? latestDate(healthRes.data, 'data_manejo') : null;

    // Fila operacional: manejos agendados reais
    const manejosPendentes = (manejosPendentesRes.data || []).map((m: any, i: number) => {
      const dataManejo = m.data_manejo ? new Date(m.data_manejo) : null;
      const diffDays = dataManejo
        ? Math.ceil((dataManejo.getTime() - new Date().getTime()) / 86400000)
        : null;
      const lote = Array.isArray(m.lotes) ? m.lotes[0] : m.lotes;
      return {
        id: m.id || String(i),
        type: m.tipo || 'MANEJO',
        title: m.produto || m.titulo || 'Manejo Agendado',
        target: lote?.nome || 'Rebanho Geral',
        date: dataManejo
          ? diffDays === 0
            ? 'Hoje'
            : diffDays === 1
              ? 'Amanhã'
              : `em ${diffDays} dias`
          : '---',
        priority: diffDays !== null && diffDays <= 1 ? 'high' : 'medium',
      };
    });

    return {
      data: manejosPendentes,
      stats: [
        {
          label: 'Rebanho (cabeças)',
          subtitle: `Inventário em ${todayBR()}`,
          value: animalCount > 0 ? `${animalCount.toLocaleString('pt-BR')} Cabeças` : '---',
          change:
            animalCount > 0
              ? quarentenaCount > 0
                ? `${quarentenaCount} em quarentena`
                : 'Na fazenda agora'
              : 'Sem animais',
          trend: 'neutral' as const,
          icon: Beef,
          color: '#10b981',
          periodLabel: 'Total em Pátio',
        },
        {
          label: 'GMD Médio (Rebanho)',
          subtitle: _lastWeighDateOv
            ? `Última pesagem em ${_lastWeighDateOv}`
            : gmdGlobal !== 0
              ? 'Média do histórico'
              : 'Sem pesagens registradas',
          value: gmdGlobal !== 0 ? `${gmdGlobal.toFixed(3)} kg/dia` : '---',
          change:
            gmdGlobal < 0
              ? 'Rebanho perdendo peso'
              : gmdGlobal > 0
                ? 'Performance global'
                : 'Sem pesagens',
          trend:
            gmdGlobal > 0
              ? ('up' as const)
              : gmdGlobal < 0
                ? ('down' as const)
                : ('neutral' as const),
          icon: TrendingUp,
          color: '#3b82f6',
          periodLabel: 'Calculado de pesagens',
        },
        {
          label: 'Taxa de Lotação',
          subtitle: `Verificado em ${todayBR()}`,
          value: avgLotation > 0 ? `${avgLotation.toFixed(2)} UA/ha` : '---',
          change: avgLotation > 0 ? 'Pressão de pastejo' : 'Sem dados de pasto',
          trend: 'neutral' as const,
          icon: MapIcon,
          color: '#f59e0b',
          periodLabel: 'Capacidade Suporte',
        },
        {
          label: 'Animais em Carência',
          subtitle: _lastHealthDateOv
            ? `Último manejo em ${_lastHealthDateOv}`
            : `Status em ${todayBR()}`,
          value: carenciaDisponivel ? String(activeWithdrawals) : '---',
          change: !carenciaDisponivel
            ? 'Indisponível'
            : activeWithdrawals > 0
              ? 'Abate bloqueado'
              : 'Todos liberados',
          trend: !carenciaDisponivel
            ? ('neutral' as const)
            : activeWithdrawals > 0
              ? ('down' as const)
              : ('up' as const),
          icon: Activity,
          color: !carenciaDisponivel ? '#94a3b8' : activeWithdrawals > 0 ? '#ef4444' : '#10b981',
          periodLabel: 'Carência de abate',
        },
      ],
      columns: [],
      totalCount: manejosPendentes.length,
    };
  } catch (error) {
    console.error('[dashboardOverview] Critical Failure:', error);
    return { data: [], stats: [], columns: [], totalCount: 0 };
  }
};

// ─────────────────────────────────────────────────────────────
// Bovinocultura: Gestão de Dietas
// ─────────────────────────────────────────────────────────────
export const dietas: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters
) => {
  const columns = [
    { header: 'Nome da Dieta', accessor: 'nome' },
    { header: 'Tipo', accessor: 'tipo' },
    {
      header: 'Custo/kg Natural',
      accessor: (row: any) =>
        row.custo_por_kg ? `R$ ${Number(row.custo_por_kg).toFixed(2)}` : '---',
    },
    {
      header: 'MS %',
      accessor: (row: any) => (row.percentual_ms ? `${row.percentual_ms}%` : '---'),
    },
    {
      header: 'Custo/kg MS',
      accessor: (row: any) => (row.custoMS ? `R$ ${Number(row.custoMS).toFixed(2)}` : '---'),
    },
  ];

  try {
    const from = (page - 1) * pageSize;
    const to = from + pageSize - 1;
    const scope = fazendaId ? { fazenda_id: fazendaId } : { tenant_id: tenantId };

    // ── Filtros da tela (aplicados no servidor, antes de paginar) ─────────
    // Antes a tela filtrava só as 12 dietas da página atual: a busca não achava
    // dietas das outras páginas e o contador/paginação ficavam errados.
    const f = (filters || {}) as {
      search?: string;
      status?: string;
      tipo?: string;
      onlyActive?: boolean;
      minMS?: number;
      maxCostMS?: number;
      ingredients?: string[];
    };
    const busca = String(f.search || '')
      .replace(/[%_,()*\\]/g, ' ')
      .trim();
    const minMS = Number(f.minMS) || 0;
    const maxCostMS = f.maxCostMS === undefined ? 100 : Number(f.maxCostMS);
    const ingFiltro = Array.isArray(f.ingredients) ? f.ingredients : [];
    // Custo/kg MS é calculado (custo ÷ MS) e ingredientes é JSON: esses dois
    // filtros são aplicados em memória sobre até 1000 dietas (e só então paginados).
    const filtraNoCliente = maxCostMS < 100 || ingFiltro.length > 0;

    const nomeIng = (i: any) => (typeof i === 'string' ? i : i?.nome);
    const enriquecer = (d: any) => {
      const ms = d.percentual_ms ? d.percentual_ms / 100 : 0.88;
      const custoMS = d.custo_por_kg && ms > 0 ? Number(d.custo_por_kg) / ms : null;
      return { ...d, percMS: d.percentual_ms || null, custoMS };
    };

    // ── Query principal (obrigatória) ─────────────────────────────────────
    let q = supabase
      .from('dietas')
      .select('*', { count: 'exact' })
      .match(scope)
      // A 2ª policy de RLS (isolamento global) é permissiva e não filtra
      // deleted_at: sem isto, dietas excluídas continuam aparecendo na lista.
      .is('deleted_at', null)
      // A aba Dietas mostra só formulações (tipo nulo conta como formulação).
      .or('tipo.is.null,tipo.neq.MATERIA_PRIMA');
    if (busca) {
      q = q.ilike('nome', `%${busca}%`);
    }
    if (f.status && f.status !== 'all') {
      q = q.eq('status', f.status);
    }
    if (f.tipo && f.tipo !== 'all') {
      q = q.eq('tipo', f.tipo);
    }
    if (f.onlyActive) {
      q = q.eq('status', 'active');
    }
    if (minMS > 0) {
      q = q.gte('percentual_ms', minMS);
    }
    // Ordem estável: sem ela a paginação do PostgREST pode repetir/pular linhas.
    q = q.order('nome', { ascending: true }).order('id', { ascending: true });
    q = filtraNoCliente ? q.limit(1000) : q.range(from, to);

    const { data, count, error } = await withTimeout(q as unknown as Promise<any>);
    if (error) {
      throw error;
    }

    let dietasData = (await aplicarCustoAtual(supabase, data || [])).map(enriquecer);
    let totalFiltrado = count || 0;
    if (filtraNoCliente) {
      dietasData = dietasData.filter((d: any) => {
        const okCusto = maxCostMS >= 100 || (d.custoMS || 0) <= maxCostMS;
        const okIng =
          ingFiltro.length === 0 ||
          (Array.isArray(d.ingredientes) &&
            d.ingredientes.some((i: any) => ingFiltro.includes(nomeIng(i))));
        return okCusto && okIng;
      });
      totalFiltrado = dietasData.length;
      dietasData = dietasData.slice(from, to + 1);
    }

    // ── Visão geral (sem filtros): KPIs e lista de ingredientes ───────────
    // Os KPIs descrevem a carteira de dietas, não a página/filtro corrente.
    const { data: visaoRows, count: totalDietas } = await withTimeout(
      supabase
        .from('dietas')
        .select(
          'id, nome, tipo, status, percentual_ms, custo_por_kg, consumo_esperado, consumo_unidade, versao, ingredientes, created_at',
          {
            count: 'exact',
          }
        )
        .match(scope)
        .is('deleted_at', null)
        .or('tipo.is.null,tipo.neq.MATERIA_PRIMA')
        .order('id', { ascending: true })
        .limit(1000) as unknown as Promise<any>
    ).then((r: any) => ({ data: r.data || [], count: r.count || 0 }));

    const visao: any[] = (await aplicarCustoAtual(supabase, visaoRows || [])).map(enriquecer);
    const ultimoCadastro = visao.reduce<string | null>(
      (max, d) => (d.created_at && (!max || d.created_at > max) ? d.created_at : max),
      null
    );
    const _lastDietDate = ultimoCadastro ? fmtDateBR(ultimoCadastro) : null;
    // Custo médio só das dietas liberadas (o rótulo do KPI diz "dietas ativas").
    const dietasComCusto = visao.filter((d: any) => d.custoMS && d.status === 'active');
    const custoMedioKgMS =
      dietasComCusto.length > 0
        ? dietasComCusto.reduce((a: number, d: any) => a + d.custoMS, 0) / dietasComCusto.length
        : null;
    const ingredientesDisponiveis = Array.from(
      new Set(
        visao.flatMap((d: any) =>
          (Array.isArray(d.ingredientes) ? d.ingredientes : []).map(nomeIng).filter(Boolean)
        )
      )
    ).sort() as string[];

    // ── Conversão alimentar, consumo de MS e suplemento: calculados no servidor ─
    // (get_nutricao_indicadores: só dieta total entra na CA, com intervalo e cobertura mínimos).
    // Se a consulta falhar, os dois primeiros cartões continuam valendo.
    // NUT-10: diária média por cabeça (30 dias), ponderada por animal-dia. Sem a função, o cartão cai na média das dietas.
    const indicadoresLotePromise = withTimeout(
      (supabase as any).rpc('get_nutricao_indicadores_lote', {
        p_tenant_id: tenantId,
        p_fazenda_id: fazendaId ?? null,
        p_dias: 30,
      }) as Promise<any>
    )
      .then((r: any) =>
        r.error ? null : (r.data as { diaria_media: number | null; animal_dias: number } | null)
      )
      .catch(() => null);
    const [indicadores, { caLimites }] = await Promise.all([
      withTimeout(
        (supabase as any).rpc('get_nutricao_indicadores', {
          p_tenant_id: tenantId,
          p_fazenda_id: fazendaId ?? null,
        }) as Promise<any>
      )
        .then((r: any) => {
          if (r.error) {
            console.error('[dietas] indicadores de nutrição indisponíveis', r.error);
          }
          return r.error ? null : ((r.data as IndicadoresNutricao) ?? null);
        })
        .catch(() => null),
      // Limites de CA configurados pela fazenda (mesmos do simulador).
      fetchParametrosPecuaria(tenantId),
    ]);

    const indicadoresLote = await indicadoresLotePromise;

    return {
      data: dietasData,
      columns,
      totalCount: totalFiltrado,
      meta: {
        ingredientes: ingredientesDisponiveis,
        // Todas as dietas liberadas (o simulador comparava só as 12 da página).
        dietasSimulador: visao
          .filter((d: any) => d.status === 'active')
          .sort((a: any, b: any) =>
            String(a.nome || '').localeCompare(String(b.nome || ''), 'pt-BR')
          ),
      },
      stats: [
        {
          label: 'Dietas Formuladas',
          subtitle: _lastDietDate
            ? `Último cadastro em ${_lastDietDate}`
            : `Cadastro em ${todayBR()}`,
          sparkline: buildSparkline(visao, 'created_at', null),
          value: totalDietas > 0 ? String(totalDietas) : '0',
          change: totalDietas > 0 ? 'Cadastradas' : 'Nenhuma dieta',
          trend: 'neutral' as const,
          icon: Activity,
          color: 'hsl(var(--brand))',
        },
        indicadoresLote?.diaria_media != null
          ? {
              label: 'Diária média (R$/cab/dia)',
              subtitle: 'Últimos 30 dias, por animal-dia',
              sparkline: [],
              value: `R$ ${Number(indicadoresLote.diaria_media).toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`,
              change: `${Number(indicadoresLote.animal_dias).toLocaleString('pt-BR')} animal-dias tratados`,
              trend: 'neutral' as const,
              icon: Scale,
              color: 'hsl(var(--warning))',
            }
          : {
              label: 'Custo Médio/kg MS',
              subtitle: _lastDietDate ? `Base: ${_lastDietDate}` : `Período: ${monthYearBR()}`,
              sparkline: buildSparkline(visao, 'created_at', 'custo_por_kg'),
              value: custoMedioKgMS ? `R$ ${custoMedioKgMS.toFixed(2)}` : 'Sem custo',
              change: custoMedioKgMS ? 'Média das dietas ativas' : 'Cadastrar custo nas dietas',
              trend: 'neutral' as const,
              icon: Scale,
              color: 'hsl(var(--warning))',
            },
        {
          label: 'Conversão Alimentar (CA)',
          ...cartaoConversao(indicadores, caLimites),
          sparkline: [],
          icon: TrendingUp,
          color: 'hsl(var(--success))',
        },
        {
          label: 'Consumo de MS (dieta total)',
          ...cartaoConsumoMs(indicadores),
          sparkline: [],
          icon: Activity,
          color: 'hsl(var(--brand))',
        },
        {
          label: 'Suplemento a Pasto',
          ...cartaoSuplemento(indicadores),
          sparkline: [],
          icon: Activity,
          color: 'hsl(var(--info))',
        },
      ],
    };
  } catch (error: any) {
    console.error('[dietas handler]', error);
    return {
      data: [],
      stats: [],
      columns,
      totalCount: 0,
      error: error?.message || 'Falha ao carregar as dietas',
    };
  }
};

// ─────────────────────────────────────────────────────────────
// Bovinocultura: Gestão de Animais
// ─────────────────────────────────────────────────────────────
/**
 * Animais VIVOS em carência de ABATE — regra ÚNICA do banco (mesma do romaneio e do confinamento),
 * resolvida pela RPC get_animais_em_carencia: só manejo REALIZADO, vale o maior entre carencia_dias
 * e carencia_abate_dias, e o alvo é o animal direto > animais de sanidade_animais > lote legado
 * (o próprio banco já expande o lote legado em animais, por isso `loteIds` volta sempre vazio).
 *
 * Pagina com .range() (sem o corte de 1000 linhas) e PROPAGA o erro: antes um catch silencioso
 * devolvia "ninguém em carência" quando a consulta falhava, e o sistema liberava animal bloqueado.
 */
export async function fetchCarenciaAbate(
  tenantId: string,
  fazendaId?: string | null
): Promise<{ animalIds: Set<string>; loteIds: Set<string> }> {
  const rows = await fetchAllRows<{ animal_id: string }>(
    (from, to) =>
      supabase
        .rpc('get_animais_em_carencia', {
          p_tenant_id: tenantId,
          p_fazenda_id: fazendaId || null,
        })
        .range(from, to) as any
  );
  return {
    animalIds: new Set(rows.map((r) => r.animal_id)),
    loteIds: new Set<string>(),
  };
}

export const animais: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters: Record<string, unknown> = {}
) => {
  const columns = [
    { header: 'Brinco', accessor: 'brinco' },
    { header: 'Raça', accessor: 'raca' },
    {
      header: 'Sexo',
      accessor: (row: any) =>
        row.sexo === 'M' ? 'Macho' : row.sexo === 'F' ? 'Fêmea' : row.sexo || '---',
    },
    { header: 'Lote', accessor: 'lote' },
    {
      header: 'Peso Atual',
      accessor: (row: any) => (row.peso_atual ? `${Number(row.peso_atual).toFixed(1)} kg` : '---'),
    },
    {
      header: 'Carência Sanitária',
      accessor: (row: any) => (row.isSanitaryBlocked ? '⚠️ Bloqueado' : '✅ Liberado'),
    },
    { header: 'Status', accessor: 'status' },
  ];

  try {
    const from = (page - 1) * pageSize;
    const to = from + pageSize - 1;

    // ── Server-side filters ───────────────────────────────────────────────
    // Mesmos filtros para a consulta da página e para a pré-busca por categoria.
    const aplicarFiltrosBase = (q: any) => {
      let r = applyScope(q, tenantId, fazendaId);
      // Status filter: normalize case (Ativo = ATIVO)
      // REB-20: abas por grupo de status (lista) — "No rebanho", "Saídas", etc.
      if (Array.isArray(filters.statusList) && (filters.statusList as string[]).length > 0) {
        r = r.in('status', filters.statusList as string[]);
      } else if (filters.status && filters.status !== 'all') {
        const statusVal = String(filters.status);
        if (statusVal === 'Ativo' || statusVal === 'ATIVO') {
          r = r.in('status', ['Ativo', 'ATIVO']);
        } else {
          r = r.eq('status', statusVal);
        }
      }
      if (filters.sexo && filters.sexo !== 'all') {
        r = r.eq('sexo', String(filters.sexo));
      }
      if (Array.isArray(filters.racas) && (filters.racas as string[]).length > 0) {
        r = r.in('raca', filters.racas as string[]);
      }
      if (filters.minWeight && Number(filters.minWeight) > 0) {
        r = r.gte('peso_atual', Number(filters.minWeight));
      }
      if (filters.lote && filters.lote !== 'all') {
        r = r.eq('lote_id', String(filters.lote));
      }
      // REB-39: perguntas do dia — sem lote, sem pasto, pasto, idade, peso máximo, origem, finalidade, sem pesar há N dias
      if (filters.semLote === true) {
        r = r.is('lote_id', null);
      }
      if (filters.semPasto === true) {
        r = r.is('pasto_id', null);
      }
      if (filters.pasto && filters.pasto !== 'all') {
        r = r.eq('pasto_id', String(filters.pasto));
      }
      if (Number(filters.idadeMin) > 0) {
        r = r.gte('computed_age_months', Number(filters.idadeMin));
      }
      if (Number(filters.idadeMax) > 0) {
        r = r.lte('computed_age_months', Number(filters.idadeMax));
      }
      if (Number(filters.maxWeight) > 0) {
        r = r.lte('peso_atual', Number(filters.maxWeight));
      }
      if (filters.origem && filters.origem !== 'all') {
        r = r.ilike('origem', `${String(filters.origem)}%`);
      }
      if (filters.finalidade && filters.finalidade !== 'all') {
        r = r.ilike('finalidade', `${String(filters.finalidade)}%`);
      }
      if (Number(filters.semPesagemDias) > 0) {
        const corte = new Date(Date.now() - Number(filters.semPesagemDias) * 86400000)
          .toISOString()
          .slice(0, 10);
        r = r.or(`data_ultima_pesagem.is.null,data_ultima_pesagem.lt.${corte}`);
      }
      // "Ocultar em carência": a view calcula em_carencia_abate (mesma regra do romaneio) e o
      // filtro roda NO BANCO — antes montava um `not.in` com todos os uuids bloqueados, que
      // estoura o limite da URL com algumas centenas de animais.
      if (filters.sanidadeOk === true) {
        r = r.eq('em_carencia_abate', false);
      }
      return r;
    };

    // Termo de busca (brinco, RFID, raça ou categoria). Entra numa string de
    // filtro do PostgREST: vírgula, parênteses e curingas quebram a sintaxe (ou
    // injetam condições) — remove-os antes.
    const term = String(filters.searchTerm ?? '')
      .trim()
      .replace(/[,()%*\\:"']/g, ' ')
      .replace(/\s+/g, ' ')
      .trim();

    // A categoria mostrada na tela é RECALCULADA (idade/peso/castração/partos);
    // a coluna gravada envelhece (uma "Novilha" de 3 anos já é "Vaca"). Quando o
    // termo casa com o nome de uma categoria, a busca decide pela categoria
    // exibida, não pela gravada.
    const termoNorm = normalizarTexto(term);
    const categoriaBuscada =
      termoNorm.length >= 3 &&
      CATEGORIAS_CALCULADAS.some((c) => normalizarTexto(c).includes(termoNorm));
    let idsDaPagina: string[] | null = null;
    let totalPorCategoria = 0;

    let animaisQuery = supabase
      .from('vw_animais_metricas_dashboard')
      .select('*, lotes(nome)', { count: 'exact' });
    animaisQuery = aplicarFiltrosBase(animaisQuery);

    if (categoriaBuscada) {
      const candidatos = await fetchAllRows<any>(
        (f, t) =>
          aplicarFiltrosBase(
            supabase
              .from('vw_animais_metricas_dashboard')
              .select(
                'id, brinco, raca, brinco_eletronico, sexo, categoria, categoria_manual, castrado, partos, finalidade, peso_atual, peso_inicial, computed_weight, computed_age_months, data_nascimento, created_at'
              )
          )
            .order('created_at', { ascending: false })
            .order('id')
            .range(f, t) as any,
        1000,
        20000
      );
      const casaTexto = (v: unknown) => normalizarTexto(v).includes(termoNorm);
      // Limites de boi gordo/vaca da fazenda: a busca por categoria tem que casar com o que a tela mostra
      const limitesCat = await fetchParametrosPecuaria(tenantId);
      const casados = candidatos.filter(
        (r) =>
          casaTexto(r.brinco) ||
          casaTexto(r.raca) ||
          casaTexto(r.brinco_eletronico) ||
          casaTexto(categoriaExibidaDaLinha(r, limitesCat))
      );
      totalPorCategoria = casados.length;
      idsDaPagina = casados.slice(from, to + 1).map((r) => r.id);
      // .in com lista vazia não é válido no PostgREST: força zero linhas.
      animaisQuery = animaisQuery.in(
        'id',
        idsDaPagina.length > 0 ? idsDaPagina : ['00000000-0000-0000-0000-000000000000']
      );
    } else if (term) {
      // REB-39: a busca também procura o nome do animal, o número oficial e o nome do lote
      let loteIds: string[] = [];
      if (term.length >= 2) {
        const { data: lotesAchados } = await applyScope(
          supabase.from('lotes').select('id').is('deleted_at', null).ilike('nome', `%${term}%`),
          tenantId,
          fazendaId
        ).limit(50);
        loteIds = (lotesAchados ?? []).map((l: any) => l.id);
      }
      animaisQuery = animaisQuery.or(
        `brinco.ilike.%${term}%,raca.ilike.%${term}%,categoria.ilike.%${term}%,brinco_eletronico.ilike.%${term}%,nome.ilike.%${term}%,id_oficial.ilike.%${term}%${
          loteIds.length > 0 ? `,lote_id.in.(${loteIds.join(',')})` : ''
        }`
      );
    }

    // REB-39: ordem escolhida nos cabeçalhos (sempre com desempate por id, para a paginação não repetir linha)
    const COLUNAS_ORDEM: Record<string, string> = {
      brinco: 'brinco',
      peso: 'computed_weight',
      idade: 'computed_age_months',
      gmd: 'computed_gmd',
      dias: 'computed_days_on_farm',
      saida: 'baixa_data',
      cadastro: 'created_at',
    };
    const ordem = filters.orderBy as { key?: string; dir?: string } | undefined;
    const colunaOrdem = (ordem?.key && COLUNAS_ORDEM[ordem.key]) || 'created_at';
    const ascendente = ordem?.key ? ordem.dir !== 'desc' : false;
    const ordenar = (q: any) =>
      q.order(colunaOrdem, { ascending: ascendente, nullsFirst: false }).order('id');

    const [dataRes, statsRes, gmdRes] = await Promise.all([
      withTimeout(
        (idsDaPagina
          ? ordenar(animaisQuery)
          : ordenar(animaisQuery).range(from, to)) as unknown as Promise<any>
      ),
      withTimeout(
        supabase.rpc('get_animal_stats', {
          p_tenant_id: tenantId,
          p_fazenda_id: fazendaId,
        }) as unknown as Promise<any>
      ),
      withTimeout(
        supabase.rpc('calculate_herd_gmd', {
          p_tenant_id: tenantId,
          p_fazenda_id: fazendaId,
        }) as unknown as Promise<any>
      ),
    ]);

    if (dataRes.error) {
      throw dataRes.error;
    }

    // "Total Rebanho" é o rebanho vivo do tenant/fazenda (não a contagem filtrada
    // pela aba/busca). get_animal_stats ≥ migração 4 devolve total_live; antes
    // dela cai na contagem filtrada.
    const filteredCount = idsDaPagina ? totalPorCategoria : dataRes.count || 0;
    const totalAnimals = Number(statsRes.data?.total_live ?? filteredCount);
    const activeAnimals = Number(statsRes.data?.active || 0);
    const quarantineAnimals = Number(statsRes.data?.quarantine || 0);
    const aChegar = Number(statsRes.data?.arriving || 0);
    const deadAnimals = Number(statsRes.data?.dead || 0);
    const soldAnimals = Number(statsRes.data?.sold || 0);
    const slaughteredAnimals = Number(statsRes.data?.slaughtered || 0);
    const discardedAnimals = Number(statsRes.data?.discarded || 0);
    const lostAnimals = Number(statsRes.data?.lost || 0);
    const totalSaidas =
      deadAnimals + soldAnimals + slaughteredAnimals + discardedAnimals + lostAnimals;
    const gmdGlobal = Number(gmdRes.data || 0);

    // ── Peso Médio: usar RPC se disponível; fallback JS excluindo zeros ─────
    // Bug fix: avg_weight from RPC may include animals with peso=0 (no weighing)
    // Correct: compute from page data rows with peso > 0 as JS fallback
    const rpcAvgWeight = Number(statsRes.data?.avg_weight || 0);
    const pageRows: any[] = dataRes.data || [];
    // CPA-10: a view do painel não traz brinco_provisorio; busca só os da página (1 consulta leve).
    if (pageRows.length > 0) {
      try {
        const { data: provisorios } = await supabase
          .from('animais')
          .select('id')
          .in(
            'id',
            pageRows.map((r: any) => r.id)
          )
          .eq('brinco_provisorio', true);
        const setProv = new Set((provisorios ?? []).map((p: any) => p.id));
        pageRows.forEach((r: any) => {
          // a compra grava só o prefixo COMPRA-; a coluna só é marcada nas crias do parto
          r.brinco_provisorio = setProv.has(r.id) || /^COMPRA-/i.test(String(r.brinco ?? ''));
        });
      } catch {
        // sem o selo a lista funciona normalmente
      }
    }
    const rowsWithWeight = pageRows.filter((a: any) => (a.peso_atual || a.peso_inicial || 0) > 0);
    const jsAvgWeight =
      rowsWithWeight.length > 0
        ? rowsWithWeight.reduce(
            (s: number, a: any) => s + Number(a.peso_atual || a.peso_inicial || 0),
            0
          ) / rowsWithWeight.length
        : 0;
    // Prefer RPC value if it looks correct (> 50kg); otherwise use JS calc
    const avgWeight = rpcAvgWeight > 50 ? rpcAvgWeight : jsAvgWeight;

    // Nome do pasto e da fazenda de cada animal da página (REB-39: coluna "Lote / Pasto" e card)
    const idsPasto = [...new Set(pageRows.map((a: any) => a.pasto_id).filter(Boolean))] as string[];
    const idsFazenda = [
      ...new Set(pageRows.map((a: any) => a.fazenda_id).filter(Boolean)),
    ] as string[];
    const [pastosRes, fazendasRes] = await Promise.all([
      idsPasto.length > 0
        ? supabase.from('pastos').select('id, nome').in('id', idsPasto)
        : Promise.resolve({ data: [] as any[] }),
      idsFazenda.length > 0
        ? supabase.from('fazendas').select('id, nome').in('id', idsFazenda)
        : Promise.resolve({ data: [] as any[] }),
    ]);
    const nomePasto = new Map<string, string>(
      ((pastosRes.data as any[]) ?? []).map((p: any) => [p.id, p.nome])
    );
    const nomeFazenda = new Map<string, string>(
      ((fazendasRes.data as any[]) ?? []).map((f: any) => [f.id, f.nome])
    );

    const _lastAnimalDate = pageRows[0]?.created_at ? fmtDateBR(pageRows[0].created_at) : null;

    // "@ viva": convenção de 30 kg de peso vivo (≈ 50% de rendimento de
    // carcaça). A arroba oficial/CEPEA é 15 kg de CARCAÇA — não confundir.
    const ARROBA_DIVISOR = 30;
    const totalArrobas =
      avgWeight > 0 && activeAnimals > 0
        ? ((avgWeight * activeAnimals) / ARROBA_DIVISOR).toFixed(0)
        : null;

    return {
      data: pageRows.map((a: any) => ({
        ...a,
        lote: a.lotes?.nome || '---',
        pasto: (a.pasto_id && nomePasto.get(a.pasto_id)) || '',
        fazenda_nome: (a.fazenda_id && nomeFazenda.get(a.fazenda_id)) || '',
        // vem da view (regra única de carência de abate do banco)
        isSanitaryBlocked: a.em_carencia_abate === true,
      })),
      columns,
      stats: [
        {
          label: 'Total Rebanho',
          subtitle: _lastAnimalDate
            ? `Último cadastro em ${_lastAnimalDate}`
            : `Inventário em ${todayBR()}`,
          sparkline: buildSparkline(pageRows, 'created_at', null),
          value: totalAnimals > 0 ? totalAnimals.toLocaleString() : '---',
          change:
            activeAnimals > 0
              ? `${activeAnimals} ativos${quarantineAnimals > 0 ? ` · ${quarantineAnimals} em quarentena` : ''}${aChegar > 0 ? ` · ${aChegar} a chegar (fora do total)` : ''}`
              : aChegar > 0
                ? `${aChegar} a chegar (fora do total)`
                : 'Sem animais',
          trend: 'neutral' as const,
          icon: Beef,
          color: 'hsl(var(--brand))',
        },
        {
          label: 'Peso Médio',
          subtitle:
            avgWeight > 50
              ? `≈ ${(avgWeight / ARROBA_DIVISOR).toFixed(1)}@ viva por cabeça (30 kg/@)`
              : 'Cadastre pesagens para calcular',
          sparkline: buildSparkline(pageRows, 'created_at', 'peso_atual'),
          value: avgWeight > 0 ? `${avgWeight.toFixed(1)} kg` : '---',
          change: totalArrobas ? `${totalArrobas}@ total estimado` : 'Sem pesagens registradas',
          trend: avgWeight > 50 ? ('up' as const) : ('neutral' as const),
          icon: Scale,
          color: 'hsl(var(--warning))',
        },
        {
          label: 'Saídas do Rebanho',
          subtitle: `Saídas registradas até ${todayBR()}`,
          sparkline: buildSparkline(pageRows, 'created_at', null),
          value: String(totalSaidas),
          change:
            totalSaidas > 0
              ? [
                  `${slaughteredAnimals} abatidos`,
                  `${soldAnimals} vendidos`,
                  `${deadAnimals} mortos`,
                  discardedAnimals > 0 ? `${discardedAnimals} descartados` : null,
                  lostAnimals > 0 ? `${lostAnimals} extraviados` : null,
                ]
                  .filter(Boolean)
                  .join(' · ')
              : 'Nenhuma saída registrada',
          trend: 'neutral' as const,
          icon: Skull,
          color: 'hsl(var(--danger))',
        },
        {
          label: 'GMD Médio',
          subtitle:
            gmdGlobal !== 0
              ? 'Mesma regra de Lotes, Pesagem e dossiê (janela configurada)'
              : 'Cadastre pesagens (21+ dias entre si) para calcular',
          sparkline: buildSparkline(pageRows, 'created_at', null),
          value: gmdGlobal !== 0 ? `${gmdGlobal.toFixed(3)} kg/dia` : '---',
          change:
            gmdGlobal < 0
              ? 'Rebanho perdendo peso'
              : gmdGlobal > 0
                ? 'Base: histórico de pesagens'
                : 'Sem pesagens registradas',
          trend:
            gmdGlobal > 0
              ? ('up' as const)
              : gmdGlobal < 0
                ? ('down' as const)
                : ('neutral' as const),
          icon: TrendingUp,
          color: 'hsl(var(--success))',
        },
      ],
      totalCount: totalAnimals,
      // Total exato do filtro/aba/busca atual (totalCount é o rebanho vivo, usado no limite do plano).
      meta: { filteredCount },
    };
  } catch (error: any) {
    console.error('Error:', error);
    return {
      data: [],
      stats: [],
      columns,
      totalCount: 0,
      error: error?.message || 'Falha ao carregar os dados',
    };
  }
};

// ─────────────────────────────────────────────────────────────
// Bovinocultura: Gestão de Lotes
// ─────────────────────────────────────────────────────────────
export const lotes: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters: Record<string, unknown> = {}
) => {
  const columns = [
    { header: 'Nome do Lote', accessor: 'nome' },
    {
      header: 'Animais',
      accessor: (row: any) =>
        row.quantidade_animais > 0 ? `${row.quantidade_animais} cab` : '---',
    },
    { header: 'Fase', accessor: (row: any) => row.fase || '---' },
    { header: 'Status', accessor: (row: any) => row.status || '---' },
  ];

  try {
    const from = (page - 1) * pageSize;
    const to = from + pageSize - 1;

    // Ocupam o lote só os animais VIVOS (ATIVO + QUARENTENA) e não excluídos. Antes a lista
    // excluía só abatido/morto/vendido e qualquer outro status (ex.: inativo) inflava a lotação.
    const ANIMAIS_VIVOS = ['ATIVO', 'QUARENTENA'];
    const MIN_ANIMAIS_CV = 3; // CV com menos de 3 pesos não significa nada
    const isAtivoStatus = (s?: string | null) => !s || s.toUpperCase() === 'ATIVO';
    const contagemAnimais = (l: any): number =>
      Array.isArray(l.animais) ? l.animais[0]?.count || 0 : l.animais?.count || 0;

    // ── Filtros vindos da tela (resolvidos AQUI: paginação e contagens do servidor
    //    precisam bater com o que o usuário vê) ──────────────────────────────────
    const tab = String(filters.tab || 'ATIVO').toUpperCase();
    const search = String(filters.search || '').trim();
    const finalidades = Array.isArray(filters.finalidades) ? (filters.finalidades as string[]) : [];
    const dateStart = filters.dateStart ? String(filters.dateStart) : '';
    const dateEnd = filters.dateEnd ? String(filters.dateEnd) : '';
    const minOccupancy = Number(filters.minOccupancy) || 0;
    const uniformity = String(filters.uniformityLevel || 'all'); // all | Alta | Média | Baixa
    // Ocupação e uniformidade só existem depois de contar animais/pesos: nesse caso
    // buscamos o conjunto filtrado inteiro e paginamos em memória.
    const precisaMemoria = minOccupancy > 0 || uniformity !== 'all';

    // ── 1) Visão geral (todos os lotes do escopo): KPIs e contagem das abas ──────
    const todos: any[] = await fetchAllRows<any>(
      (a, b) =>
        applyScope(
          supabase
            .from('lotes')
            .select('id, status, capacidade, created_at, data_limite, animais(count)')
            .is('deleted_at', null)
            .in('animais.status', ANIMAIS_VIVOS)
            .is('animais.deleted_at', null),
          tenantId,
          fazendaId
        )
          .order('created_at', { ascending: false })
          .order('id')
          .range(a, b) as any
    );

    const tabCounts = { ATIVO: 0, PENDENTE: 0, ARQUIVADO: 0, FINALIZADO: 0 };
    let pendingAlertCount = 0;
    const limiteAlerta = Date.now() + 3 * 24 * 60 * 60 * 1000;
    todos.forEach((l: any) => {
      const st = (l.status || 'ATIVO').toUpperCase() as keyof typeof tabCounts;
      if (st in tabCounts) {
        tabCounts[st] += 1;
      }
      if (st === 'PENDENTE' && l.data_limite && new Date(l.data_limite).getTime() < limiteAlerta) {
        pendingAlertCount += 1;
      }
    });

    // ── 2) Lotes da aba/busca/filtros (página ou conjunto inteiro) ───────────────
    let query = applyScope(
      supabase
        .from('lotes')
        .select('*, animais(count)', { count: 'exact' })
        .is('deleted_at', null)
        .in('animais.status', ANIMAIS_VIVOS)
        .is('animais.deleted_at', null),
      tenantId,
      fazendaId
    );
    if (tab === 'ATIVO') {
      query = query.or('status.is.null,status.ilike.ATIVO');
    } else {
      query = query.ilike('status', tab);
    }
    if (search) {
      query = query.ilike('nome', `%${search.replace(/[\\%_]/g, '\\$&')}%`);
    }
    if (finalidades.length > 0) {
      query = query.in('finalidade', finalidades);
    }
    if (dateStart) {
      query = query.gte('data_inicio', dateStart);
    }
    if (dateEnd) {
      query = query.lte('data_inicio', dateEnd);
    }
    query = query.order('created_at', { ascending: false }).order('id');

    const { data, count, error } = await withTimeout(
      (precisaMemoria ? query.range(0, 999) : query.range(from, to)) as unknown as Promise<any>
    );
    if (error) {
      throw error;
    }
    const linhas: any[] = data || [];

    // ── 3) Animais dos lotes → peso médio, CV, GMD real e carência ───────────────
    // (lotes da lista + lotes ativos p/ o KPI). A view já traz o GMD de cada animal.
    // Falha aqui não derruba a tela, mas NUNCA vira "zero em carência": o erro é registrado,
    // exposto em `meta` e a linha marca o indicador como indisponível.
    const idsAtivos = todos.filter((l: any) => isAtivoStatus(l.status)).map((l: any) => l.id);
    const idsPesos = Array.from(new Set<string>([...linhas.map((l: any) => l.id), ...idsAtivos]));
    const pesosPorLote: Record<string, number[]> = {};
    const gmdsPorLote: Record<string, number[]> = {};
    const carenciaPorLote: Record<string, number> = {};
    let carenciaIndisponivel = false;
    let metricasIndisponiveis = false;
    let carenciaAnimais: Set<string> | null = null;
    try {
      carenciaAnimais = (await fetchCarenciaAbate(tenantId, fazendaId)).animalIds;
    } catch (e) {
      carenciaIndisponivel = true;
      console.error('[lotes] carência de abate indisponível', e);
    }
    try {
      for (const ids of chunk(idsPesos, 100)) {
        const rows = await fetchAllRows<any>(
          (a, b) =>
            supabase
              .from('vw_animais_metricas_dashboard')
              .select('id, lote_id, peso_atual, computed_gmd')
              .eq('tenant_id', tenantId)
              .in('lote_id', ids)
              .is('deleted_at', null)
              .in('status', ANIMAIS_VIVOS)
              .order('id')
              .range(a, b) as any
        );
        rows.forEach((r: any) => {
          const peso = Number(r.peso_atual);
          if (peso > 0) {
            (pesosPorLote[r.lote_id] ||= []).push(peso);
          }
          // GMD exatamente 0 = animal sem pesagens suficientes (a view não tem como calcular);
          // perda de peso (negativo) é dado real e entra na média.
          const gmdAnimal = Number(r.computed_gmd);
          if (
            r.computed_gmd !== null &&
            r.computed_gmd !== undefined &&
            Number.isFinite(gmdAnimal) &&
            gmdAnimal !== 0
          ) {
            (gmdsPorLote[r.lote_id] ||= []).push(gmdAnimal);
          }
          if (carenciaAnimais?.has(r.id)) {
            carenciaPorLote[r.lote_id] = (carenciaPorLote[r.lote_id] || 0) + 1;
          }
        });
      }
    } catch (e) {
      metricasIndisponiveis = true;
      console.error('[lotes] peso médio/GMD indisponíveis', e);
    }

    const estatisticaPeso = (id: string) => {
      const pesos = pesosPorLote[id] || [];
      const n = pesos.length;
      const media = n > 0 ? pesos.reduce((a, b) => a + b, 0) / n : null;
      let cv: number | null = null;
      if (media && n >= MIN_ANIMAIS_CV) {
        const variancia = pesos.reduce((a, p) => a + (p - media) ** 2, 0) / (n - 1);
        cv = (Math.sqrt(variancia) / media) * 100;
      }
      return { animais_pesados: n, peso_medio: media, cv_peso: cv };
    };

    const hojeISO = toLocalISODate(new Date());
    let mappedData = linhas.map((l: any) => {
      const quantidade_animais = contagemAnimais(l);
      const est = estatisticaPeso(l.id);
      const ind = calcularIndicadoresLote(
        {
          ...l,
          quantidade_animais,
          peso_medio: est.peso_medio,
          gmds: gmdsPorLote[l.id] || [],
          animais_em_carencia: carenciaPorLote[l.id] || 0,
        },
        hojeISO
      );
      return {
        ...l,
        quantidade_animais,
        ...est,
        ...ind,
        carencia_indisponivel: carenciaIndisponivel,
      };
    });

    let totalLista = count || 0;
    if (precisaMemoria) {
      mappedData = mappedData.filter((l: any) => {
        if (minOccupancy > 0) {
          const ocupacao = l.capacidade ? (l.quantidade_animais / l.capacidade) * 100 : 0;
          if (ocupacao < minOccupancy) {
            return false;
          }
        }
        if (uniformity !== 'all') {
          // CV do peso: Alta ≤ 8% · Média 8–12% · Baixa > 12%. Sem CV (poucos pesos) não entra.
          if (l.cv_peso === null) {
            return false;
          }
          const nivel = l.cv_peso <= 8 ? 'Alta' : l.cv_peso <= 12 ? 'Média' : 'Baixa';
          if (nivel !== uniformity) {
            return false;
          }
        }
        return true;
      });
      totalLista = mappedData.length;
      mappedData = mappedData.slice(from, to + 1);
    }

    // ── KPIs sobre TODOS os lotes ativos (não só a página) ──────────────────────
    const lotesAtivosList = todos.filter((l: any) => isAtivoStatus(l.status));
    const activeLots = lotesAtivosList.length;
    const totalAnimalsInLots = lotesAtivosList.reduce(
      (acc: number, l: any) => acc + contagemAnimais(l),
      0
    );

    const _lastLoteDate = todos.length > 0 ? fmtDateBR(todos[0].created_at) : null;

    // Taxa de ocupação = animais / capacidade, só dos lotes ativos que têm capacidade
    // definida (antes era "lotes com animais ÷ lotes", que não mede lotação).
    const lotesComCapacidade = lotesAtivosList.filter((l: any) => (l.capacidade || 0) > 0);
    const capacidadeTotal = lotesComCapacidade.reduce(
      (acc: number, l: any) => acc + l.capacidade,
      0
    );
    const animaisEmLotesComCapacidade = lotesComCapacidade.reduce(
      (acc: number, l: any) => acc + contagemAnimais(l),
      0
    );
    const taxaOcupacao =
      capacidadeTotal > 0
        ? `${((animaisEmLotesComCapacidade / capacidadeTotal) * 100).toFixed(0)}%`
        : '---';

    // Uniformidade = CV médio do peso nos lotes ativos com ≥3 animais pesados (menor é melhor).
    const cvs = idsAtivos
      .map((id: string) => estatisticaPeso(id).cv_peso)
      .filter((v: number | null): v is number => v !== null);
    const cvMedio = cvs.length > 0 ? cvs.reduce((a, b) => a + b, 0) / cvs.length : null;

    return {
      data: mappedData,
      columns,
      meta: { tabCounts, pendingAlertCount, carenciaIndisponivel, metricasIndisponiveis },
      stats: [
        {
          label: 'Lotes Operacionais',
          subtitle: _lastLoteDate
            ? `Último cadastro em ${_lastLoteDate}`
            : `Status em ${todayBR()}`,
          sparkline: buildSparkline(mappedData, 'created_at', null),
          value: todos.length > 0 ? String(todos.length) : '---',
          change: activeLots > 0 ? `${activeLots} ativos` : 'Sem lotes',
          trend: 'neutral' as const,
          icon: MapIcon,
          color: 'hsl(var(--brand))',
        },
        {
          label: 'Taxa de Ocupação',
          subtitle: `Verificado em ${todayBR()}`,
          sparkline: buildSparkline(mappedData, 'created_at', 'quantidade_animais'),
          value: taxaOcupacao,
          change:
            taxaOcupacao !== '---'
              ? `${animaisEmLotesComCapacidade} de ${capacidadeTotal} cab.`
              : 'Defina a capacidade dos lotes',
          trend: 'neutral' as const,
          icon: Activity,
          color: 'hsl(var(--success))',
        },
        {
          label: 'Animais Totais',
          subtitle: `Inventário em ${todayBR()}`,
          sparkline: buildSparkline(mappedData, 'created_at', 'quantidade_animais'),
          value: totalAnimalsInLots > 0 ? totalAnimalsInLots.toLocaleString() : '---',
          change: totalAnimalsInLots > 0 ? 'Em lotes ativos' : 'Sem animais',
          trend: 'neutral' as const,
          icon: Beef,
          color: 'hsl(var(--brand))',
        },
        {
          label: 'Uniformidade Lotes',
          subtitle: 'CV médio do peso (lotes com 3+ animais pesados)',
          sparkline: buildSparkline(mappedData, 'created_at', null),
          value: cvMedio !== null ? `${cvMedio.toFixed(1)}%` : '---',
          change: cvMedio !== null ? 'Menor é mais uniforme' : 'Sem pesagens suficientes',
          trend: 'neutral' as const,
          icon: TrendingUp,
          color: 'hsl(var(--warning))',
        },
      ],
      totalCount: totalLista,
    };
  } catch (error: any) {
    console.error('Error:', error);
    return {
      data: [],
      stats: [],
      columns,
      totalCount: 0,
      error: error?.message || 'Falha ao carregar os dados',
    };
  }
};

// ─────────────────────────────────────────────────────────────
// Bovinocultura: Gestão de Reprodução
//
// - O histórico completo (eventos concluídos e não excluídos) alimenta o ciclo
//   da matriz e os KPIs — nunca só a página visível.
// - Filtros, busca e a aba "Previsão de Partos" são resolvidos AQUI (servidor),
//   senão a paginação e a contagem divergem do que o usuário vê.
// ─────────────────────────────────────────────────────────────
interface ResumoRepro {
  /** Um item por evento do histórico (só a data importa; vira os pontos do sparkline). */
  historicoSpark: Array<{ data_evento: string }>;
  ultimoEvento: string | null;
  totalEventos: number;
  totalPrenhas: number;
  vazias: number;
  partosProx: number;
  atrasadas: number;
  iep: { dias: number; amostra: number } | null;
  expostas: { expostas: number; prenhas: number; taxaPct: number | null };
  /** Cálculo local, usado só quando o painel do servidor não responde. */
  aproximado?: boolean;
}

/** Cartões do topo da Reprodução: os mesmos números venham do servidor (REP-19) ou do cálculo local. */
function montarStatsRepro(r: ResumoRepro) {
  const historico = r.historicoSpark;
  const _lastEventDate = r.ultimoEvento ? fmtDateBR(r.ultimoEvento) : null;
  const { totalPrenhas, partosProx, atrasadas, iep, expostas } = r;
  const diagnosticadas = totalPrenhas + r.vazias;
  // Taxa de prenhez de verdade: prenhas ÷ matrizes EXPOSTAS (cobertas na janela). A razão antiga
  // (prenhas ÷ diagnosticadas) esconde a vaca coberta que ainda não foi tocada. Sem cobertura
  // lançada, cai na razão antiga para a tela não ficar vazia.
  const taxaPrenhez =
    expostas.taxaPct !== null
      ? `${expostas.taxaPct.toFixed(1)}%`
      : diagnosticadas > 0
        ? `${((totalPrenhas / diagnosticadas) * 100).toFixed(1)}%`
        : '---';
  return [
    {
      label: 'Taxa de Prenhez',
      subtitle:
        (expostas.taxaPct !== null
          ? 'Prenhas ÷ matrizes expostas (cobertas nos últimos 12 meses, há 30+ dias)'
          : 'Prenhas ÷ matrizes com diagnóstico (último toque)') +
        (r.aproximado ? ' · cálculo aproximado' : ''),
      sparkline: buildSparkline(historico, 'data_evento', null),
      value: taxaPrenhez,
      change:
        expostas.taxaPct !== null
          ? `${expostas.prenhas} prenhas de ${expostas.expostas} expostas`
          : diagnosticadas > 0
            ? `${totalPrenhas} prenhas de ${diagnosticadas} diagnosticadas`
            : 'Sem diagnósticos',
      trend: totalPrenhas > 0 ? ('up' as const) : ('neutral' as const),
      icon: TrendingUp,
      color: 'hsl(var(--success))',
    },
    {
      label: 'Partos Previstos (30d)',
      subtitle: 'Gestações ativas com parto previsto nos próximos 30 dias',
      sparkline: buildSparkline(historico, 'data_evento', null),
      value: totalPrenhas > 0 || r.totalEventos > 0 ? String(partosProx) : '---',
      change:
        atrasadas > 0
          ? `${atrasadas} atrasada${atrasadas > 1 ? 's' : ''} (previsão vencida)`
          : partosProx > 0
            ? 'Próximos 30 dias'
            : 'Nenhum previsto',
      trend: atrasadas > 0 ? ('down' as const) : ('neutral' as const),
      icon: Calendar,
      color: 'hsl(var(--brand))',
    },
    {
      label: 'Total Prenhas',
      subtitle: _lastEventDate
        ? `Matrizes em gestação · último evento em ${_lastEventDate}`
        : `Inventário em ${todayBR()}`,
      sparkline: buildSparkline(historico, 'data_evento', null),
      value: totalPrenhas > 0 ? String(totalPrenhas) : '---',
      change: totalPrenhas > 0 ? 'Em gestação' : 'Sem prenhas',
      trend: 'neutral' as const,
      icon: Activity,
      color: 'hsl(var(--warning))',
    },
    {
      label: 'Intervalo Entre Partos',
      subtitle: iep
        ? `Média de ${iep.amostra} intervalo${iep.amostra > 1 ? 's' : ''} · meta ≈ 365 dias`
        : 'Requer ao menos 2 partos da mesma matriz',
      sparkline: buildSparkline(historico, 'data_evento', null),
      value: iep ? `${iep.dias} d` : '---',
      change: iep
        ? iep.dias <= 395
          ? 'Dentro da meta'
          : 'Acima da meta'
        : 'Requer histórico de partos',
      trend: iep ? (iep.dias <= 395 ? ('up' as const) : ('down' as const)) : ('neutral' as const),
      icon: Scale,
      color: 'hsl(var(--brand))',
    },
  ];
}

interface PainelReproInfo {
  situacao?: string;
  data_desfecho?: string | null;
  previsao_parto: string | null;
  dias_gestacao: number;
  progresso: number;
  atrasada: boolean;
  concepcao_estimada: boolean;
}

interface PainelRepro {
  total_eventos: number;
  ultimo_evento: string | null;
  total_prenhas: number;
  vazias: number;
  partos_proximos_30d: number;
  atrasadas: number;
  intervalo_entre_partos: { dias: number; amostra: number } | null;
  expostas: number;
  expostas_prenhas: number;
  alertas: unknown[];
  ativas_total: number;
  ativas_pagina: Array<PainelReproInfo & { id: string }>;
  por_evento: Record<string, PainelReproInfo>;
  por_dia: Array<{ d: string; n: number }>;
}

/**
 * REP-19: a RPC `reproducao_painel` faz no servidor o que antes exigia baixar TODO o histórico de eventos e rodar
 * `analisarCiclo` no navegador. Devolve `null` quando a função ainda não existe no banco (ou falha): a tela cai
 * no cálculo local, que continua igual.
 */
async function reproducaoViaPainel(
  args: {
    tenantId: string;
    fazendaId?: string | null;
    visao: 'PARTOS' | 'ESTACAO';
    busca: string;
    nearParto: boolean;
    from: number;
    pageSize: number;
    tipoFiltro: string;
    resultadosFiltro: string[];
    metodoFiltro: string;
    situacaoFiltro: string;
    minECC: number;
    maxECC: number;
    dateStart: string;
    dateEnd: string;
  },
  columns: any[]
): Promise<any | null> {
  const chamar = async (eventIds: string[], pagina: boolean): Promise<PainelRepro | null> => {
    const { data, error } = await withTimeout(
      supabase.rpc('reproducao_painel', {
        p_fazenda_id: args.fazendaId || null,
        p_busca: pagina ? args.busca || null : null,
        p_perto_parto: pagina ? args.nearParto : false,
        p_limite: pagina ? args.pageSize : 0,
        p_offset: pagina ? args.from : 0,
        p_event_ids: eventIds,
      }) as unknown as Promise<any>
    );
    if (error || !data) {
      return null;
    }
    return data as PainelRepro;
  };

  try {
    let painel: PainelRepro | null;
    let linhas: any[] = [];
    let totalLinhas = 0;
    const paraLinha = (item: any, info?: PainelReproInfo) => {
      const animal = Array.isArray(item.animais) ? item.animais[0] : item.animais;
      return {
        ...item,
        animais: animal,
        previsaoParto: info?.previsao_parto ? parseLocalDate(info.previsao_parto) : null,
        progressoGestacao: info?.progresso ?? 0,
        diasGestacao: info?.dias_gestacao ?? 0,
        situacaoGestacao: info?.situacao ?? null,
        dataDesfecho: info?.data_desfecho ?? null,
        atrasada: info?.atrasada ?? false,
        concepcaoEstimada: info?.concepcao_estimada ?? false,
      };
    };

    if (args.visao === 'PARTOS') {
      painel = await chamar([], true);
      if (!painel) {
        return null;
      }
      totalLinhas = painel.ativas_total;
      const ids = painel.ativas_pagina.map((a) => a.id);
      if (ids.length > 0) {
        const { data, error } = await withTimeout(
          supabase
            .from('eventos_reprodutivos')
            .select('*, animais(id, brinco, raca, situacao_reprodutiva, numero_partos)')
            .in('id', ids) as unknown as Promise<any>
        );
        if (error) {
          throw error;
        }
        const porId = new Map((data || []).map((r: any) => [r.id, r]));
        const infoPorId = new Map(painel.ativas_pagina.map((a) => [a.id, a]));
        linhas = ids
          .map((id) => porId.get(id))
          .filter(Boolean)
          .map((r: any) => paraLinha(r, infoPorId.get(r.id)));
      }
    } else {
      let query = supabase
        .from('eventos_reprodutivos')
        .select('*, animais!inner(id, brinco, raca, situacao_reprodutiva, numero_partos)', {
          count: 'exact',
        })
        .is('deleted_at', null);
      query = applyScope(query, args.tenantId, args.fazendaId);
      if (args.tipoFiltro !== 'all') {
        query = query.eq('tipo_evento', args.tipoFiltro);
      } else {
        // REP-21: o evento "Protocolo" (uma linha por matriz em cada etapa de fármaco, legado) não entra na lista padrão.
        query = query.neq('tipo_evento', 'Protocolo');
      }
      if (args.resultadosFiltro.length > 0) {
        query = query.in('resultado', args.resultadosFiltro);
      }
      if (args.metodoFiltro) {
        query = query.eq('metodo_cobertura', args.metodoFiltro);
      }
      if (args.situacaoFiltro) {
        query = query.eq('animais.situacao_reprodutiva', args.situacaoFiltro);
      }
      if (args.dateStart) {
        query = query.gte('data_evento', args.dateStart);
      }
      if (args.dateEnd) {
        query = query.lte('data_evento', args.dateEnd);
      }
      if (
        (args.minECC > 1 || args.maxECC < 5) &&
        Number.isFinite(args.minECC) &&
        Number.isFinite(args.maxECC)
      ) {
        query = query.or(`ecc.is.null,and(ecc.gte.${args.minECC},ecc.lte.${args.maxECC})`);
      }
      if (args.busca) {
        query = query.ilike('animais.brinco', `%${args.busca.replace(/[%,()]/g, '')}%`);
      }
      const { data, count, error } = await withTimeout(
        query
          .order('data_evento', { ascending: false })
          .order('created_at', { ascending: false })
          .range(args.from, args.from + args.pageSize - 1) as unknown as Promise<any>
      );
      if (error) {
        throw error;
      }
      const rows = data || [];
      totalLinhas = count || 0;
      painel = await chamar(
        rows.map((r: any) => r.id),
        false
      );
      if (!painel) {
        return null;
      }
      const porEvento = painel.por_evento || {};
      linhas = rows.map((r: any) => paraLinha(r, porEvento[r.id]));
    }

    const historicoSpark: Array<{ data_evento: string }> = [];
    for (const p of painel.por_dia || []) {
      for (let i = 0; i < p.n; i++) {
        historicoSpark.push({ data_evento: p.d });
      }
    }
    return {
      data: linhas,
      columns,
      meta: { alertasRepro: painel.alertas },
      stats: montarStatsRepro({
        historicoSpark,
        ultimoEvento: painel.ultimo_evento,
        totalEventos: painel.total_eventos,
        totalPrenhas: painel.total_prenhas,
        vazias: painel.vazias,
        partosProx: painel.partos_proximos_30d,
        atrasadas: painel.atrasadas,
        iep: painel.intervalo_entre_partos,
        expostas: {
          expostas: painel.expostas,
          prenhas: painel.expostas_prenhas,
          taxaPct: painel.expostas > 0 ? (painel.expostas_prenhas / painel.expostas) * 100 : null,
        },
      }),
      totalCount: totalLinhas,
    };
  } catch (e) {
    console.warn('[Reproducao] painel no servidor indisponível, usando o cálculo local', e);
    return null;
  }
}

export const reproducao: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters: Record<string, any> = {}
) => {
  const columns = [
    {
      header: 'Matriz / Brinco',
      accessor: (row: any) => (row.animais?.brinco ? `#${row.animais.brinco}` : '---'),
    },
    { header: 'Tipo Evento', accessor: 'tipo_evento' },
    {
      header: 'Data Evento',
      accessor: (row: any) => (row.data_evento ? fmtDateBR(row.data_evento) : '---'),
    },
    { header: 'Resultado', accessor: 'resultado' },
    {
      header: 'Dias de Gestação',
      accessor: (row: any) =>
        row.resultado === 'Prenha' ? `${row.diasGestacao || 0} dias` : '---',
    },
    {
      header: 'Previsão Parto',
      accessor: (row: any) =>
        row.previsaoParto ? new Date(row.previsaoParto).toLocaleDateString('pt-BR') : '---',
    },
    { header: 'Touro/Sêmen', accessor: (row: any) => row.touro || row.partida_semen || '---' },
    { header: 'Inseminador', accessor: (row: any) => row.tecnico || '---' },
    {
      header: 'Cria',
      accessor: (row: any) =>
        row.sexo_cria
          ? `${row.sexo_cria} ${row.peso_nascimento ? `(${row.peso_nascimento}kg)` : ''}`
          : '---',
    },
    {
      header: 'Observações',
      accessor: (row: any) => row.observacoes || '---',
    },
    {
      header: 'Progresso Gestação',
      accessor: (row: any) =>
        row.resultado === 'Prenha' ? `${Number(row.progressoGestacao || 0).toFixed(0)}%` : '---',
    },
  ];

  try {
    const visao = filters?.visao === 'PARTOS' ? 'PARTOS' : 'ESTACAO';
    const busca = String(filters?.busca ?? '').trim();
    const tipoFiltro = String(filters?.tipo_evento ?? 'all');
    const resultadosFiltro: string[] = Array.isArray(filters?.results) ? filters.results : [];
    const metodoFiltro = String(filters?.metodo_cobertura ?? '');
    const situacaoFiltro = String(filters?.situacao_reprodutiva ?? '');
    const minECC = Number(filters?.minECC ?? 1);
    const maxECC = Number(filters?.maxECC ?? 5);
    const dateStart = String(filters?.dateStart ?? '');
    const dateEnd = String(filters?.dateEnd ?? '');
    const nearParto = !!filters?.nearParto;

    const from = (page - 1) * pageSize;
    const to = from + pageSize - 1;
    const hojeStr = getTodayStr();
    const hoje = parseLocalDate(hojeStr) ?? new Date();

    const viaPainel = await reproducaoViaPainel(
      {
        tenantId,
        fazendaId,
        visao,
        busca,
        nearParto,
        from,
        pageSize,
        tipoFiltro,
        resultadosFiltro,
        metodoFiltro,
        situacaoFiltro,
        minECC,
        maxECC,
        dateStart,
        dateEnd,
      },
      columns
    );
    if (viaPainel) {
      return viaPainel;
    }

    const parametros = await fetchParametrosPecuaria(tenantId);
    const gestacaoDias = (raca?: string | null) =>
      diasGestacaoPorRaca(raca, parametros.gestacaoPorRaca);

    // ── Histórico completo para ciclo e KPIs ──────────────────────────────
    const historicoBruto = await fetchAllRows<any>((a, b) => {
      let q = supabase
        .from('eventos_reprodutivos')
        .select(
          'id, animal_id, tipo_evento, resultado, data_evento, dias_gestacao, data_cobertura, created_at, animais(brinco, raca, status, deleted_at)'
        );
      q = applyScope(q, tenantId, fazendaId);
      return withTimeout(
        q
          .is('deleted_at', null)
          .or('status.eq.completed,status.is.null')
          .order('data_evento', { ascending: false })
          .order('id')
          .range(a, b) as unknown as Promise<any>
      );
    });
    const historico = historicoBruto.map((e: any) => ({
      ...e,
      animais: Array.isArray(e.animais) ? e.animais[0] : e.animais,
    }));
    // Ciclo, taxa de prenhez, gestações ativas e alertas valem para o REBANHO ATUAL:
    // matriz vendida/morta/abatida não pode ficar "prenha" para sempre nem gerar alerta.
    // O intervalo entre partos usa o histórico completo (partos passados contam).
    const animalAtivo = (e: any) =>
      !e.animais?.deleted_at &&
      ['ATIVO', 'QUARENTENA'].includes(String(e.animais?.status || 'ATIVO').toUpperCase());
    const historicoAtivo = historico.filter(animalAtivo);
    // REP-17: com estações cadastradas, "sem recobertura" só vale com uma estação em andamento.
    let alertarSemRecobertura = true;
    try {
      const { data: estacoes } = await withTimeout(
        supabase
          .from('estacoes_monta')
          .select('data_inicio, data_fim')
          .match(fazendaId ? { fazenda_id: fazendaId } : { tenant_id: tenantId })
          .is('deleted_at', null) as unknown as Promise<any>
      );
      if (Array.isArray(estacoes) && estacoes.length > 0) {
        alertarSemRecobertura = estacoes.some(
          (e: any) => e.data_inicio <= hojeStr && (!e.data_fim || e.data_fim >= hojeStr)
        );
      }
    } catch {
      alertarSemRecobertura = true;
    }
    const limitesAlerta = {
      partoProximo: parametros.diasAlertaPartoProximo,
      diagnosticoPendente: parametros.diasAlertaDiagnosticoPendente,
      vaziaSemCobertura: parametros.diasAlertaVaziaSemCobertura,
      posPartoSemCobertura: parametros.diasAlertaPosPartoSemCobertura,
    };
    const analise = analisarCiclo(
      historicoAtivo,
      gestacaoDias,
      hojeStr,
      alertarSemRecobertura,
      limitesAlerta
    );
    const analiseCompleta = analisarCiclo(
      historico,
      gestacaoDias,
      hojeStr,
      alertarSemRecobertura,
      limitesAlerta
    );

    const enriquecer = (item: any) => {
      const animal = Array.isArray(item.animais) ? item.animais[0] : item.animais;
      const info = analise.porEvento.get(item.id) ?? analiseCompleta.porEvento.get(item.id);
      return {
        ...item,
        animais: animal,
        previsaoParto: info?.previsaoParto ?? null,
        progressoGestacao: info?.progressoGestacao ?? 0,
        diasGestacao: info?.diasGestacao ?? 0,
        situacaoGestacao: info?.situacao ?? null,
        dataDesfecho: info?.dataDesfecho ?? null,
        atrasada: info?.atrasada ?? false,
        concepcaoEstimada: info?.concepcaoEstimada ?? false,
      };
    };

    // ── Linhas da tabela ───────────────────────────────────────────────────
    let enrichedData: any[] = [];
    let totalLinhas = 0;

    if (visao === 'PARTOS') {
      const termo = busca.toLowerCase();
      const candidatas = analise.ativas
        .filter((a) => !termo || (a.animais?.brinco || '').toLowerCase().includes(termo))
        .filter((a) => !nearParto || (a.progressoGestacao > 80 && a.progressoGestacao < 100))
        .sort((x, y) => {
          const px = x.previsaoParto ? x.previsaoParto.getTime() : Number.MAX_SAFE_INTEGER;
          const py = y.previsaoParto ? y.previsaoParto.getTime() : Number.MAX_SAFE_INTEGER;
          return px - py; // mais próximas (e atrasadas) primeiro
        });
      totalLinhas = candidatas.length;
      const ids = candidatas.slice(from, to + 1).map((a) => a.id);
      if (ids.length > 0) {
        const { data, error } = await withTimeout(
          supabase
            .from('eventos_reprodutivos')
            .select('*, animais(id, brinco, raca, situacao_reprodutiva, numero_partos)')
            .in('id', ids) as unknown as Promise<any>
        );
        if (error) {
          throw error;
        }
        const porId = new Map((data || []).map((r: any) => [r.id, r]));
        enrichedData = ids
          .map((id) => porId.get(id))
          .filter(Boolean)
          .map(enriquecer);
      }
    } else {
      let query = supabase
        .from('eventos_reprodutivos')
        .select('*, animais!inner(id, brinco, raca, situacao_reprodutiva, numero_partos)', {
          count: 'exact',
        })
        .is('deleted_at', null);
      query = applyScope(query, tenantId, fazendaId);
      if (tipoFiltro !== 'all') {
        query = query.eq('tipo_evento', tipoFiltro);
      } else {
        query = query.neq('tipo_evento', 'Protocolo');
      }
      if (resultadosFiltro.length > 0) {
        query = query.in('resultado', resultadosFiltro);
      }
      if (metodoFiltro) {
        query = query.eq('metodo_cobertura', metodoFiltro);
      }
      if (situacaoFiltro) {
        query = query.eq('animais.situacao_reprodutiva', situacaoFiltro);
      }
      if (dateStart) {
        query = query.gte('data_evento', dateStart);
      }
      if (dateEnd) {
        query = query.lte('data_evento', dateEnd);
      }
      if ((minECC > 1 || maxECC < 5) && Number.isFinite(minECC) && Number.isFinite(maxECC)) {
        query = query.or(`ecc.is.null,and(ecc.gte.${minECC},ecc.lte.${maxECC})`);
      }
      if (busca) {
        query = query.ilike('animais.brinco', `%${busca.replace(/[%,()]/g, '')}%`);
      }

      const { data, count, error } = await withTimeout(
        query
          .order('data_evento', { ascending: false })
          .order('created_at', { ascending: false })
          .range(from, to) as unknown as Promise<any>
      );
      if (error) {
        throw error;
      }
      enrichedData = (data || []).map(enriquecer);
      totalLinhas = count || 0;
    }

    // ── KPIs sobre o histórico completo ────────────────────────────────────
    const daqui30 = new Date(hoje.getTime());
    daqui30.setDate(daqui30.getDate() + 30);
    const expostas = taxaPrenhezSobreExpostas(historicoAtivo, hoje);
    return {
      data: enrichedData,
      columns,
      meta: { alertasRepro: analise.alertas },
      stats: montarStatsRepro({
        historicoSpark: historico,
        ultimoEvento: historico.length > 0 ? historico[0].data_evento : null,
        totalEventos: historico.length,
        totalPrenhas: analise.ativas.length,
        vazias: analise.vazias,
        partosProx: analise.ativas.filter(
          (a) => a.previsaoParto && a.previsaoParto >= hoje && a.previsaoParto <= daqui30
        ).length,
        atrasadas: analise.ativas.filter((a) => a.atrasada).length,
        iep: analiseCompleta.intervaloEntrePartos,
        expostas,
        aproximado: true,
      }),
      totalCount: totalLinhas,
    };
  } catch (error) {
    console.error('[Reproducao] Error:', error);
    return { data: [], stats: [], columns, totalCount: 0 };
  }
};

// ─────────────────────────────────────────────────────────────
// Bovinocultura: Gestão de Pesagens
// ─────────────────────────────────────────────────────────────
/** Filtros aceitos pela listagem de pesagens (aplicados NO SERVIDOR, antes da paginação). */
export interface PesagensFilters {
  search?: string;
  loteId?: string;
  minWeight?: number;
  maxWeight?: number;
  dateStart?: string;
  dateEnd?: string;
  /** Somente animais cuja ÚLTIMA pesagem foi há pelo menos N dias. */
  daysSinceLastWeighing?: number;
}

export const pesagens: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters: PesagensFilters = {}
) => {
  const columns = [
    {
      header: 'Brinco',
      accessor: (row: any) => (row.animais?.brinco ? `#${row.animais.brinco}` : '---'),
    },
    {
      header: 'Peso',
      accessor: (row: any) => (row.peso ? `${Number(row.peso).toFixed(1)} kg` : '---'),
    },
    {
      header: 'GMD (vs. pesagem anterior)',
      accessor: (row: any) =>
        row.gmd !== null && row.gmd !== undefined ? `${Number(row.gmd).toFixed(3)} kg/dia` : '---',
    },
    {
      header: 'Data da Pesagem',
      accessor: (row: any) =>
        row.data_pesagem
          ? (parseLocalDate(row.data_pesagem) ?? new Date(row.data_pesagem)).toLocaleDateString(
              'pt-BR'
            )
          : '---',
    },
  ];

  try {
    const from = (page - 1) * pageSize;
    const to = from + pageSize - 1;

    const f: PesagensFilters = filters || {};
    const search = (f.search || '').replace(/[%,()*\\]/g, '').trim();
    const loteId = f.loteId && f.loteId !== 'all' ? f.loteId : '';
    const daysSince = Number(f.daysSinceLastWeighing) || 0;
    // Filtros que dependem do animal exigem INNER JOIN (senão o PostgREST só "esconde" o embed)
    // INNER sempre: pesagem de animal excluído (soft-delete) e pesagem excluída não aparecem
    // na lista nem no "total de pesagens" (antes apareciam: o banco tinha 0 e a tela, 10).
    const selectStr = `*, animais!inner(id, brinco, lote_id, raca, sexo, categoria, finalidade, situacao_reprodutiva, data_ultima_pesagem)`;

    let listQuery: any = applyScope(
      supabase.from('pesagens').select(selectStr, { count: 'exact' }) as any,
      tenantId,
      fazendaId
    )
      .is('deleted_at', null)
      .is('animais.deleted_at', null);
    if (search) {
      listQuery = listQuery.ilike('animais.brinco', `%${search}%`);
    }
    if (loteId) {
      listQuery = listQuery.eq('animais.lote_id', loteId);
    }
    if (Number(f.minWeight) > 0) {
      listQuery = listQuery.gte('peso', Number(f.minWeight));
    }
    if (Number(f.maxWeight) > 0 && Number(f.maxWeight) < 1000) {
      listQuery = listQuery.lte('peso', Number(f.maxWeight));
    }
    if (f.dateStart) {
      listQuery = listQuery.gte('data_pesagem', f.dateStart);
    }
    if (f.dateEnd) {
      listQuery = listQuery.lte('data_pesagem', f.dateEnd);
    }
    if (daysSince > 0) {
      const cutoff = new Date(Date.now() - daysSince * 86400000);
      const cutoffStr = `${cutoff.getFullYear()}-${String(cutoff.getMonth() + 1).padStart(2, '0')}-${String(cutoff.getDate()).padStart(2, '0')}`;
      listQuery = listQuery.lte('animais.data_ultima_pesagem', cutoffStr);
    }

    const [pesagensRes, gmdRes, weightRes] = await Promise.all([
      withTimeout(
        listQuery
          .order('data_pesagem', { ascending: false })
          .order('created_at', { ascending: false })
          .range(from, to) as unknown as Promise<any>
      ),
      withTimeout(
        supabase.rpc('calculate_herd_gmd', {
          p_tenant_id: tenantId,
          p_fazenda_id: fazendaId,
        }) as unknown as Promise<any>
      ),
      withTimeout(
        supabase.rpc('get_herd_total_weight', {
          p_tenant_id: tenantId,
          p_fazenda_id: fazendaId,
        }) as unknown as Promise<any>
      ),
    ]);

    if (pesagensRes.error) {
      throw pesagensRes.error;
    }

    const data = pesagensRes.data || [];
    const gmdGlobal = Number(gmdRes.data || 0);
    const pesoTotal = Number(weightRes.data || 0);

    // GMD por pesagem = (peso − peso anterior) / dias, onde "anterior" é a pesagem
    // imediatamente anterior DO MESMO ANIMAL — buscada no banco inteiro (não só nas
    // linhas da página, senão quase tudo virava "—"). Mesmo dia => sem GMD.
    const { quebraJejumPct } = await fetchParametrosPecuaria(tenantId);
    const pageAnimalIds = [
      ...new Set(data.map((r: any) => r.animal_id).filter(Boolean)),
    ] as string[];
    let history: any[] = [];
    if (pageAnimalIds.length > 0) {
      const newest = data.reduce(
        (max: string, r: any) => (r.data_pesagem > max ? r.data_pesagem : max),
        data[0].data_pesagem
      );
      const { data: hist } = await supabase
        .from('pesagens')
        .select('animal_id, peso, data_pesagem, created_at, em_jejum')
        .eq('tenant_id', tenantId)
        .is('deleted_at', null)
        .in('animal_id', pageAnimalIds)
        .lte('data_pesagem', newest)
        .order('data_pesagem', { ascending: false })
        .limit(1000);
      history = hist || [];
    }

    const enrichedData = data.map((curr: any) => {
      // history está em ordem decrescente: o 1º com data estritamente menor é o anterior
      const prev = history.find(
        (w: any) => w.animal_id === curr.animal_id && w.data_pesagem < curr.data_pesagem
      );
      // REB-34: par que mistura peso cheio e em jejum converte o cheio (GMD "ajustado").
      const par = prev
        ? gmdDoPar(
            {
              pesoAtual: Number(curr.peso),
              jejumAtual: curr.em_jejum === true,
              pesoAnterior: Number(prev.peso),
              jejumAnterior: prev.em_jejum === true,
              dataAtual: curr.data_pesagem,
              dataAnterior: prev.data_pesagem,
            },
            quebraJejumPct
          )
        : { gmd: null, ajustado: false };
      const { gmd } = par;
      const animal = Array.isArray(curr.animais) ? curr.animais[0] : curr.animais;
      return {
        ...curr,
        gmd,
        gmd_ajustado: par.ajustado,
        peso_anterior: prev ? Number(prev.peso) : null,
        data_anterior: prev ? prev.data_pesagem : null,
        animais: animal,
      };
    });

    const _lastPesagemDate = data.length > 0 ? fmtDateBR(data[0].data_pesagem) : null;

    // Peso médio POR ANIMAL PESADO do rebanho (mesma base do "Peso Total Rebanho":
    // soma do último peso de cada animal ATIVO ÷ nº de animais ativos COM peso —
    // animais ainda sem pesagem não podem puxar a média para baixo).
    // Conta só animais com ao menos UMA pesagem válida (embed inner). `peso_atual > 0` também
    // pegava quem só tem o peso de cadastro (fallback do gatilho) e puxava a média para baixo:
    // 60 pesados + 40 sem pesagem davam média/100 em vez de média/60.
    const { count: animaisAtivosCount } = await applyScope(
      supabase
        .from('animais')
        .select('id, pesagens!inner(id)', { count: 'exact', head: true }) as any,
      tenantId,
      fazendaId
    )
      .eq('status', 'ATIVO')
      .is('deleted_at', null)
      .is('pesagens.deleted_at', null)
      .gt('pesagens.peso', 0);
    const animaisAtivos = animaisAtivosCount || 0;
    // Total de ativos (com ou sem pesagem): o peso total só cobre os pesados e isso precisa estar dito
    const { count: ativosTotalCount } = await applyScope(
      supabase.from('animais').select('id', { count: 'exact', head: true }) as any,
      tenantId,
      fazendaId
    )
      .eq('status', 'ATIVO')
      .is('deleted_at', null);
    const ativosTotal = ativosTotalCount || 0;
    const semPesagem = Math.max(0, ativosTotal - animaisAtivos);
    const pesoMedioRebanho = animaisAtivos > 0 ? pesoTotal / animaisAtivos : 0;

    return {
      data: enrichedData,
      columns,
      stats: [
        {
          label: 'Total de Pesagens',
          subtitle: _lastPesagemDate ? `Última pesagem em ${_lastPesagemDate}` : 'Sem pesagens',
          sparkline: buildSparkline(data, 'data_pesagem', null),
          value:
            pesagensRes.count !== null && pesagensRes.count > 0
              ? pesagensRes.count.toLocaleString()
              : '---',
          change: pesagensRes.count > 0 ? 'Registros no banco' : 'Sem pesagens',
          trend: 'neutral' as const,
          icon: Scale,
          color: 'hsl(var(--brand))',
        },
        {
          label: 'GMD Médio do rebanho',
          subtitle: _lastPesagemDate
            ? `Janela configurada, pesagens com 21+ dias entre si · última em ${_lastPesagemDate}`
            : 'Sem base de cálculo',
          sparkline: buildSparkline(data, 'data_pesagem', 'peso'),
          value: gmdGlobal !== 0 ? `${gmdGlobal.toFixed(3)} kg/dia` : '---',
          change:
            gmdGlobal < 0
              ? 'Rebanho perdendo peso'
              : gmdGlobal > 0
                ? 'Média dos intervalos no rebanho'
                : 'Sem base de cálculo',
          trend:
            gmdGlobal > 0
              ? ('up' as const)
              : gmdGlobal < 0
                ? ('down' as const)
                : ('neutral' as const),
          icon: TrendingUp,
          color: 'hsl(var(--success))',
        },
        {
          label: 'Peso Total Rebanho',
          subtitle: _lastPesagemDate
            ? `Apurado em ${_lastPesagemDate}`
            : `Inventário em ${todayBR()}`,
          sparkline: buildSparkline(data, 'data_pesagem', 'peso'),
          value: pesoTotal > 0 ? `${(pesoTotal / 1000).toFixed(1)} ton` : '---',
          change:
            pesoTotal > 0
              ? semPesagem > 0
                ? `Soma da última pesagem · ${semPesagem} ${semPesagem === 1 ? 'animal' : 'animais'} sem pesagem`
                : 'Soma da última pesagem'
              : 'Sem dados',
          trend: 'neutral' as const,
          icon: Beef,
          color: 'hsl(var(--brand))',
        },
        {
          label: 'Peso Médio por Animal',
          subtitle: 'Último peso de cada animal ativo pesado',
          sparkline: buildSparkline(data, 'data_pesagem', 'peso'),
          value: pesoMedioRebanho > 0 ? `${pesoMedioRebanho.toFixed(1)} kg` : '---',
          change:
            animaisAtivos > 0
              ? `${animaisAtivos} ${animaisAtivos === 1 ? 'animal pesado' : 'animais pesados'}`
              : 'Sem dados',
          trend: 'neutral' as const,
          icon: Activity,
          color: 'hsl(var(--warning))',
        },
      ],
      totalCount: pesagensRes.count || 0,
    };
  } catch (error: any) {
    // Antes o erro era engolido e a tela mostrava "Nenhuma pesagem registrada",
    // escondendo falhas reais. Agora propaga para a UI exibir erro + "tentar de novo".
    console.error('[pesagens] Erro ao carregar:', error);
    throw error;
  }
};
