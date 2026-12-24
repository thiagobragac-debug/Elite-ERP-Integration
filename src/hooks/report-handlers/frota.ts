import { supabase } from '../../lib/supabase';
import { fetchAllRows } from '../../utils/supabasePaging';
import type { ReportHandler } from '../../types/reports';
import { custoDoApontamento, folhaRateadaNoCusteio } from '../../utils/custoApontamento';
import { formatDateBR, hojeMaisDiasBrasilia } from '../../utils/date';
import { rotuloStatusOS, rotuloTipoOS } from '../../utils/manutencaoFrota';

type Linha = Record<string, any>;
type Coluna = { header: string; accessor: string };

const moeda = (v: unknown) =>
  `R$ ${Number(v || 0).toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
const numero = (v: unknown, casas = 0) =>
  Number(v || 0).toLocaleString('pt-BR', { maximumFractionDigits: casas });
const soma = (l: Linha[], campo: string) => l.reduce((t, x) => t + Number(x[campo] || 0), 0);
const periodo = (f: any) => ({
  ini: f?.dateStart ? String(f.dateStart).slice(0, 10) : '1900-01-01',
  fim: f?.dateEnd ? String(f.dateEnd).slice(0, 10) : '2999-12-31',
});
const escopo = (tenantId: string, fazendaId: string | null | undefined): Record<string, string> =>
  fazendaId ? { tenant_id: tenantId, fazenda_id: fazendaId } : { tenant_id: tenantId };
const indicador = (label: string, value: string, subtitle: string) => ({
  label,
  value,
  subtitle,
  sparkline: [],
  change: '',
  trend: 'neutral' as const,
});

/** Monta a página e os totais a partir de todas as linhas; falha não vira relatório vazio. */
const relatorio = async (
  columns: Coluna[],
  page: number,
  pageSize: number,
  carregar: () => Promise<{ linhas: Linha[]; stats: ReturnType<typeof indicador>[] }>
) => {
  try {
    const { linhas, stats } = await carregar();
    const de = (page - 1) * pageSize;
    return {
      data: linhas.slice(de, de + pageSize),
      columns,
      stats,
      totalCount: linhas.length,
    };
  } catch (error) {
    console.warn('[RelatorioFrota] Error:', error);
    const mensagem =
      (error as { message?: string })?.message || 'não foi possível consultar os dados';
    return { data: [], stats: [], columns, totalCount: 0, error: mensagem };
  }
};

/** Uso das máquinas e a quem o custo foi atribuído (lote, pasto ou atividade). */
export const rateioFrota: ReportHandler = (tenantId, fazendaId, page = 1, pageSize = 20, filters) =>
  relatorio(
    [
      { header: 'Data', accessor: 'data' },
      { header: 'Máquina', accessor: 'maquina' },
      { header: 'Atividade', accessor: 'atividade' },
      { header: 'Destino do custo', accessor: 'destino' },
      { header: 'Uso', accessor: 'uso' },
      { header: 'Custo', accessor: 'custo' },
    ],
    page,
    pageSize,
    async () => {
      const { ini, fim } = periodo(filters);
      const rows = await fetchAllRows<Linha>((de, ate) =>
        supabase
          .from('frota_apontamentos')
          .select('*, maquinas!maquina_id(nome), lotes(nome), pastos(nome)')
          .match(escopo(tenantId, fazendaId))
          .gte('data', ini)
          .lte('data', fim)
          .order('data', { ascending: false })
          .order('id')
          .range(de, ate)
      );
      const folhaRateada = await folhaRateadaNoCusteio(tenantId);
      for (const r of rows) {
        r.custo = custoDoApontamento(r, folhaRateada);
      }
      const semDestino = rows.filter((r) => !r.lote_id && !r.pasto_id);
      return {
        linhas: rows.map((r) => ({
          id: r.id,
          data: formatDateBR(r.data, '---'),
          maquina: r.maquinas?.nome || '---',
          atividade: r.atividade || '---',
          destino: r.lotes?.nome || r.pastos?.nome || 'Sem destino',
          uso: numero(r.uso, 1),
          custo: r.custo === null ? 'sem custo' : moeda(r.custo),
        })),
        stats: [
          indicador('Custo apontado', moeda(soma(rows, 'custo')), 'máquina e operador'),
          indicador('Sem lote nem pasto', moeda(soma(semDestino, 'custo')), 'não rateado'),
        ],
      };
    }
  );

export const fretesFrota: ReportHandler = (tenantId, fazendaId, page = 1, pageSize = 20, filters) =>
  relatorio(
    [
      { header: 'Data', accessor: 'data' },
      { header: 'Trajeto', accessor: 'trajeto' },
      { header: 'Transporte', accessor: 'transporte' },
      { header: 'Cabeças', accessor: 'cabecas' },
      { header: 'Custo', accessor: 'custo' },
      { header: 'Custo/cabeça', accessor: 'porCabeca' },
      { header: 'Cobrado', accessor: 'cobrado' },
    ],
    page,
    pageSize,
    async () => {
      const { ini, fim } = periodo(filters);
      const rows = await fetchAllRows<Linha>((de, ate) =>
        supabase
          .from('vw_frota_fretes')
          .select('*')
          .match(escopo(tenantId, fazendaId))
          .gte('data', ini)
          .lte('data', fim)
          .order('data', { ascending: false })
          .order('id')
          .range(de, ate)
      );
      return {
        linhas: rows.map((r) => ({
          id: r.id,
          data: formatDateBR(r.data, '---'),
          trajeto: `${r.origem || '?'} → ${r.destino || '?'}`,
          transporte: r.transportadora_nome || r.maquina_nome || '---',
          cabecas: r.cabecas ? numero(r.cabecas) : '---',
          custo: moeda(r.custo_total),
          porCabeca: r.custo_por_cabeca ? moeda(r.custo_por_cabeca) : '---',
          cobrado: r.valor_cobrado ? moeda(r.valor_cobrado) : '---',
        })),
        stats: [
          indicador('Fretes', numero(rows.length), 'no período'),
          indicador('Custo total', moeda(soma(rows, 'custo_total')), 'próprio + terceiros'),
          indicador('Cabeças transportadas', numero(soma(rows, 'cabecas')), 'no período'),
        ],
      };
    }
  );

/** Documentos das máquinas e CNH dos operadores, do mais urgente para o mais distante. */
export const vencimentosFrota: ReportHandler = (tenantId, fazendaId, page = 1, pageSize = 20) =>
  relatorio(
    [
      { header: 'Vence em', accessor: 'validade' },
      { header: 'Situação', accessor: 'situacao' },
      { header: 'Documento', accessor: 'documento' },
      { header: 'Máquina ou operador', accessor: 'alvo' },
    ],
    page,
    pageSize,
    async () => {
      const [docs, operadores, maquinas] = await Promise.all([
        fetchAllRows<Linha>((de, ate) =>
          supabase
            .from('frota_documentos')
            .select('id, tipo, numero, validade, maquina_id, operador_id')
            .eq('tenant_id', tenantId)
            .eq('ativo', true)
            .not('validade', 'is', null)
            .order('id')
            .range(de, ate)
        ),
        fetchAllRows<Linha>((de, ate) =>
          supabase
            .from('frota_operadores')
            .select('id, nome, cnh_validade, ativo')
            .eq('tenant_id', tenantId)
            .order('id')
            .range(de, ate)
        ),
        fetchAllRows<Linha>((de, ate) =>
          supabase
            .from('maquinas')
            .select('id, nome')
            .match(escopo(tenantId, fazendaId))
            .neq('status', 'inactive')
            .order('id')
            .range(de, ate)
        ),
      ]);
      const nomeMaquina = new Map(maquinas.map((m) => [m.id, m.nome]));
      const nomeOperador = new Map(operadores.map((o) => [o.id, o.nome]));
      const itens = [
        // documento de máquina baixada ou de outra fazenda fica de fora
        ...docs
          .filter((d) => !d.maquina_id || nomeMaquina.has(d.maquina_id))
          .map((d) => ({
            id: d.id,
            data: String(d.validade),
            documento: [d.tipo, d.numero].filter(Boolean).join(' '),
            alvo: nomeMaquina.get(d.maquina_id) || nomeOperador.get(d.operador_id) || '---',
          })),
        ...operadores
          .filter((o) => o.ativo && o.cnh_validade)
          .map((o) => ({
            id: `cnh-${o.id}`,
            data: String(o.cnh_validade),
            documento: 'CNH',
            alvo: o.nome,
          })),
      ].sort((a, b) => a.data.localeCompare(b.data));
      const hoje = hojeMaisDiasBrasilia(0);
      const em30 = hojeMaisDiasBrasilia(30);
      return {
        linhas: itens.map((i) => ({
          id: i.id,
          validade: formatDateBR(i.data, '---'),
          situacao: i.data < hoje ? 'Vencido' : i.data <= em30 ? 'Vence em 30 dias' : 'Em dia',
          documento: i.documento,
          alvo: i.alvo,
        })),
        stats: [
          indicador('Vencidos', numero(itens.filter((i) => i.data < hoje).length), 'regularizar'),
          indicador(
            'Vencem em 30 dias',
            numero(itens.filter((i) => i.data >= hoje && i.data <= em30).length),
            'programar'
          ),
        ],
      };
    }
  );

/** Horas de máquina parada, pelas datas de parada das ordens de serviço. */
export const paradasFrota: ReportHandler = (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters
) =>
  relatorio(
    [
      { header: 'Máquina', accessor: 'maquina' },
      { header: 'Serviço', accessor: 'descricao' },
      { header: 'Tipo', accessor: 'tipo' },
      { header: 'Status', accessor: 'status' },
      { header: 'Parou em', accessor: 'inicio' },
      { header: 'Voltou em', accessor: 'fim' },
      { header: 'Horas parada', accessor: 'horas' },
    ],
    page,
    pageSize,
    async () => {
      const { ini, fim } = periodo(filters);
      const rows = await fetchAllRows<Linha>((de, ate) =>
        supabase
          .from('manutencao_frota')
          .select('*, maquinas!maquina_id(nome)')
          .match(escopo(tenantId, fazendaId))
          .not('parada_inicio', 'is', null)
          .gte('parada_inicio', ini)
          .lte('parada_inicio', `${fim}T23:59:59`)
          .order('parada_inicio', { ascending: false })
          .order('id')
          .range(de, ate)
      );
      const agora = Date.now();
      const comHoras: Linha[] = rows.map((r) => ({
        ...r,
        horas: Math.max(
          0,
          ((r.parada_fim ? Date.parse(r.parada_fim) : agora) - Date.parse(r.parada_inicio)) / 36e5
        ),
      }));
      const quando = (v: string | null) =>
        v ? new Date(v).toLocaleString('pt-BR', { dateStyle: 'short', timeStyle: 'short' }) : null;
      return {
        linhas: comHoras.map((r) => ({
          id: r.id,
          maquina: r.maquinas?.nome || '---',
          descricao: r.descricao || '---',
          tipo: rotuloTipoOS(r.tipo),
          status: rotuloStatusOS(r.status),
          inicio: quando(r.parada_inicio),
          fim: quando(r.parada_fim) || 'ainda parada',
          horas: numero(r.horas, 1),
        })),
        stats: [
          indicador('Horas paradas', numero(soma(comHoras, 'horas'), 1), 'paradas do período'),
          indicador(
            'Paradas em aberto',
            numero(rows.filter((r) => !r.parada_fim).length),
            'máquinas aguardando'
          ),
        ],
      };
    }
  );

export const consumoPorOperador: ReportHandler = (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters
) =>
  relatorio(
    [
      { header: 'Operador', accessor: 'operador' },
      { header: 'Abastecimentos', accessor: 'qtd' },
      { header: 'Máquinas', accessor: 'maquinas' },
      { header: 'Litros', accessor: 'litros' },
      { header: 'Custo', accessor: 'custo' },
    ],
    page,
    pageSize,
    async () => {
      const { ini, fim } = periodo(filters);
      const rows = await fetchAllRows<Linha>((de, ate) =>
        supabase
          .from('abastecimentos')
          .select('*, maquinas(nome)')
          .match(escopo(tenantId, fazendaId))
          .gte('data', ini)
          .lte('data', fim)
          .order('id')
          .range(de, ate)
      );
      const grupos = new Map<string, Linha>();
      for (const r of rows) {
        const nome = String(r.responsavel || '').trim() || 'Sem operador';
        const chave = r.operador_id || nome.toLowerCase();
        const g = grupos.get(chave) || {
          id: chave,
          operador: nome,
          qtd: 0,
          litros: 0,
          custo: 0,
          nomes: new Set<string>(),
        };
        g.qtd += 1;
        g.litros += Number(r.litros || 0);
        g.custo += Number(r.valor_total || 0);
        if (r.maquinas?.nome) {
          g.nomes.add(r.maquinas.nome);
        }
        grupos.set(chave, g);
      }
      return {
        linhas: [...grupos.values()]
          .sort((a, b) => b.litros - a.litros)
          .map((g) => ({
            id: g.id,
            operador: g.operador,
            qtd: numero(g.qtd),
            maquinas: [...g.nomes].join(', ') || '---',
            litros: numero(g.litros, 1),
            custo: moeda(g.custo),
          })),
        stats: [
          indicador('Litros', numero(soma(rows, 'litros'), 1), 'no período'),
          indicador('Custo', moeda(soma(rows, 'valor_total')), 'no período'),
        ],
      };
    }
  );
