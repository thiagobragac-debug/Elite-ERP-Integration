/** Relatórios zootécnicos (E-07): evolução e desfrute, desmama e carência vigente. */
import { supabase } from '../../lib/supabase';
import type { ReportHandler, ReportStat } from '../../types/reports';
import { getTodayStr } from '../../utils/date';
import { evolucaoRebanho, type AnimalEvolucao } from '../../utils/evolucaoRebanho';
import { fetchAllRows } from '../../utils/supabasePaging';

const ISO = /^\d{4}-\d{2}-\d{2}$/;
const br = (d: unknown) => (d ? String(d).slice(0, 10).split('-').reverse().join('/') : '---');
const n1 = (v: number | null) =>
  v === null ? '---' : v.toLocaleString('pt-BR', { maximumFractionDigits: 1 });

// Sem período escolhido: do início do ano até hoje
function periodo(filters: Record<string, unknown> = {}) {
  const hoje = getTodayStr();
  const fim = ISO.test(String(filters.dateEnd ?? '')) ? String(filters.dateEnd) : hoje;
  const inicio = ISO.test(String(filters.dateStart ?? ''))
    ? String(filters.dateStart)
    : `${hoje.slice(0, 4)}-01-01`;
  return { inicio, fim };
}

const cartao = (label: string, value: string, subtitle: string): ReportStat =>
  ({
    id: label,
    label,
    subtitle,
    value,
    change: '',
    trend: 'neutral',
    color: '#10b981',
    sparkline: [],
  }) as ReportStat;

const pagina = <T>(linhas: T[], page: number, pageSize: number) =>
  linhas.slice((page - 1) * pageSize, page * pageSize);

function escopo(tenantId: string, fazendaId?: string) {
  return fazendaId ? { tenant_id: tenantId, fazenda_id: fazendaId } : { tenant_id: tenantId };
}

export const evolucaoDesfrute: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters = {}
) => {
  const { inicio, fim } = periodo(filters);
  const animais = await fetchAllRows<AnimalEvolucao>(
    (de, ate) =>
      supabase
        .from('animais')
        .select('categoria, status, data_entrada, data_nascimento, created_at, baixa_data')
        .match(escopo(tenantId, fazendaId))
        .is('deleted_at', null)
        .order('id')
        .range(de, ate) as any
  );
  const r = evolucaoRebanho(animais, inicio, fim);
  const texto = `${br(inicio)} a ${br(fim)}`;
  return {
    // texto: o visualizador formata número com casas decimais, e contagem de cabeças não tem
    data: pagina(r.linhas, page, pageSize).map((l) =>
      Object.fromEntries(Object.entries(l).map(([k, v]) => [k, String(v)]))
    ),
    totalCount: r.linhas.length,
    columns: [
      { header: 'Categoria', accessor: 'categoria' },
      { header: 'No início', accessor: 'inicio' },
      { header: 'Entradas', accessor: 'entradas' },
      { header: 'Vendidos', accessor: 'vendidos' },
      { header: 'Abatidos', accessor: 'abatidos' },
      { header: 'Mortos', accessor: 'mortos' },
      { header: 'Outras saídas', accessor: 'outras' },
      { header: 'No fim', accessor: 'fim' },
    ],
    stats: [
      cartao(
        'Desfrute',
        r.desfrutePct === null ? '---' : `${n1(r.desfrutePct)}%`,
        `Vendidos + abatidos ÷ rebanho médio · ${texto}`
      ),
      cartao('Mortalidade', r.mortalidadePct === null ? '---' : `${n1(r.mortalidadePct)}%`, texto),
      cartao('Rebanho médio', n1(r.rebanhoMedio), 'Média entre início e fim'),
    ],
  };
};

export const desmama: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters = {}
) => {
  const { inicio, fim } = periodo(filters);
  const linhas = await fetchAllRows<Record<string, any>>(
    (de, ate) =>
      supabase
        .from('animais')
        .select('brinco, sexo, data_nascimento, data_desmama, peso_desmama, peso_ajustado_205')
        .match(escopo(tenantId, fazendaId))
        .is('deleted_at', null)
        .gte('data_desmama', inicio)
        .lte('data_desmama', fim)
        .order('data_desmama', { ascending: false })
        .range(de, ate) as any
  );
  const media = (k: string) => {
    const v = linhas.map((l) => Number(l[k])).filter((x) => x > 0);
    return v.length ? v.reduce((a, b) => a + b, 0) / v.length : null;
  };
  return {
    data: pagina(linhas, page, pageSize).map((l) => ({
      brinco: l.brinco || '---',
      sexo: l.sexo === 'F' ? 'Fêmea' : l.sexo === 'M' ? 'Macho' : '---',
      nascimento: br(l.data_nascimento),
      desmama: br(l.data_desmama),
      peso: l.peso_desmama ? `${n1(Number(l.peso_desmama))} kg` : '---',
      ajustado: l.peso_ajustado_205 ? `${n1(Number(l.peso_ajustado_205))} kg` : '---',
    })),
    totalCount: linhas.length,
    columns: [
      { header: 'Brinco', accessor: 'brinco' },
      { header: 'Sexo', accessor: 'sexo' },
      { header: 'Nascimento', accessor: 'nascimento' },
      { header: 'Desmama', accessor: 'desmama' },
      { header: 'Peso à desmama', accessor: 'peso' },
      { header: 'Ajustado aos 205 dias', accessor: 'ajustado' },
    ],
    stats: [
      cartao('Desmamados', String(linhas.length), `${br(inicio)} a ${br(fim)}`),
      cartao('Peso médio', `${n1(media('peso_desmama'))} kg`, 'Dos pesados à desmama'),
      cartao('Média aos 205 dias', `${n1(media('peso_ajustado_205'))} kg`, 'Peso ajustado'),
    ],
  };
};

export const carenciaVigente: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20
) => {
  const linhas = await fetchAllRows<Record<string, any>>(
    (de, ate) =>
      supabase
        .rpc('get_animais_em_carencia', {
          p_tenant_id: tenantId,
          p_fazenda_id: fazendaId || null,
        })
        .range(de, ate) as any
  );
  linhas.sort((a, b) => String(a.liberacao).localeCompare(String(b.liberacao)));
  return {
    data: pagina(linhas, page, pageSize).map((l) => ({
      brinco: l.brinco || '---',
      manejo: l.manejo || '---',
      liberacao: br(l.liberacao),
      dias: String(l.dias_restantes ?? '---'),
    })),
    totalCount: linhas.length,
    columns: [
      { header: 'Brinco', accessor: 'brinco' },
      { header: 'Manejo', accessor: 'manejo' },
      { header: 'Libera em', accessor: 'liberacao' },
      { header: 'Dias restantes', accessor: 'dias' },
    ],
    stats: [
      cartao('Animais em carência', String(linhas.length), `Posição de ${br(getTodayStr())}`),
    ],
  };
};
