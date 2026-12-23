import { descreverPrecoPraca, type PrecoPraca } from '../../../lib/precoPraca';
import { useMemo } from 'react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { useTenant } from '../../../contexts/TenantContext';
import { usePermissions } from '../../../hooks/usePermissions';
import { isAdminRole } from '../../../types/tenant';
import { getTodayStr } from '../../../utils/date';
import { fetchAllRows, lerTudo } from '../../../utils/supabasePaging';
import { fetchParametrosPecuaria } from '../../../hooks/useParametrosPecuaria';
import { RENDIMENTO_CARCACA_PADRAO } from '../../../constants/livestock';
import {
  buscarResumo,
  buscarLotacao,
  buscarGmdCard,
  buscarUltimaPesagem,
  calcularPrenhez,
} from '../../../hooks/report-handlers/livestockOverview';
import { montarDre, type LinhaServidorDre } from '../../../utils/dre';
import {
  diaNum,
  isoDeDiaNum,
  serieSemanal,
  projecaoPorLote,
  sparkSaldo,
  metaGmdDosLotes,
  taxaMortalidade,
  type PesagemHome,
  type PontoSerie,
  type ProjecaoLote,
} from '../homeCalc';
import { valorDoRebanho } from '../../../utils/valorRebanho';

// ── Tipos ────────────────────────────────────────────────────────────────────

interface Resumo {
  cabecas: number;
  ativos: number;
  quarentena: number;
  carencia_animais: number;
}
interface Lotacao {
  ua_total?: number;
  capacidade_total?: number;
  media_lotacao?: number;
  area_total?: number;
  pastos_total?: number;
}
export interface Atividade {
  id: string;
  tipo: 'pesagem' | 'sanidade' | 'reproducao';
  titulo: string;
  detalhe: string;
  quando: string;
  href: string;
}
interface Custeio {
  sem_permissao?: boolean;
  animais_total: number;
  animais_na_base: number;
  /** custo com a compra do animal ÷ @ em pé no rebanho */
  custo_arroba: number | null;
  /** custo sem a compra ÷ @ ganhas (a mesma conta do resultado do lote, PCT-15) */
  custo_arroba_produzida?: number | null;
  margem_cabeca: number | null;
}

export interface HomeData {
  resumo: Resumo | null;
  gmd: { gmd: number | null; animais: number } | null;
  ultimaPesagem: string | null;
  lotacao: Lotacao | null;
  prenhez: { taxa: number | null; prenhas: number; diagnosticadas: number } | null;
  serie: PontoSerie[];
  projecao: (ProjecaoLote & { nome: string })[];
  pesoAlvo: number;
  rendimentoPct: number;
  caixa: { saldo: number; spark: { value: number; label: string }[] } | null;
  resultadoMes: {
    receita: number;
    despesas: number;
    resultado: number;
    margem: number | null;
  } | null;
  titulos: {
    pagarVencidas: { qtd: number; valor: number };
    pagarSemana: { qtd: number; valor: number };
    receberVencidas: { qtd: number; valor: number };
  } | null;
  estoque: { valor: number | null; abaixoMinimo: number; itens: number } | null;
  diesel: { litros: number; valor: number | null; abastecimentos: number } | null;
  mortalidade: { pct: number | null; mortes: number } | null;
  custeio: Custeio | null;
  valorRebanho: ReturnType<typeof valorDoRebanho> | null;
  cotacao: {
    value: number;
    date: string;
    anterior: number | null;
    serie: { date: string; value: number }[];
  } | null;
  /** preço da @ na praça do cliente; ausente = usa a cotação CEPEA/SP */
  precoPraca?: { valor: number; semBase: boolean; descricao: string } | null;
  sanidade: { atrasados: number; hoje: number; proximos7: number } | null;
  atividades: Atividade[];
  ecc: { avaliados: number; baixo: number } | null;
  /** meta de GMD cadastrada nos lotes (kg/dia); null = nenhum lote com animais tem meta */
  gmdMetaLotes: number | null;
}

// ── Escopo (tenant / fazenda / visão global) ─────────────────────────────────

function useHomeScope() {
  const { isGlobalMode, activeFarmId, activeTenantId, farms, applyFarmFilter, applyTenantFilter } =
    useFarmFilter();
  const { userProfile } = useTenant();

  const temVisaoGlobal = useMemo(() => {
    if (!userProfile) {
      return false;
    }
    const perms = (userProfile as any).permissoes || userProfile.perfis_usuario?.permissoes || [];
    return isAdminRole(userProfile.role) || (Array.isArray(perms) && perms.includes('global_view'));
  }, [userProfile]);

  // null = tenant inteiro. Em visão global sem permissão global, soma só as fazendas do usuário
  // (as RPCs com fazenda nula devolveriam a empresa toda).
  const escopos: (string | null)[] = !isGlobalMode
    ? activeFarmId
      ? [activeFarmId]
      : []
    : temVisaoGlobal
      ? [null]
      : farms.map((f) => f.id);

  const pronto = !!activeTenantId && (isGlobalMode ? true : !!activeFarmId);
  return {
    tenantId: activeTenantId,
    escopos,
    chaveEscopo: escopos.join(',') || 'nenhum',
    pronto,
    isGlobalMode,
    applyFarmFilter,
    applyTenantFilter,
  };
}

const soma = (a: number, b: unknown) => a + Number(b || 0);

// ── Hook principal ───────────────────────────────────────────────────────────

export function useExecutiveData() {
  const sc = useHomeScope();
  const { can } = usePermissions();
  const podeFinanceiro = can('financeiro', 'read');
  // a chave do perfil para Estoque é 'logistica' (com 'estoque' só administrador via os cartões)
  const podeEstoque = can('logistica', 'read');
  const podePecuaria = can('bovinocultura', 'read');
  const { tenantId, escopos, chaveEscopo, pronto, applyFarmFilter, applyTenantFilter } = sc;
  const hoje = getTodayStr();

  const base = {
    enabled: pronto && !!tenantId,
    staleTime: 60_000,
    retry: 1,
    refetchInterval: 5 * 60_000,
  };
  // Dado do rebanho: sem leitura de Pecuária nem se pergunta (o servidor recusaria).
  const basePecuaria = { ...base, enabled: base.enabled && podePecuaria };
  const key = (nome: string, ...extra: unknown[]) => [
    'home',
    tenantId,
    chaveEscopo,
    nome,
    ...extra,
  ];
  const porEscopo = async <T>(fn: (fazenda: string | null) => Promise<T | null>): Promise<T[]> => {
    const partes = await Promise.all(escopos.map((f) => fn(f)));
    return partes.filter((x) => x !== null) as T[];
  };

  // Rebanho / carência
  const resumo = useQuery({
    ...basePecuaria,
    queryKey: key('resumo'),
    queryFn: async (): Promise<Resumo | null> => {
      const partes = await porEscopo((f) => buscarResumo(tenantId!, f ?? undefined));
      if (!partes.length) {
        return null;
      }
      return partes.reduce(
        (t, r) => ({
          cabecas: t.cabecas + Number(r.cabecas || 0),
          ativos: t.ativos + Number(r.ativos || 0),
          quarentena: t.quarentena + Number(r.quarentena || 0),
          carencia_animais: Number.isFinite(Number(r.carencia_animais))
            ? t.carencia_animais + Number(r.carencia_animais)
            : t.carencia_animais,
        }),
        { cabecas: 0, ativos: 0, quarentena: 0, carencia_animais: 0 }
      );
    },
  });

  // GMD do rebanho (mesma RPC do painel de Bovinocultura) + data da última pesagem
  const gmd = useQuery({
    ...basePecuaria,
    queryKey: key('gmd'),
    queryFn: async () => {
      const partes = await porEscopo((f) => buscarGmdCard(tenantId!, f ?? undefined));
      const ultimas = await Promise.all(
        escopos.map((f) => buscarUltimaPesagem(tenantId!, f ?? undefined))
      );
      const ultimaPesagem = ultimas.filter(Boolean).sort().pop() ?? null;
      const comGmd = partes.filter((g) => g.gmd !== null && g.gmd !== undefined);
      // média ponderada pelo nº de animais de cada escopo
      const animais = comGmd.reduce((s, g) => s + Number(g.animais || 0), 0);
      const valor =
        animais > 0
          ? comGmd.reduce((s, g) => s + Number(g.gmd) * Number(g.animais || 0), 0) / animais
          : comGmd.length
            ? Number(comGmd[0].gmd)
            : null;
      return { gmd: partes.length ? { gmd: valor, animais } : null, ultimaPesagem };
    },
  });

  const lotacao = useQuery({
    ...basePecuaria,
    queryKey: key('lotacao'),
    queryFn: async (): Promise<Lotacao | null> => {
      const partes = await porEscopo((f) => buscarLotacao(tenantId!, f ?? undefined));
      if (!partes.length) {
        return null;
      }
      const ua = partes.reduce((s, l) => soma(s, l.ua_total), 0);
      const cap = partes.reduce((s, l) => soma(s, l.capacidade_total), 0);
      const area = partes.reduce((s, l) => soma(s, (l as Lotacao).area_total), 0);
      return {
        ua_total: ua,
        capacidade_total: cap,
        area_total: area,
        media_lotacao: area > 0 ? ua / area : 0,
        pastos_total: partes.reduce((s, l) => soma(s, l.pastos_total), 0),
      };
    },
  });

  const prenhez = useQuery({
    ...basePecuaria,
    staleTime: 5 * 60_000,
    queryKey: key('prenhez'),
    queryFn: async () => {
      const partes = await porEscopo((f) => calcularPrenhez(tenantId!, f ?? undefined));
      if (!partes.length) {
        return null;
      }
      const prenhas = partes.reduce((s, p) => s + p.prenhas, 0);
      const diag = partes.reduce((s, p) => s + p.diagnosticadas, 0);
      return { taxa: diag > 0 ? (prenhas / diag) * 100 : null, prenhas, diagnosticadas: diag };
    },
  });

  // Pesagens: série semanal real + projeção de abate por lote
  const pesagens = useQuery({
    ...basePecuaria,
    staleTime: 5 * 60_000,
    queryKey: key('pesagens', hoje),
    queryFn: async () => {
      const desde = isoDeDiaNum(diaNum(hoje) - 150);
      const [parametros, rows] = await Promise.all([
        fetchParametrosPecuaria(tenantId!),
        fetchAllRows<any>((a, b) =>
          applyFarmFilter(
            supabase
              .from('pesagens')
              .select(
                'animal_id, peso, data_pesagem, created_at, animais!inner(lote_id, status, deleted_at)'
              )
              .is('deleted_at', null)
              .is('animais.deleted_at', null)
              .in('animais.status', ['ATIVO', 'QUARENTENA'])
              .gte('data_pesagem', desde)
              .order('data_pesagem')
              .order('id')
              .range(a, b)
          )
        ),
      ]);
      const linhas: PesagemHome[] = rows.map((r: any) => ({
        ...r,
        animais: Array.isArray(r.animais) ? r.animais[0] : r.animais,
      }));
      const rend = parametros.rendimentoCarcacaPct; // o que a aba Configurações > Bovinocultura salva
      const projecao = projecaoPorLote(linhas, hoje, parametros.pesoBoiGordo).slice(0, 5);
      const ids = projecao.map((p) => p.loteId).filter((x): x is string => !!x);
      const nomes = new Map<string, string>();
      if (ids.length) {
        const { data } = await supabase.from('lotes').select('id, nome').in('id', ids);
        (data || []).forEach((l: any) => nomes.set(l.id, l.nome));
      }
      return {
        serie: serieSemanal(linhas, hoje, 12, rend),
        projecao: projecao.map((p) => ({
          ...p,
          nome: p.loteId ? (nomes.get(p.loteId) ?? 'Lote') : 'Sem lote',
        })),
        pesoAlvo: parametros.pesoBoiGordo,
        rendimentoPct: rend,
      };
    },
  });

  // Financeiro (somente com leitura de Financeiro)
  const financeiro = useQuery({
    ...base,
    enabled: base.enabled && podeFinanceiro,
    queryKey: key('financeiro', hoje),
    queryFn: async () => {
      const mesIni = `${hoje.slice(0, 8)}01`;
      const em7 = isoDeDiaNum(diaNum(hoje) + 7);
      const desde30 = isoDeDiaNum(diaNum(hoje) - 30);
      const abertos = ['PENDENTE', 'ABERTO', 'PARCIAL', 'pendente', 'aberto', 'parcial'];
      const idsFazendas = escopos.filter((f): f is string => !!f);
      const contasDoEscopo = (q: any) =>
        escopos.includes(null) || idsFazendas.length === 0
          ? q
          : q.or(`fazenda_id.is.null,fazenda_id.in.(${idsFazendas.join(',')})`);

      const [contas, movs, dreMes, pagAb, recAb] = await Promise.all([
        // só contas ativas; conta sem fazenda é da empresa e vale em qualquer escopo
        contasDoEscopo(
          applyTenantFilter(supabase.from('contas_bancarias').select('id, saldo_atual')).eq(
            'ativa',
            true
          )
        ),
        lerTudo<any>(
          applyTenantFilter(
            supabase
              .from('movimentos_bancarios')
              .select('data, tipo, valor, conta_bancaria_id')
              .gte('data', desde30)
              .order('id')
          )
        ),
        // Resultado do mês: a mesma conta de Financeiro > Resultado (DRE), uma chamada por fazenda do escopo
        Promise.all(
          escopos.map((f) =>
            supabase.rpc('financeiro_dre', { p_inicio: mesIni, p_fim: hoje, p_fazenda: f })
          )
        ),
        lerTudo<any>(
          applyFarmFilter(
            supabase
              .from('contas_pagar')
              .select('valor_total, valor_baixado, data_vencimento')
              .in('status', abertos)
              .lte('data_vencimento', em7)
              .order('id')
          )
        ),
        lerTudo<any>(
          applyFarmFilter(
            supabase
              .from('contas_receber')
              .select('valor_total, valor_baixado, data_vencimento')
              .in('status', abertos)
              .lt('data_vencimento', hoje)
              .order('id')
          )
        ),
      ]);

      const contasAtivas = (contas.data as any[]) || [];
      const idsContas = new Set(contasAtivas.map((c) => c.id));
      const saldo = contasAtivas.reduce((s, c) => soma(s, c.saldo_atual), 0);
      // se a conta falhar, o card fica sem dado; o saldo e os títulos continuam aparecendo
      const dre = dreMes.some((r) => r.error)
        ? null
        : montarDre(
            dreMes.flatMap((r) => (r.data || []) as unknown as LinhaServidorDre[]),
            mesIni,
            hoje
          );
      const saldoAberto = (t: any) => Number(t.valor_total || 0) - Number(t.valor_baixado || 0);
      const agrega = (lista: any[]) => ({
        qtd: lista.length,
        valor: lista.reduce((s, t) => s + saldoAberto(t), 0),
      });
      const pagar = (pagAb.data as any[]) || [];
      return {
        caixa: {
          saldo,
          spark: sparkSaldo(
            saldo,
            ((movs.data as any[]) || []).filter((m) => idsContas.has(m.conta_bancaria_id)),
            hoje
          ),
        },
        resultadoMes: dre && {
          receita: dre.receitaLiquida,
          despesas: Math.round((dre.receitaLiquida - dre.resultado) * 100) / 100,
          resultado: dre.resultado,
          margem: dre.margemPct,
        },
        titulos: {
          pagarVencidas: agrega(pagar.filter((t) => t.data_vencimento < hoje)),
          pagarSemana: agrega(pagar.filter((t) => t.data_vencimento >= hoje)),
          receberVencidas: agrega((recAb.data as any[]) || []),
        },
      };
    },
  });

  // Estoque (valor em R$ só para quem lê Financeiro)
  const estoque = useQuery({
    ...base,
    enabled: base.enabled && podeEstoque,
    queryKey: key('estoque', podeFinanceiro),
    queryFn: async () => {
      const rows = await fetchAllRows<any>((a, b) =>
        applyFarmFilter(
          supabase
            .from('produtos')
            .select('estoque_atual, estoque_minimo, custo_medio')
            .is('deleted_at', null)
            .neq('is_active', false)
            .order('id')
            .range(a, b)
        )
      );
      return {
        itens: rows.length,
        abaixoMinimo: rows.filter(
          (r) => Number(r.estoque_minimo) > 0 && Number(r.estoque_atual) <= Number(r.estoque_minimo)
        ).length,
        // saldo negativo não abate o valor do estoque
        valor: podeFinanceiro
          ? rows.reduce(
              (s, r) => s + Math.max(0, Number(r.estoque_atual || 0)) * Number(r.custo_medio || 0),
              0
            )
          : null,
      };
    },
  });

  const diesel = useQuery({
    ...base,
    enabled: base.enabled && can('frota', 'read'),
    queryKey: key('diesel', hoje),
    queryFn: async () => {
      const desde = isoDeDiaNum(diaNum(hoje) - 30);
      const rows = await fetchAllRows<any>((a, b) =>
        applyFarmFilter(
          supabase
            .from('abastecimentos')
            .select('litros, valor_total')
            .gte('data', desde)
            .order('id')
            .range(a, b)
        )
      );
      return {
        litros: rows.reduce((s, r) => soma(s, r.litros), 0),
        valor: podeFinanceiro ? rows.reduce((s, r) => soma(s, r.valor_total), 0) : null,
        abastecimentos: rows.length,
      };
    },
  });

  // Mortalidade 12 meses ÷ rebanho médio
  const mortalidade = useQuery({
    ...basePecuaria,
    staleTime: 10 * 60_000,
    queryKey: key('mortalidade', hoje),
    queryFn: async () => {
      const d12 = isoDeDiaNum(diaNum(hoje) - 365);
      const [mortes, inicio, fim] = await Promise.all([
        applyFarmFilter(
          supabase
            .from('animais')
            .select('id', { count: 'exact', head: true })
            .is('deleted_at', null)
            .eq('status', 'MORTO')
            .gte('baixa_data', d12)
        ),
        applyFarmFilter(
          supabase
            .from('animais')
            .select('id', { count: 'exact', head: true })
            .is('deleted_at', null)
            .not('status', 'in', '("EXCLUIDO","A_CHEGAR")')
            .lte('created_at', `${d12}T23:59:59`)
            .or(`baixa_data.is.null,baixa_data.gt.${d12}`)
        ),
        applyFarmFilter(
          supabase
            .from('animais')
            .select('id', { count: 'exact', head: true })
            .is('deleted_at', null)
            // INT-21: animal embarcado ainda é do rebanho (fn_no_rebanho no servidor)
            .in('status', ['ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO'])
        ),
      ]);
      const m = mortes.count ?? 0;
      return { mortes: m, pct: taxaMortalidade(m, inicio.count ?? 0, fim.count ?? 0) };
    },
  });

  // Cotação CEPEA (independe de fazenda)
  const cotacao = useQuery({
    queryKey: ['home', 'cotacao_arroba'],
    staleTime: 5 * 60_000,
    enabled: !!tenantId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('vw_mercado_cotacoes')
        .select('date, value')
        .eq('indicator', 'boi_gordo_cepea')
        .eq('principal', true)
        .order('date', { ascending: false })
        .limit(30);
      if (error || !data?.length) {
        return null;
      }
      const serie = data.map((r: any) => ({ date: String(r.date), value: Number(r.value) }));
      return {
        value: serie[0].value,
        date: serie[0].date,
        anterior: serie[1]?.value ?? null,
        serie,
      };
    },
  });

  // FRO-08: preço da @ na praça do cliente (base/ofertas); sem resposta, cai na CEPEA/SP.
  const precoPraca = useQuery({
    queryKey: ['home', 'preco_praca', tenantId, sc.chaveEscopo],
    staleTime: 5 * 60_000,
    enabled: !!tenantId && sc.pronto,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('fn_preco_boi_praca', {
        p_tenant_id: tenantId,
        p_fazenda_id: sc.escopos.length === 1 ? sc.escopos[0] : null,
      } as any);
      return error ? null : (data as PrecoPraca | null);
    },
  });

  const cotacaoValor = precoPraca.data?.valor ?? cotacao.data?.value ?? null;
  const custeio = useQuery({
    ...base,
    enabled: base.enabled && podeFinanceiro,
    staleTime: 10 * 60_000,
    queryKey: key(
      'custeio',
      pesagens.data?.rendimentoPct ?? RENDIMENTO_CARCACA_PADRAO,
      cotacaoValor
    ),
    queryFn: async (): Promise<Custeio | null> => {
      const partes = await porEscopo(async (f) => {
        const { data, error } = await supabase.rpc('get_dashboard_custeio', {
          p_tenant_id: tenantId!,
          p_fazenda_id: f,
          p_rendimento_pct: pesagens.data?.rendimentoPct ?? RENDIMENTO_CARCACA_PADRAO,
          p_preco_arroba: cotacaoValor,
        } as any);
        return error ? null : (data as Custeio);
      });
      // custo por @ não se soma entre fazendas: só exibe quando há um escopo único
      return partes.length === 1 ? partes[0] : null;
    },
  });

  // Valor do rebanho a mercado por categoria (utils/valorRebanho)
  const valorRebanho = useQuery({
    ...base,
    enabled: base.enabled && podeFinanceiro,
    staleTime: 10 * 60_000,
    queryKey: key('valor_rebanho', cotacaoValor, pesagens.data?.rendimentoPct),
    queryFn: async () => {
      // Peso atual de cada animal (última pesagem; sem pesagem, o peso de entrada). A soma só das
      // pesagens deixava de fora o gado comprado que ainda não passou na balança.
      const rows = await fetchAllRows<any>((a, b) =>
        applyFarmFilter(
          supabase
            .from('animais')
            .select('categoria, finalidade, peso_atual, peso_inicial')
            .is('deleted_at', null)
            .in('status', ['ATIVO', 'QUARENTENA'])
            .order('id')
            .range(a, b)
        )
      );
      const { data: bezerro } = await supabase
        .from('vw_mercado_cotacoes' as any)
        .select('value')
        .eq('indicator', 'bezerro_ms_cepea')
        .eq('principal', true)
        .order('date', { ascending: false })
        .limit(1);
      return valorDoRebanho(
        rows,
        cotacaoValor,
        Number((bezerro as any)?.[0]?.value) || null,
        pesagens.data?.rendimentoPct ?? RENDIMENTO_CARCACA_PADRAO
      );
    },
  });

  // Manejos sanitários (atrasados / hoje / próximos 7 dias)
  const sanidade = useQuery({
    ...basePecuaria,
    queryKey: key('sanidade', hoje),
    queryFn: async () => {
      const em7 = isoDeDiaNum(diaNum(hoje) + 7);
      const { data, error } = await lerTudo<any>(
        applyFarmFilter(
          supabase
            .from('sanidade')
            .select('data_manejo')
            .in('status', ['PENDENTE', 'AGENDADO'])
            .is('deleted_at', null)
            .lte('data_manejo', em7)
            .order('id')
        )
      );
      if (error) {
        throw new Error(error.message);
      }
      const datas = ((data as any[]) || []).map((r) => String(r.data_manejo).slice(0, 10));
      return {
        atrasados: datas.filter((d) => d < hoje).length,
        hoje: datas.filter((d) => d === hoje).length,
        proximos7: datas.filter((d) => d > hoje).length,
      };
    },
  });

  // Feed real de atividades (pesagens, manejos sanitários e eventos reprodutivos)
  const atividades = useQuery({
    ...basePecuaria,
    queryKey: key('atividades'),
    queryFn: async (): Promise<Atividade[]> => {
      const seguro = async <T>(p: PromiseLike<{ data: T[] | null; error: unknown }>) => {
        try {
          const r = await p;
          return r.error ? [] : (r.data ?? []);
        } catch {
          return [];
        }
      };
      const [pes, san, rep] = await Promise.all([
        seguro<any>(
          applyFarmFilter(
            supabase
              .from('pesagens')
              .select('id, created_at, peso, observacao, animais(brinco)')
              .is('deleted_at', null)
              .order('created_at', { ascending: false })
              .limit(8)
          )
        ),
        seguro<any>(
          applyFarmFilter(
            supabase
              .from('sanidade')
              .select('id, created_at, produto, titulo, status')
              .not('status', 'in', '(PENDENTE,AGENDADO)')
              .is('deleted_at', null)
              .order('created_at', { ascending: false })
              .limit(8)
          )
        ),
        seguro<any>(
          applyFarmFilter(
            supabase
              .from('eventos_reprodutivos')
              .select('id, created_at, tipo_evento, resultado, animais(brinco)')
              .is('deleted_at', null)
              .order('created_at', { ascending: false })
              .limit(8)
          )
        ),
      ]);
      const brinco = (r: any) => {
        const a = Array.isArray(r.animais) ? r.animais[0] : r.animais;
        return a?.brinco ? `#${a.brinco}` : 'Animal';
      };
      const itens: Atividade[] = [
        ...pes.map((r: any) => ({
          id: `p-${r.id}`,
          tipo: 'pesagem' as const,
          titulo: `Pesagem · ${brinco(r)}`,
          detalhe: `${Number(r.peso).toLocaleString('pt-BR', { maximumFractionDigits: 1 })} kg${r.observacao ? ` · ${r.observacao}` : ''}`,
          quando: r.created_at,
          href: '/bovinocultura/pesagem',
        })),
        ...san.map((r: any) => ({
          id: `s-${r.id}`,
          tipo: 'sanidade' as const,
          titulo: 'Manejo sanitário',
          detalhe: r.produto || r.titulo || 'Manejo registrado',
          quando: r.created_at,
          href: '/bovinocultura/sanidade',
        })),
        ...rep.map((r: any) => ({
          id: `r-${r.id}`,
          tipo: 'reproducao' as const,
          titulo: `Reprodução · ${brinco(r)}`,
          detalhe: [r.tipo_evento, r.resultado].filter(Boolean).join(' · ') || 'Evento registrado',
          quando: r.created_at,
          href: '/bovinocultura/reproducao',
        })),
      ];
      return itens
        .filter((i) => i.quando)
        .sort((a, b) => String(b.quando).localeCompare(String(a.quando)))
        .slice(0, 12);
    },
  });

  // ECC (escala 1–5): último escore de cada animal que está no rebanho; "baixo" = abaixo de 3
  const ecc = useQuery({
    ...basePecuaria,
    staleTime: 10 * 60_000,
    queryKey: key('ecc'),
    queryFn: async () => {
      const rows = await fetchAllRows<any>((a, b) =>
        applyFarmFilter(
          supabase
            .from('eventos_reprodutivos')
            .select('animal_id, ecc, data_evento, animais!inner(status, deleted_at)')
            .is('deleted_at', null)
            .is('animais.deleted_at', null)
            .in('animais.status', ['ATIVO', 'QUARENTENA'])
            .not('ecc', 'is', null)
            .order('data_evento', { ascending: false })
            .order('id')
            .range(a, b)
        )
      );
      const ultimo = new Map<string, number>();
      for (const r of rows) {
        if (!ultimo.has(r.animal_id)) {
          ultimo.set(r.animal_id, Number(r.ecc));
        }
      }
      const notas = [...ultimo.values()].filter((n) => Number.isFinite(n) && n > 0);
      return { avaliados: notas.length, baixo: notas.filter((n) => n < 3).length };
    },
  });

  // Meta de GMD: a que está no cadastro dos lotes com animais (REL-03)
  const metaGmd = useQuery({
    ...basePecuaria,
    staleTime: 10 * 60_000,
    queryKey: key('meta_gmd'),
    queryFn: async () => {
      const { data, error } = await applyFarmFilter(
        supabase
          .from('lotes')
          .select('gmd_alvo, animais(count)')
          .is('deleted_at', null)
          .gt('gmd_alvo', 0)
          .is('animais.deleted_at', null)
          .in('animais.status', ['ATIVO', 'QUARENTENA'])
          .limit(1000)
      );
      if (error) {
        throw new Error(error.message);
      }
      return metaGmdDosLotes(
        ((data as any[]) || []).map((l) => ({
          gmd_alvo: l.gmd_alvo,
          cabecas: l.animais?.[0]?.count,
        }))
      );
    },
  });

  const consultas = [
    resumo,
    gmd,
    lotacao,
    prenhez,
    pesagens,
    financeiro,
    estoque,
    diesel,
    mortalidade,
    cotacao,
    custeio,
    valorRebanho,
    sanidade,
    atividades,
    ecc,
    metaGmd,
  ];

  const data: HomeData = {
    resumo: resumo.data ?? null,
    gmd: gmd.data?.gmd ?? null,
    ultimaPesagem: gmd.data?.ultimaPesagem ?? null,
    lotacao: lotacao.data ?? null,
    prenhez: prenhez.data ?? null,
    serie: pesagens.data?.serie ?? [],
    projecao: pesagens.data?.projecao ?? [],
    pesoAlvo: pesagens.data?.pesoAlvo ?? 500,
    rendimentoPct: pesagens.data?.rendimentoPct ?? RENDIMENTO_CARCACA_PADRAO,
    caixa: financeiro.data?.caixa ?? null,
    resultadoMes: financeiro.data?.resultadoMes ?? null,
    titulos: financeiro.data?.titulos ?? null,
    estoque: estoque.data ?? null,
    diesel: diesel.data ?? null,
    mortalidade: mortalidade.data ?? null,
    custeio: custeio.data ?? null,
    valorRebanho: valorRebanho.data ?? null,
    cotacao: cotacao.data ?? null,
    precoPraca:
      precoPraca.data?.valor != null
        ? {
            valor: Number(precoPraca.data.valor),
            semBase: precoPraca.data.origem === 'INDICADOR_SP_SEM_BASE',
            descricao: descreverPrecoPraca(precoPraca.data),
          }
        : null,
    sanidade: sanidade.data ?? null,
    atividades: atividades.data ?? [],
    ecc: ecc.data ?? null,
    gmdMetaLotes: metaGmd.data ?? null,
  };

  return {
    data,
    carregando: consultas.some((c) => c.isLoading && c.fetchStatus !== 'idle'),
    erros: {
      resumo: resumo.isError,
      gmd: gmd.isError,
      lotacao: lotacao.isError,
      pesagens: pesagens.isError,
      financeiro: financeiro.isError,
      atividades: atividades.isError,
    },
    atualizadoEm: Math.max(0, ...consultas.map((c) => c.dataUpdatedAt || 0)) || null,
    atualizando: consultas.some((c) => c.isFetching),
    recarregar: () => consultas.forEach((c) => void c.refetch()),
    podeFinanceiro,
    podeEstoque,
    podePecuaria,
    escopoVazio: sc.escopos.length === 0,
  };
}
