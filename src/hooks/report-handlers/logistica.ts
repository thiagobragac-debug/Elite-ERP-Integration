import { quantos } from '../../lib/concordar';
import { supabase } from '../../lib/supabase';
import { fetchAllRows, lerTudo } from '../../utils/supabasePaging';
import type { ReportHandler } from '../../types/reports';
import {
  todayBR,
  monthYearBR,
  fmtDateBR,
  latestDate,
  withTimeout,
  buildSparkline,
} from '../../utils/report-utils';
import { formatDateBR, hojeMaisDiasBrasilia } from '../../utils/date';
import {
  descreveIntervalo,
  descreveProxima,
  type ItemPlano,
  formatarMedidor,
  rotuloStatusOS,
  rotuloTipoOS,
  statusOS,
  unidadeMedidor,
} from '../../utils/manutencaoFrota';
import { trechosDeConsumo } from '../../pages/Fleet/utils/consumo';

// ─────────────────────────────────────────────────────────────────────────────────────────────
// Frota: TCO, eficiência do diesel por operador e plano preventivo
// ─────────────────────────────────────────────────────────────────────────────────────────────

const brlN = (n: number) =>
  Number(n || 0).toLocaleString('pt-BR', {
    style: 'currency',
    currency: 'BRL',
    maximumFractionDigits: 0,
  });
const numN = (n: number, d = 1) =>
  Number(n || 0).toLocaleString('pt-BR', { maximumFractionDigits: d });

/**
 * Frota: TCO por máquina (últimos 12 meses) — combustível + manutenção + depreciação, e o custo
 * por hora/km sobre o uso medido nos abastecimentos (visão vw_frota_custo_maquina).
 */
export const tcoFrota: ReportHandler = async (tenantId, fazendaId, page = 1, pageSize = 20) => {
  const columns = [
    { header: 'Equipamento', accessor: 'maq' },
    { header: 'Combustível', accessor: 'combustivel' },
    { header: 'Manutenção', accessor: 'manutencao' },
    { header: 'Peças do estoque', accessor: 'insumos' },
    { header: 'Depreciação pelo uso', accessor: 'depreciacao' },
    { header: 'Notas apropriadas', accessor: 'notas' },
    { header: 'Custo total', accessor: 'total' },
    { header: 'Uso medido', accessor: 'uso' },
    { header: 'Custo por hora/km', accessor: 'unitario' },
  ];
  try {
    const scope = fazendaId ? { fazenda_id: fazendaId } : { tenant_id: tenantId };
    const from = (page - 1) * pageSize;
    const to = from + pageSize - 1;
    // FRO-01: custo realizado em 12 meses; sem a visão nova no banco, usa a antiga (só o trecho medido)
    let visao = 'vw_frota_custo_realizado';
    const consultar = () =>
      withTimeout(
        supabase
          .from(visao as any)
          .select('*', { count: 'exact' })
          .match(scope)
          .neq('maquina_status', 'inactive')
          .order('custo_total', { ascending: false })
          .order('maquina_id')
          .range(from, to) as unknown as Promise<any>
      ) as Promise<any>;
    let res: any = await consultar();
    if (res.error && ['42P01', 'PGRST205'].includes(res.error.code)) {
      visao = 'vw_frota_custo_maquina';
      res = await consultar();
    }
    if (res.error) {
      throw res.error;
    }
    const all: any = await withTimeout(
      lerTudo<any>(
        (supabase as any)
          .from(visao)
          .select('maquina_nome, combustivel, manutencao, depreciacao, custo_total')
          .match(scope)
          .neq('maquina_status', 'inactive')
          .order('maquina_id')
      ) as Promise<any>
    );
    if (all.error) {
      throw all.error;
    }
    const linhas = (all.data || []) as any[];
    const soma = (k: string) => linhas.reduce((a, l) => a + Number(l[k] || 0), 0);
    const maisCara = [...linhas].sort((a, b) => Number(b.custo_total) - Number(a.custo_total))[0];

    return {
      data: (res.data || []).map((m: any) => ({
        id: m.maquina_id,
        maq: m.maquina_nome,
        combustivel: brlN(m.combustivel),
        manutencao: brlN(m.manutencao),
        insumos: brlN(m.insumos_estoque),
        depreciacao: brlN(m.depreciacao),
        notas: brlN(m.despesas_notas),
        total: brlN(m.custo_total),
        uso: m.uso ? `${numN(m.uso)} ${m.usa_km ? 'km' : 'h'}` : 'Sem 2 leituras',
        unitario:
          m.custo_por_unidade !== null && m.custo_por_unidade !== undefined
            ? `${Number(m.custo_por_unidade).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}/${m.usa_km ? 'km' : 'h'}`
            : '—',
      })),
      columns,
      stats: [
        {
          label: 'Custo total da frota',
          subtitle:
            visao === 'vw_frota_custo_realizado'
              ? 'Realizado nos últimos 12 meses'
              : 'Entre a 1ª e a última leitura (12 meses)',
          sparkline: [],
          value: soma('custo_total') > 0 ? brlN(soma('custo_total')) : '---',
          change: quantos(linhas.length, 'máquina', 'máquinas'),
          trend: 'neutral' as const,
        },
        {
          label: 'Combustível',
          subtitle: 'Abastecimentos do período',
          sparkline: [],
          value: soma('combustivel') > 0 ? brlN(soma('combustivel')) : '---',
          change: 'Soma dos abastecimentos',
          trend: 'neutral' as const,
        },
        {
          label: 'Manutenção',
          subtitle: 'OS do período, sem canceladas',
          sparkline: [],
          value: soma('manutencao') > 0 ? brlN(soma('manutencao')) : '---',
          change: 'Peças + serviços + mão de obra',
          trend: 'neutral' as const,
        },
        {
          label: 'Maior custo',
          subtitle: 'Máquina mais cara do período',
          sparkline: [],
          value: maisCara ? maisCara.maquina_nome : '---',
          change: maisCara ? brlN(maisCara.custo_total) : 'Sem dados',
          trend: 'neutral' as const,
        },
      ],
      totalCount: res.count || 0,
    };
  } catch (error) {
    console.warn('[TCOFrota] Error:', error);
    // FRO-17: falha não é o mesmo que relatório vazio
    const mensagem = error instanceof Error ? error.message : 'não foi possível consultar os dados';
    return { data: [], stats: [], columns, totalCount: 0, error: mensagem };
  }
};

/**
 * Frota: plano de manutenção preventiva — cada serviço do plano, quanto falta e a situação
 * (vencida / vence em breve / em dia), calculada no servidor.
 */
export const planoPreventivoFrota: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20
) => {
  const columns = [
    { header: 'Equipamento', accessor: 'maq' },
    { header: 'Serviço', accessor: 'servico' },
    { header: 'Intervalo', accessor: 'intervalo' },
    { header: 'Última realização', accessor: 'ultima' },
    { header: 'Próxima', accessor: 'proxima' },
    { header: 'Situação', accessor: 'situacao' },
  ];
  try {
    const scope = fazendaId ? { fazenda_id: fazendaId } : { tenant_id: tenantId };
    const res: any = await withTimeout(
      lerTudo<any>(
        supabase
          .from('vw_frota_plano_preventivo')
          .select('*')
          .match(scope)
          .eq('ativo', true)
          .neq('maquina_status', 'inactive')
          .order('id')
      ) as Promise<any>
    );
    if (res.error) {
      throw res.error;
    }
    const ordem: Record<string, number> = { VENCIDA: 0, PROXIMA: 1, EM_DIA: 2 };
    const itens = ((res.data || []) as ItemPlano[]).sort(
      (a, b) =>
        ordem[a.situacao] - ordem[b.situacao] ||
        a.maquina_nome.localeCompare(b.maquina_nome) ||
        a.descricao.localeCompare(b.descricao)
    );
    const cont = (s: string) => itens.filter((i) => i.situacao === s).length;
    const pagina = itens.slice((page - 1) * pageSize, page * pageSize);
    const rotulo: Record<string, string> = {
      VENCIDA: 'Vencida',
      PROXIMA: 'Vence em breve',
      EM_DIA: 'Em dia',
    };

    return {
      data: pagina.map((i) => ({
        id: i.id,
        maq: i.maquina_nome,
        servico: i.descricao,
        intervalo: descreveIntervalo(i),
        ultima: `${formatarMedidor(i.ultimo_medidor, i.usa_km ? 'km' : 'h')}${i.ultima_data ? ` · ${formatDateBR(i.ultima_data)}` : ''}`,
        proxima: descreveProxima(i) || '—',
        situacao: i.os_aberta_id ? `${rotulo[i.situacao]} · OS em andamento` : rotulo[i.situacao],
      })),
      columns,
      stats: [
        {
          label: 'Vencidas',
          subtitle: 'Serviços além do intervalo',
          sparkline: [],
          value: cont('VENCIDA'),
          change: cont('VENCIDA') > 0 ? 'Pedem OS' : 'Nenhuma',
          trend: cont('VENCIDA') > 0 ? ('down' as const) : ('up' as const),
        },
        {
          label: 'Vencem em breve',
          subtitle: 'Faltam 10% do intervalo ou menos',
          sparkline: [],
          value: cont('PROXIMA'),
          change: 'Planejar a parada',
          trend: 'neutral' as const,
        },
        {
          label: 'Em dia',
          subtitle: 'Serviços dentro do intervalo',
          sparkline: [],
          value: cont('EM_DIA'),
          change: `${itens.length} serviços no plano`,
          trend: 'neutral' as const,
        },
        {
          label: 'Máquinas com serviço vencido',
          subtitle: 'Distintas',
          sparkline: [],
          value: new Set(itens.filter((i) => i.situacao === 'VENCIDA').map((i) => i.maquina_id))
            .size,
          change: 'Risco de quebra',
          trend: 'neutral' as const,
        },
      ],
      totalCount: itens.length,
    };
  } catch (error) {
    console.warn('[PlanoPreventivoFrota] Error:', error);
    // FRO-17: falha não é o mesmo que relatório vazio
    const mensagem = error instanceof Error ? error.message : 'não foi possível consultar os dados';
    return { data: [], stats: [], columns, totalCount: 0, error: mensagem };
  }
};

/**
 * Frota: eficiência do diesel por operador e máquina. Só entram medições "de tanque cheio a tanque
 * cheio": abastecimento com tanque cheio, o anterior da mesma máquina também com tanque cheio, e
 * leitura do medidor maior que a anterior. Sem isso o consumo calculado seria ficção.
 */
export const eficienciaDiesel: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20
) => {
  const columns = [
    { header: 'Responsável', accessor: 'resp' },
    { header: 'Equipamento', accessor: 'maq' },
    { header: 'Medições', accessor: 'n' },
    { header: 'Consumo médio', accessor: 'consumo' },
    { header: 'Meta', accessor: 'meta' },
    { header: 'Desvio', accessor: 'desvio' },
  ];
  try {
    const scope = fazendaId ? { fazenda_id: fazendaId } : { tenant_id: tenantId };
    const desde = hojeMaisDiasBrasilia(-365);
    const res: any = await withTimeout(
      lerTudo<any>(
        supabase
          .from('abastecimentos')
          .select(
            'id, maquina_id, data, litros, valor_medidor, tanque_cheio, responsavel, created_at, maquinas(nome, tipo_medidor, consumo_estimado)'
          )
          .match(scope)
          .gte('data', desde)
          .order('data', { ascending: true })
          .order('id')
      ) as Promise<any>
    );
    if (res.error) {
      throw res.error;
    }
    const porMaquina = new Map<string, any[]>();
    (res.data || []).forEach((a: any) => {
      const l = porMaquina.get(a.maquina_id) || [];
      l.push(a);
      porMaquina.set(a.maquina_id, l);
    });

    type Agg = {
      resp: string;
      maq: string;
      km: boolean;
      meta: number;
      n: number;
      litros: number;
      uso: number;
    };
    const agg = new Map<string, Agg>();
    // Mesma regra da tela de Abastecimentos (utils/consumo.ts): tanque cheio a tanque cheio, com os
    // litros dos parciais do intervalo; o trecho é do responsável que fechou o tanque.
    porMaquina.forEach((lista) => {
      const km = unidadeMedidor(lista[0]?.maquinas) === 'km';
      trechosDeConsumo(lista, km).forEach((t) => {
        const resp = (t.responsavel || '').trim() || 'Sem responsável informado';
        const chave = `${resp}|${lista[0].maquina_id}`;
        const a: Agg = agg.get(chave) || {
          resp,
          maq: lista[0].maquinas?.nome || '—',
          km,
          meta: Number(lista[0].maquinas?.consumo_estimado || 0),
          n: 0,
          litros: 0,
          uso: 0,
        };
        a.n += 1;
        a.litros += t.litros;
        a.uso += t.distancia;
        agg.set(chave, a);
      });
    });

    const linhas = [...agg.values()].map((a) => {
      const consumo = a.km ? a.uso / a.litros : a.litros / a.uso; // km/L ou L/h
      // desvio: positivo = pior (gasta mais em horas / roda menos por litro em km)
      const desvio =
        a.meta > 0
          ? (a.km ? (a.meta - consumo) / a.meta : (consumo - a.meta) / a.meta) * 100
          : null;
      return { ...a, consumo, desvio };
    });
    linhas.sort((x, y) => (y.desvio ?? -999) - (x.desvio ?? -999));
    const pagina = linhas.slice((page - 1) * pageSize, page * pageSize);
    const comMeta = linhas.filter((l) => l.desvio !== null);
    const acima = comMeta.filter((l) => (l.desvio as number) > 10).length;
    const medicoes = linhas.reduce((s, l) => s + l.n, 0);

    return {
      data: pagina.map((l, i) => ({
        id: `${l.resp}-${l.maq}-${i}`,
        resp: l.resp,
        maq: l.maq,
        n: String(l.n),
        consumo: `${numN(l.consumo, 2)} ${l.km ? 'km/L' : 'L/h'}`,
        meta: l.meta > 0 ? `${numN(l.meta, 2)} ${l.km ? 'km/L' : 'L/h'}` : 'Sem meta',
        desvio:
          l.desvio === null
            ? '—'
            : `${l.desvio > 0 ? '+' : ''}${numN(l.desvio)}%${l.desvio > 10 ? ' (acima)' : l.desvio < -10 ? ' (abaixo)' : ''}`,
      })),
      columns,
      stats: [
        {
          label: 'Medições válidas',
          subtitle: 'Tanque cheio a tanque cheio, 12 meses',
          sparkline: [],
          value: medicoes > 0 ? medicoes : '---',
          change:
            medicoes > 0
              ? `${linhas.length} combinações operador × máquina`
              : 'Marque "tanque cheio" nos abastecimentos',
          trend: 'neutral' as const,
        },
        {
          label: 'Acima da meta (+10%)',
          subtitle: 'Operador × máquina com meta cadastrada',
          sparkline: [],
          value: comMeta.length > 0 ? acima : '---',
          change:
            comMeta.length > 0
              ? `de ${comMeta.length} com meta`
              : 'Cadastre a meta de consumo da máquina',
          trend: acima > 0 ? ('down' as const) : ('neutral' as const),
        },
        {
          label: 'Combinações',
          subtitle: 'Operador × máquina medidos',
          sparkline: [],
          value: linhas.length > 0 ? linhas.length : '---',
          change: 'Ordenado do maior desvio',
          trend: 'neutral' as const,
        },
        {
          label: 'Método',
          subtitle: 'Como o consumo é calculado',
          sparkline: [],
          value: 'Tanque cheio',
          change: 'Litros ÷ horas (ou km ÷ litros) entre dois tanques cheios',
          trend: 'neutral' as const,
        },
      ],
      totalCount: linhas.length,
    };
  } catch (error) {
    console.warn('[EficienciaDiesel] Error:', error);
    // FRO-17: falha não é o mesmo que relatório vazio
    const mensagem = error instanceof Error ? error.message : 'não foi possível consultar os dados';
    return { data: [], stats: [], columns, totalCount: 0, error: mensagem };
  }
};
