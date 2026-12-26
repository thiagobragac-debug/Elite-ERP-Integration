/** Relatórios zootécnicos (E-07): desmama e carência vigente. */
import { supabase } from '../../lib/supabase';
import type { ReportHandler } from '../../types/reports';
import { getTodayStr } from '../../utils/date';
import { fetchAllRows } from '../../utils/supabasePaging';
import { br, cartao, dataDoFiltro, kg, num, semAcento } from './base';
import { idsDaEspecie } from './bovinocultura';
import { regrasDoAnimal, soDaEspecie } from '../../constants/especies';

// Sem período escolhido: do início do ano até hoje
function periodo(filters: Record<string, unknown> = {}) {
  const hoje = getTodayStr();
  const fim = dataDoFiltro(filters.dateEnd) ?? hoje;
  const inicio = dataDoFiltro(filters.dateStart) ?? `${hoje.slice(0, 4)}-01-01`;
  return { inicio, fim };
}

const pagina = <T>(linhas: T[], page: number, pageSize: number) =>
  linhas.slice((page - 1) * pageSize, page * pageSize);

function escopo(tenantId: string, fazendaId?: string) {
  return fazendaId ? { tenant_id: tenantId, fazenda_id: fazendaId } : { tenant_id: tenantId };
}

export const desmama: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters = {}
) => {
  const { inicio, fim } = periodo(filters);
  const busca = semAcento(filters.searchTerm);
  const todas = await fetchAllRows<Record<string, any>>(
    (de, ate) =>
      soDaEspecie(
        supabase
          .from('animais')
          .select('brinco, sexo, data_nascimento, data_desmama, peso_desmama, peso_ajustado_205')
          .match(escopo(tenantId, fazendaId)),
        filters.especieId
      )
        .is('deleted_at', null)
        .gte('data_desmama', inicio)
        .lte('data_desmama', fim)
        .order('data_desmama', { ascending: false })
        .order('id')
        .range(de, ate) as any
  );
  const linhas = todas.filter((l) => !busca || semAcento(l.brinco).includes(busca));
  const media = (k: string) => {
    const v = linhas.map((l) => Number(l[k])).filter((x) => x > 0);
    return v.length ? v.reduce((a, b) => a + b, 0) / v.length : null;
  };
  const dias = regrasDoAnimal(filters.especieId)?.desmamaAjusteDias ?? 205;
  return {
    data: pagina(linhas, page, pageSize).map((l) => ({
      brinco: l.brinco || '---',
      sexo: l.sexo === 'F' ? 'Fêmea' : l.sexo === 'M' ? 'Macho' : '---',
      nascimento: br(l.data_nascimento),
      desmama: br(l.data_desmama),
      peso: l.peso_desmama ? `${num(Number(l.peso_desmama), 1)} kg` : '---',
      ajustado: l.peso_ajustado_205 ? `${num(Number(l.peso_ajustado_205), 1)} kg` : '---',
    })),
    totalCount: linhas.length,
    meta: { periodo: `${br(inicio)} a ${br(fim)}` },
    columns: [
      { header: 'Brinco', accessor: 'brinco' },
      { header: 'Sexo', accessor: 'sexo' },
      { header: 'Nascimento', accessor: 'nascimento' },
      { header: 'Desmama', accessor: 'desmama' },
      { header: 'Peso à desmama', accessor: 'peso' },
      { header: `Ajustado aos ${dias} dias`, accessor: 'ajustado' },
    ],
    stats: [
      cartao('Desmamados', String(linhas.length), `${br(inicio)} a ${br(fim)}`),
      cartao('Peso médio', kg(media('peso_desmama'), 1), 'Dos pesados à desmama'),
      cartao(`Média aos ${dias} dias`, kg(media('peso_ajustado_205'), 1), 'Peso ajustado'),
    ],
  };
};

export const carenciaVigente: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters = {}
) => {
  const busca = semAcento(filters.searchTerm);
  const todas = await fetchAllRows<Record<string, any>>(
    (de, ate) =>
      supabase
        .rpc('get_animais_em_carencia', {
          p_tenant_id: tenantId,
          p_fazenda_id: fazendaId || null,
        })
        .range(de, ate) as any
  );
  const daEspecie = filters.especieId
    ? await idsDaEspecie(
        todas.map((l) => l.animal_id),
        String(filters.especieId)
      )
    : null;
  const linhas = todas.filter(
    (l) =>
      (!daEspecie || daEspecie.has(l.animal_id)) &&
      (!busca || semAcento(`${l.brinco} ${l.manejo}`).includes(busca))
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
      { header: 'Em carência até', accessor: 'liberacao' },
      { header: 'Dias restantes', accessor: 'dias' },
    ],
    stats: [
      cartao('Animais em carência', String(linhas.length), `Posição de ${br(getTodayStr())}`),
    ],
  };
};
