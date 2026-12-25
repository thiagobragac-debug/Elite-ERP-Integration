import { descreverPrecoPraca, type PrecoPraca } from '../../../lib/precoPraca';
import { useMemo } from 'react';
import { useQuery, useQueryClient, type UseQueryOptions } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { filtroDeEspecie, soDaEspecie, usaMetasDoGado } from '../../../constants/especies';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { useTenant } from '../../../contexts/TenantContext';
import { usePermissions } from '../../../hooks/usePermissions';
import { isAdminRole } from '../../../types/tenant';
import { getTodayStr } from '../../../utils/date';
import { fetchAllRows, lerTudo } from '../../../utils/supabasePaging';
import { fetchParametrosPecuaria } from '../../../hooks/useParametrosPecuaria';
import { pesoVivoParaArrobas, RENDIMENTO_CARCACA_PADRAO } from '../../../constants/livestock';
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
  fatosDosLotes,
  serieSemanal,
  projecaoPorLote,
  sparkSaldo,
  metaGmdDosLotes,
  taxaMortalidade,
  type PesagemHome,
  type PontoSerie,
  type ProjecaoLote,
} from '../homeCalc';
import {
  agruparRebanho,
  rebanhoPorCategoria,
  valorDoRebanho,
  type AnimalValor,
  type LinhaCategoria,
} from '../../../utils/valorRebanho';
import { capacidadeEfetiva } from '../../../utils/pastagem';
import { STATUS_REBANHO_VIVO } from '../../../utils/animalUtils';
import { lerPainelAgregado, type PainelAgregado } from './painelAgregado';
import { filaDoPainel } from '../../../lib/filaDeConsultas';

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
  /** na seca, `capacidade_total` já vem reduzida */
  seca?: boolean;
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

/** De onde vem cada número do painel: serve para dizer qual não carregou (PNL-03). */
export type FonteHome =
  | 'resumo'
  | 'gmd'
  | 'lotacao'
  | 'prenhez'
  | 'pesagens'
  | 'financeiro'
  | 'dre'
  | 'estoque'
  | 'diesel'
  | 'mortalidade'
  | 'cotacao'
  | 'custeio'
  | 'valorRebanho'
  | 'categorias'
  | 'sanidade'
  | 'atividades'
  | 'ecc'
  | 'metaGmd';

export interface HomeData {
  resumo: Resumo | null;
  gmd: { gmd: number | null; animais: number } | null;
  ultimaPesagem: string | null;
  lotacao: Lotacao | null;
  prenhez: { taxa: number | null; prenhas: number; diagnosticadas: number } | null;
  serie: PontoSerie[];
  projecao: ProjecaoLote[];
  /** existe lote com pesagem recente, mas nenhum de recria ou engorda */
  semLoteDeEngorda: boolean;
  categorias: LinhaCategoria[];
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
    receberSemana: { qtd: number; valor: number };
  } | null;
  estoque: {
    valor: number | null;
    abaixoMinimo: number;
    /** insumos com lote vencido ou perto de vencer (no prazo de alerta da empresa) */
    vencendo: number;
  } | null;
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
  const {
    isGlobalMode,
    activeFarmId,
    activeTenantId,
    farms,
    applyFarmFilter,
    applyTenantFilter,
    especieId,
    especies = [],
  } = useFarmFilter();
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
    especieId,
    especies,
  };
}

const soma = (a: number, b: unknown) => a + Number(b || 0);

/** Consulta que o painel não pode ignorar: erro vira exceção, nunca lista vazia (PNL-03). */
function exigir<R extends { error: { message: string } | null }>(r: R): R {
  if (r.error) {
    throw new Error(r.error.message);
  }
  return r;
}

/** Quinze minutos; com economia de dados ligada no celular, só quando a pessoa pede. */
const INTERVALO_ATUALIZACAO = 15 * 60_000;
const economiaDeDados = () =>
  (navigator as { connection?: { saveData?: boolean } }).connection?.saveData === true;

/** useQuery que passa pela fila do painel. Enquanto espera a vez, a consulta conta como carregando. */
function useConsulta<T>(
  prioridade: number,
  opcoes: Omit<UseQueryOptions<T>, 'queryFn'> & { queryFn: () => Promise<T> }
) {
  return useQuery<T>({
    ...opcoes,
    queryFn: () => filaDoPainel(prioridade, opcoes.queryFn),
  });
}

/** Ordem de chegada: indicadores do topo, "Hoje na fazenda", gráfico e próximos passos, atividades. */
const TOPO = 0;
const DIA = 1;
const GRAFICO = 2;
const FIM = 3;

// ── Hook principal ───────────────────────────────────────────────────────────

/**
 * `noTopo`: as fontes dos indicadores que a pessoa vê. O que só serve a um indicador fora da tela não é
 * consultado; escolhido em "Personalizar", ele passa a carregar.
 */
export function useExecutiveData(noTopo: ReadonlySet<FonteHome>) {
  const queryClient = useQueryClient();
  const sc = useHomeScope();
  const { can } = usePermissions();
  const podeFinanceiro = can('financeiro', 'read');
  // a chave do perfil para Estoque é 'logistica' (com 'estoque' só administrador via os cartões)
  const podeEstoque = can('logistica', 'read');
  const podePecuaria = can('bovinocultura', 'read');
  const { tenantId, escopos, chaveEscopo, pronto, applyFarmFilter, applyTenantFilter } = sc;
  const hoje = getTodayStr();
  const vez = (fonte: FonteHome, senao: number) => (noTopo.has(fonte) ? TOPO : senao);
  const usaPreco = noTopo.has('custeio') || noTopo.has('valorRebanho');

  const base = {
    enabled: pronto && !!tenantId,
    staleTime: 60_000,
    retry: 1,
    refetchInterval: () => (economiaDeDados() ? (false as const) : INTERVALO_ATUALIZACAO),
    refetchIntervalInBackground: false,
  };
  const key = (nome: string, ...extra: unknown[]) => [
    'home',
    tenantId,
    chaveEscopo,
    nome,
    ...extra,
  ];

  // Com mais de uma criação, os números do rebanho são os da principal: a que tem mais animais.
  const variasCriacoes = podePecuaria && sc.especies.length > 1;
  const principal = useQuery({
    queryKey: key('criacao_principal', sc.especies.join()),
    enabled: base.enabled && variasCriacoes,
    staleTime: 10 * 60_000,
    retry: 1,
    queryFn: async () => {
      const contagens = await Promise.all(
        sc.especies.map((id) =>
          soDaEspecie(
            applyFarmFilter(
              supabase
                .from('animais')
                .select('id', { count: 'exact', head: true })
                .is('deleted_at', null)
                .in('status', [...STATUS_REBANHO_VIVO])
            ),
            id
          )
        )
      );
      const cabecas = contagens.map((r) => exigir(r).count ?? 0);
      return sc.especies[cabecas.indexOf(Math.max(...cabecas))];
    },
  });
  const criacaoPrincipal = variasCriacoes
    ? (principal.data ?? (principal.isError ? sc.especies[0] : null))
    : null;
  const especie = variasCriacoes ? criacaoPrincipal : sc.especieId;
  const esperandoPrincipal = base.enabled && variasCriacoes && !criacaoPrincipal;
  // Dado do rebanho: sem leitura de Pecuária nem se pergunta (o servidor recusaria).
  const basePecuaria = { ...base, enabled: base.enabled && podePecuaria && !esperandoPrincipal };
  const doRebanho = (consulta: unknown) => soDaEspecie(applyFarmFilter(consulta), especie);
  const keyRebanho = (nome: string, ...extra: unknown[]) =>
    key(nome, ...extra, ...(especie ? [especie] : []));

  const porEscopo = async <T>(fn: (fazenda: string | null) => Promise<T | null>): Promise<T[]> => {
    const partes = await Promise.all(escopos.map((f) => fn(f)));
    return partes.filter((x) => x !== null) as T[];
  };

  // Rebanho / carência
  const resumo = useConsulta(vez('resumo', DIA), {
    ...basePecuaria,
    queryKey: keyRebanho('resumo'),
    queryFn: async (): Promise<Resumo | null> => {
      const partes = await porEscopo((f) => buscarResumo(tenantId!, f ?? undefined, especie));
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
  const gmd = useConsulta(vez('gmd', GRAFICO), {
    ...basePecuaria,
    queryKey: keyRebanho('gmd'),
    queryFn: async () => {
      const partes = await porEscopo((f) => buscarGmdCard(tenantId!, f ?? undefined, especie));
      const ultimas = await Promise.all(
        escopos.map((f) => buscarUltimaPesagem(tenantId!, f ?? undefined, especie))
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

  const lotacao = useConsulta(TOPO, {
    ...basePecuaria,
    enabled: basePecuaria.enabled && noTopo.has('lotacao'),
    queryKey: key('lotacao'),
    queryFn: async (): Promise<Lotacao | null> => {
      const partes = await porEscopo((f) => buscarLotacao(tenantId!, f ?? undefined));
      if (!partes.length) {
        return null;
      }
      const ua = partes.reduce((s, l) => soma(s, l.ua_total), 0);
      const cap = partes.reduce((s, l) => soma(s, l.capacidade_total), 0);
      const area = partes.reduce((s, l) => soma(s, (l as Lotacao).area_total), 0);
      // UA/ha é sobre a área em uso (sem descanso e reforma), como na tela de Pastos: vem da média do servidor
      const areaEmUso = partes.reduce((s, l) => {
        const media = Number(l.media_lotacao) || 0;
        return (
          s + (media > 0 ? Number(l.ua_total) / media : Number((l as Lotacao).area_total) || 0)
        );
      }, 0);
      // PNL-01: na seca vale a capacidade reduzida, a mesma conta do painel da Bovinocultura
      const { capacidade, seca } = capacidadeEfetiva(cap, await fetchParametrosPecuaria(tenantId!));
      return {
        ua_total: ua,
        capacidade_total: capacidade,
        seca,
        area_total: area,
        media_lotacao: areaEmUso > 0 ? ua / areaEmUso : 0,
        pastos_total: partes.reduce((s, l) => soma(s, l.pastos_total), 0),
      };
    },
  });

  const prenhez = useConsulta(TOPO, {
    ...basePecuaria,
    enabled: basePecuaria.enabled && noTopo.has('prenhez'),
    staleTime: 5 * 60_000,
    queryKey: keyRebanho('prenhez'),
    queryFn: async () => {
      const partes = await porEscopo((f) => calcularPrenhez(tenantId!, f ?? undefined, especie));
      if (!partes.length) {
        return null;
      }
      const prenhas = partes.reduce((s, p) => s + p.prenhas, 0);
      const diag = partes.reduce((s, p) => s + p.diagnosticadas, 0);
      return { taxa: diag > 0 ? (prenhas / diag) * 100 : null, prenhas, diagnosticadas: diag };
    },
  });

  // PNL-05: série, lotes, rebanho por categoria e escore já somados no servidor, numa chamada.
  // null = a função ainda não existe neste banco: as consultas abaixo leem as linhas e somam aqui.
  const agregado = useConsulta(usaPreco || noTopo.has('ecc') ? TOPO : GRAFICO, {
    ...basePecuaria,
    enabled: basePecuaria.enabled && escopos.length > 0,
    staleTime: 5 * 60_000,
    queryKey: keyRebanho('agregado', hoje),
    queryFn: (): Promise<PainelAgregado | null> =>
      lerPainelAgregado(
        tenantId!,
        escopos.includes(null) ? null : escopos.filter((f): f is string => !!f),
        especie
      ),
  });
  const somarAqui = basePecuaria.enabled && agregado.isSuccess && agregado.data === null;

  const parametros = useConsulta(usaPreco ? TOPO : GRAFICO, {
    ...basePecuaria,
    staleTime: 10 * 60_000,
    queryKey: key('parametros'),
    queryFn: () => fetchParametrosPecuaria(tenantId!),
  });
  const rendimentoPct = parametros.data?.rendimentoCarcacaPct ?? RENDIMENTO_CARCACA_PADRAO;

  // Pesagens: série semanal real + o que se sabe de cada lote
  const pesagens = useConsulta(GRAFICO, {
    ...basePecuaria,
    enabled: somarAqui,
    staleTime: 5 * 60_000,
    queryKey: keyRebanho('pesagens', hoje),
    queryFn: async () => {
      const desde = isoDeDiaNum(diaNum(hoje) - 150);
      const [rows, lotes, currais] = await Promise.all([
        fetchAllRows<any>((a, b) =>
          doRebanho(
            supabase
              .from('pesagens')
              .select(
                'animal_id, peso, data_pesagem, created_at, animais!inner(lote_id, sexo, categoria, status, deleted_at)'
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
        lerTudo<any>(
          applyTenantFilter(
            supabase
              .from('lotes')
              .select('id, nome, finalidade, peso_alvo')
              .is('deleted_at', null)
              .order('id')
          )
        ).then(exigir),
        lerTudo<any>(
          applyTenantFilter(
            supabase
              .from('confinamento')
              .select('lote_id')
              .eq('status', 'active')
              .is('deleted_at', null)
              .order('id')
          )
        ).then(exigir),
      ]);
      const linhas: PesagemHome[] = rows.map((r: any) => ({
        ...r,
        animais: Array.isArray(r.animais) ? r.animais[0] : r.animais,
      }));
      const confinados = new Set(currais.data.map((c) => c.lote_id));
      return {
        serie: serieSemanal(linhas, hoje, 12),
        lotes: fatosDosLotes(
          linhas,
          hoje,
          lotes.data.map((l) => ({
            loteId: l.id,
            nome: l.nome,
            finalidade: l.finalidade,
            pesoAlvo: l.peso_alvo,
            confinado: confinados.has(l.id),
          }))
        ),
      };
    },
  });

  // Financeiro (somente com leitura de Financeiro)
  const financeiro = useConsulta(vez('financeiro', DIA), {
    ...base,
    enabled: base.enabled && podeFinanceiro,
    queryKey: key('financeiro', hoje),
    queryFn: async () => {
      const em7 = isoDeDiaNum(diaNum(hoje) + 7);
      const desde30 = isoDeDiaNum(diaNum(hoje) - 30);
      const abertos = ['PENDENTE', 'ABERTO', 'PARCIAL', 'pendente', 'aberto', 'parcial'];
      const idsFazendas = escopos.filter((f): f is string => !!f);
      const contasDoEscopo = (q: any) =>
        escopos.includes(null) || idsFazendas.length === 0
          ? q
          : q.or(`fazenda_id.is.null,fazenda_id.in.(${idsFazendas.join(',')})`);

      const [contas, movs, pagAb, recAb] = await Promise.all([
        // só contas ativas; conta sem fazenda é da empresa e vale em qualquer escopo
        contasDoEscopo(
          applyTenantFilter(supabase.from('contas_bancarias').select('id, saldo_atual')).eq(
            'ativa',
            true
          )
        ).then(exigir),
        lerTudo<any>(
          applyTenantFilter(
            supabase
              .from('movimentos_bancarios')
              .select('data, tipo, valor, conta_bancaria_id')
              .gte('data', desde30)
              .order('id')
          )
        ).then(exigir),
        lerTudo<any>(
          applyFarmFilter(
            supabase
              .from('contas_pagar')
              .select('valor_total, data_vencimento')
              .in('status', abertos)
              .lte('data_vencimento', em7)
              .order('id')
          )
        ).then(exigir),
        lerTudo<any>(
          applyFarmFilter(
            supabase
              .from('contas_receber')
              .select('valor_total, data_vencimento')
              .in('status', abertos)
              .lte('data_vencimento', em7)
              .order('id')
          )
        ).then(exigir),
      ]);

      const contasAtivas = (contas.data as any[]) || [];
      const idsContas = new Set(contasAtivas.map((c) => c.id));
      const saldo = contasAtivas.reduce((s, c) => soma(s, c.saldo_atual), 0);
      // em aberto, valor_total já é o saldo: a baixa parcial o reduz no banco
      const saldoAberto = (t: any) => Number(t.valor_total || 0);
      const agrega = (lista: any[]) => ({
        qtd: lista.length,
        valor: lista.reduce((s, t) => s + saldoAberto(t), 0),
      });
      const pagar = pagAb.data as any[];
      const receber = recAb.data as any[];
      return {
        caixa: {
          saldo,
          spark: sparkSaldo(
            saldo,
            (movs.data as any[]).filter((m) => idsContas.has(m.conta_bancaria_id)),
            hoje
          ),
        },
        titulos: {
          pagarVencidas: agrega(pagar.filter((t) => t.data_vencimento < hoje)),
          pagarSemana: agrega(pagar.filter((t) => t.data_vencimento >= hoje)),
          receberVencidas: agrega(receber.filter((t) => t.data_vencimento < hoje)),
          receberSemana: agrega(receber.filter((t) => t.data_vencimento >= hoje)),
        },
      };
    },
  });

  // Resultado do mês: a mesma conta de Financeiro > Resultado (DRE), uma chamada por fazenda do escopo.
  // À parte do caixa: se falhar, só o cartão dele avisa.
  const resultadoMes = useConsulta(TOPO, {
    ...base,
    enabled: base.enabled && podeFinanceiro && noTopo.has('dre'),
    queryKey: key('dre', hoje),
    queryFn: async () => {
      const mesIni = `${hoje.slice(0, 8)}01`;
      const partes = await Promise.all(
        escopos.map((f) =>
          supabase
            .rpc('financeiro_dre', { p_inicio: mesIni, p_fim: hoje, p_fazenda: f })
            .then(exigir)
        )
      );
      const dre = montarDre(
        partes.flatMap((r) => (r.data || []) as unknown as LinhaServidorDre[]),
        mesIni,
        hoje
      );
      return {
        receita: dre.receitaLiquida,
        despesas: Math.round((dre.receitaLiquida - dre.resultado) * 100) / 100,
        resultado: dre.resultado,
        margem: dre.margemPct,
      };
    },
  });

  // Estoque (valor em R$ só para quem lê Financeiro)
  const estoque = useConsulta(vez('estoque', DIA), {
    ...base,
    enabled: base.enabled && podeEstoque,
    queryKey: key('estoque', podeFinanceiro),
    queryFn: async () => {
      // Os mesmos números do painel do Estoque, por depósito da fazenda. O saldo que está no cadastro do insumo
      // soma todas as fazendas, e filtrar o cadastro por fazenda deixava insumo de fora.
      const partes = await porEscopo(
        async (f) =>
          exigir(
            await supabase.rpc('get_inventory_dashboard_stats', {
              p_tenant_id: tenantId!,
              p_fazenda_id: f,
            } as any)
          ).data as Record<string, unknown> | null
      );
      const total = (campo: string) => partes.reduce((s, p) => soma(s, p[campo]), 0);
      return {
        abaixoMinimo: total('itens_ruptura'),
        vencendo: total('itens_maturidade'),
        valor: podeFinanceiro ? total('capital_imobilizado') : null,
      };
    },
  });

  const diesel = useConsulta(TOPO, {
    ...base,
    enabled: base.enabled && can('frota', 'read') && noTopo.has('diesel'),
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
  const mortalidade = useConsulta(TOPO, {
    ...basePecuaria,
    enabled: basePecuaria.enabled && noTopo.has('mortalidade'),
    staleTime: 10 * 60_000,
    queryKey: keyRebanho('mortalidade', hoje),
    queryFn: async () => {
      const d12 = isoDeDiaNum(diaNum(hoje) - 365);
      const [mortes, inicio, fim] = await Promise.all([
        doRebanho(
          supabase
            .from('animais')
            .select('id', { count: 'exact', head: true })
            .is('deleted_at', null)
            .eq('status', 'MORTO')
            .gte('baixa_data', d12)
        ),
        doRebanho(
          supabase
            .from('animais')
            .select('id', { count: 'exact', head: true })
            .is('deleted_at', null)
            .not('status', 'in', '("EXCLUIDO","A_CHEGAR")')
            // estava aqui há 12 meses: pela data de entrada; sem ela, pela de cadastro
            .or(
              `data_entrada.lte.${d12},and(data_entrada.is.null,created_at.lte.${d12}T23:59:59-03:00)`
            )
            .or(`baixa_data.is.null,baixa_data.gt.${d12}`)
        ),
        doRebanho(
          supabase
            .from('animais')
            .select('id', { count: 'exact', head: true })
            .is('deleted_at', null)
            // INT-21: animal embarcado ainda é do rebanho (fn_no_rebanho no servidor)
            .in('status', [...STATUS_REBANHO_VIVO])
        ),
      ]);
      [mortes, inicio, fim].forEach(exigir);
      const m = mortes.count ?? 0;
      return { mortes: m, pct: taxaMortalidade(m, inicio.count ?? 0, fim.count ?? 0) };
    },
  });

  // Cotação CEPEA (independe de fazenda)
  const cotacao = useConsulta(TOPO, {
    queryKey: ['home', 'cotacao_arroba'],
    staleTime: 5 * 60_000,
    enabled: !!tenantId && (usaPreco || noTopo.has('cotacao')),
    queryFn: async () => {
      const { data, error } = await supabase
        .from('vw_mercado_cotacoes')
        .select('date, value')
        .eq('indicator', 'boi_gordo_cepea')
        .eq('principal', true)
        .order('date', { ascending: false })
        .limit(30);
      if (error) {
        throw new Error(error.message);
      }
      if (!data?.length) {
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
  const precoPraca = useConsulta(TOPO, {
    queryKey: ['home', 'preco_praca', tenantId, sc.chaveEscopo],
    staleTime: 5 * 60_000,
    enabled: !!tenantId && sc.pronto && usaPreco,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('fn_preco_boi_praca', {
        p_tenant_id: tenantId,
        p_fazenda_id: sc.escopos.length === 1 ? sc.escopos[0] : null,
      } as any);
      return error ? null : (data as PrecoPraca | null);
    },
  });

  const cotacaoValor = precoPraca.data?.valor ?? cotacao.data?.value ?? null;
  const custeio = useConsulta(TOPO, {
    ...base,
    // conta pesada: espera os parâmetros e o preço, para não rodar uma vez com valor provisório
    enabled:
      base.enabled &&
      !esperandoPrincipal &&
      podeFinanceiro &&
      noTopo.has('custeio') &&
      !parametros.isLoading &&
      !precoPraca.isLoading &&
      !cotacao.isLoading,
    staleTime: 10 * 60_000,
    queryKey: keyRebanho('custeio', rendimentoPct, cotacaoValor),
    queryFn: async (): Promise<Custeio | null> => {
      const partes = await porEscopo(async (f) => {
        const { data, error } = await supabase.rpc('get_dashboard_custeio', {
          p_tenant_id: tenantId!,
          p_fazenda_id: f,
          p_rendimento_pct: rendimentoPct,
          p_preco_arroba: usaMetasDoGado(especie) ? cotacaoValor : null,
          ...filtroDeEspecie(especie),
        } as any);
        if (error) {
          throw new Error(error.message);
        }
        return data as Custeio;
      });
      // custo por @ não se soma entre fazendas: só exibe quando há um escopo único
      return partes.length === 1 ? partes[0] : null;
    },
  });

  // Rebanho por categoria: peso atual de cada animal (última pesagem; sem pesagem, o peso de entrada)
  const gruposAqui = useConsulta(GRAFICO, {
    ...basePecuaria,
    enabled: somarAqui,
    staleTime: 10 * 60_000,
    queryKey: keyRebanho('grupos_rebanho'),
    queryFn: async () =>
      agruparRebanho(
        await fetchAllRows<AnimalValor>((a, b) =>
          doRebanho(
            supabase
              .from('animais')
              .select('categoria, finalidade, peso_atual, peso_inicial')
              .is('deleted_at', null)
              .in('status', [...STATUS_REBANHO_VIVO])
              .order('id')
              .range(a, b)
          )
        )
      ),
  });
  const grupos = agregado.data?.rebanho ?? gruposAqui.data ?? null;

  // Sem a cotação do bezerro, ele entra pelo peso: o valor continua saindo
  const bezerro = useConsulta(TOPO, {
    queryKey: ['home', 'cotacao_bezerro'],
    staleTime: 60 * 60_000,
    enabled: base.enabled && podeFinanceiro && noTopo.has('valorRebanho'),
    queryFn: async () => {
      const { data } = exigir(
        await supabase
          .from('vw_mercado_cotacoes' as any)
          .select('value')
          .eq('indicator', 'bezerro_ms_cepea')
          .eq('principal', true)
          .order('date', { ascending: false })
          .limit(1)
      );
      return Number((data as any)?.[0]?.value) || null;
    },
  });

  // Manejos sanitários (atrasados / hoje / próximos 7 dias)
  const sanidade = useConsulta(DIA, {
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
  const atividades = useConsulta(FIM, {
    ...basePecuaria,
    queryKey: key('atividades'),
    queryFn: async (): Promise<Atividade[]> => {
      // Falha de leitura sobe: o painel avisa que não carregou, em vez de dizer "Sem atividades recentes".
      const seguro = async <T>(p: PromiseLike<{ data: T[] | null; error: unknown }>) => {
        const r = await p;
        if (r.error) {
          throw r.error;
        }
        return r.data ?? [];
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
          href: '/rebanho/pesagem',
        })),
        ...san.map((r: any) => ({
          id: `s-${r.id}`,
          tipo: 'sanidade' as const,
          titulo: 'Manejo sanitário',
          detalhe: r.produto || r.titulo || 'Manejo registrado',
          quando: r.created_at,
          href: '/rebanho/sanidade',
        })),
        ...rep.map((r: any) => ({
          id: `r-${r.id}`,
          tipo: 'reproducao' as const,
          titulo: `Reprodução · ${brinco(r)}`,
          detalhe: [r.tipo_evento, r.resultado].filter(Boolean).join(' · ') || 'Evento registrado',
          quando: r.created_at,
          href: '/rebanho/reproducao',
        })),
      ];
      return itens
        .filter((i) => i.quando)
        .sort((a, b) => String(b.quando).localeCompare(String(a.quando)))
        .slice(0, 12);
    },
  });

  // ECC (escala 1–5): último escore de cada animal que está no rebanho; "baixo" = abaixo de 3
  const eccAqui = useConsulta(GRAFICO, {
    ...basePecuaria,
    enabled: somarAqui,
    staleTime: 10 * 60_000,
    queryKey: keyRebanho('ecc'),
    queryFn: async () => {
      const rows = await fetchAllRows<any>((a, b) =>
        doRebanho(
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
  const metaGmd = useConsulta(vez('gmd', GRAFICO), {
    ...basePecuaria,
    staleTime: 10 * 60_000,
    queryKey: keyRebanho('meta_gmd'),
    queryFn: async () => {
      const { data, error } = await doRebanho(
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

  // Cada fonte com as consultas de que depende. Falhou = nenhuma leitura boa desde que a tela abriu; se já havia
  // número na tela, ele fica (com a faixa avisando que não é o mais novo).
  // Sem internet a consulta fica parada (`paused`): também é falha, não "sem dado".
  type Consulta = {
    isError: boolean;
    isLoading: boolean;
    isEnabled: boolean;
    fetchStatus: 'fetching' | 'paused' | 'idle';
    data: unknown;
  };
  const semResposta = (c: Consulta) =>
    c.isEnabled && c.data === undefined && (c.isError || c.fetchStatus === 'paused');
  const fontes: Record<FonteHome, Consulta[]> = {
    resumo: [resumo],
    gmd: [gmd],
    lotacao: [lotacao],
    prenhez: [prenhez],
    pesagens: [agregado, pesagens],
    financeiro: [financeiro],
    dre: [resultadoMes],
    estoque: [estoque],
    diesel: [diesel],
    mortalidade: [mortalidade],
    cotacao: [cotacao],
    custeio: [custeio],
    valorRebanho: [agregado, gruposAqui, cotacao],
    categorias: [agregado, gruposAqui],
    sanidade: [sanidade],
    atividades: [atividades],
    ecc: [agregado, eccAqui],
    metaGmd: [metaGmd],
  };
  const consultas = [
    resumo,
    gmd,
    lotacao,
    prenhez,
    agregado,
    parametros,
    pesagens,
    financeiro,
    resultadoMes,
    estoque,
    diesel,
    mortalidade,
    cotacao,
    custeio,
    gruposAqui,
    sanidade,
    atividades,
    eccAqui,
    metaGmd,
  ];
  const nomes = Object.keys(fontes) as FonteHome[];
  const falhou = new Set(nomes.filter((n) => fontes[n].some(semResposta)));
  // com o preço da praça em mãos, a cotação de São Paulo não faz falta ao valor do rebanho
  if (precoPraca.data?.valor != null && !falhou.has('categorias')) {
    falhou.delete('valorRebanho');
  }
  const aguardandoFazenda = !base.enabled || esperandoPrincipal;
  const carregandoFonte = new Set(
    nomes.filter((n) => !falhou.has(n) && (aguardandoFazenda || fontes[n].some((c) => c.isLoading)))
  );

  const fatos = agregado.data?.lotes ?? pesagens.data?.lotes ?? [];
  const projecao = parametros.data
    ? projecaoPorLote(fatos, {
        macho: parametros.data.pesoBoiGordo,
        femea: parametros.data.pesoVaca,
      })
    : [];

  const data: HomeData = {
    resumo: resumo.data ?? null,
    gmd: gmd.data?.gmd ?? null,
    ultimaPesagem: gmd.data?.ultimaPesagem ?? null,
    lotacao: lotacao.data ?? null,
    prenhez: prenhez.data ?? null,
    serie: (agregado.data?.serie ?? pesagens.data?.serie ?? []).map((p) => ({
      ...p,
      arroba: p.peso === null ? null : pesoVivoParaArrobas(p.peso, 'carcaca', rendimentoPct),
    })),
    projecao: projecao.slice(0, 5),
    semLoteDeEngorda: !!parametros.data && fatos.length > 0 && projecao.length === 0,
    categorias: grupos ? rebanhoPorCategoria(grupos, rendimentoPct) : [],
    rendimentoPct,
    caixa: financeiro.data?.caixa ?? null,
    resultadoMes: resultadoMes.data ?? null,
    titulos: financeiro.data?.titulos ?? null,
    estoque: estoque.data ?? null,
    diesel: diesel.data ?? null,
    mortalidade: mortalidade.data ?? null,
    custeio: custeio.data ?? null,
    valorRebanho:
      grupos && podeFinanceiro
        ? valorDoRebanho(grupos, cotacaoValor, bezerro.data ?? null, rendimentoPct)
        : null,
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
    ecc: agregado.data?.ecc ?? eccAqui.data ?? null,
    gmdMetaLotes: metaGmd.data ?? null,
  };

  return {
    data,
    carregando: consultas.some((c) => c.isLoading && c.fetchStatus !== 'idle'),
    /** fontes que não carregaram: o cartão diz isso, nunca zero */
    falhou,
    carregandoFonte,
    /** alguma leitura falhou, mesmo que ainda haja um número anterior na tela */
    comErro: consultas.some((c) => (c.isEnabled && c.isError) || semResposta(c)),
    atualizadoEm: Math.max(0, ...consultas.map((c) => c.dataUpdatedAt || 0)) || null,
    atualizando: consultas.some((c) => c.isFetching),
    // só as consultas ligadas: `refetch` em consulta desligada (sem permissão ou de reserva) a executaria
    recarregar: () => void queryClient.refetchQueries({ queryKey: ['home'], type: 'active' }),
    podeFinanceiro,
    podeEstoque,
    podePecuaria,
    /** só com mais de uma criação: de qual delas são os números do rebanho */
    criacaoPrincipal,
    escopoVazio: sc.escopos.length === 0,
  };
}
