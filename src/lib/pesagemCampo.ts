/**
 * Lista da pesagem em lote (animais + peso anterior) montada fora da tela, para a tela e o
 * "Preparar para o campo" usarem exatamente a mesma consulta e a mesma chave de cache (UX-03).
 */
import { supabase } from './supabase';
import { chunk, fetchAllRows } from '../utils/supabasePaging';
import { FILTRO_ANIMAL_PESAVEL } from '../utils/zootecnia';

export interface WeightRow {
  animal_id: string;
  /** Fazenda do próprio animal (a pesagem é gravada nela, não na fazenda ativa). */
  fazenda_id?: string | null;
  brinco: string;
  brinco_eletronico?: string | null;
  lastWeight: number;
  lastDate: string | null;
  newWeight: string;
  evolucao: number;
  gmd: number;
  /** false quando não há GMD (sem pesagem anterior em dia diferente). */
  hasGmd: boolean;
  /** Variação > limite de confirmação (30%): exige confirmar ao salvar. */
  isTypoWarning: boolean;
  isTimeTravelWarning: boolean;
  /** Data de entrada do animal na fazenda (compra ou cadastro); pesagem anterior é recusada. */
  entrada: string | null;
  /** Erro de data desta linha (futura / anterior à entrada): bloqueia o salvamento. */
  dateError: string | null;
  /** Peso fora da faixa da categoria: bloqueia o salvamento. */
  outOfRange: boolean;
  arrobas: number;
  diasParaAbate: number | null;
  isAbate: boolean;
  raca?: string | null;
  sexo?: string | null;
  categoria?: string | null;
}

export const COLUNAS_ANIMAL_PESAGEM =
  'id, brinco, brinco_eletronico, fazenda_id, peso_atual, peso_inicial, lote_id, raca, sexo, categoria, created_at, lote_compra_id';

export interface EscopoPesagem {
  tenantId: string;
  /** Fazenda ativa; ignorada em Visão Global. */
  farmId: string | null | undefined;
  isGlobalMode: boolean;
}

const escopo = (e: EscopoPesagem) => (e.isGlobalMode ? 'global' : e.farmId);

export const chaveCachePesagemLotes = (e: EscopoPesagem) =>
  `pesagem-lotes:${e.tenantId}:${escopo(e)}`;

/** Chave do cache da lista de pesagem (por tenant, fazenda e lote). */
export const chaveCachePesagemAnimais = (e: EscopoPesagem, loteId: string) =>
  `pesagem-animais:${e.tenantId}:${escopo(e)}:${loteId || 'todos'}`;

/** Animais ainda pesáveis (paginado: o Supabase corta SELECT em 1.000 linhas). */
export async function buscarAnimaisPesaveis(e: EscopoPesagem, loteId: string): Promise<any[]> {
  return fetchAllRows<any>((from, to) => {
    let q = supabase
      .from('animais')
      .select(COLUNAS_ANIMAL_PESAGEM)
      .eq('tenant_id', e.tenantId)
      // Animais excluídos (soft-delete) não aparecem na pesagem em massa.
      .is('deleted_at', null)
      .or(FILTRO_ANIMAL_PESAVEL)
      .order('brinco', { ascending: true })
      .order('id', { ascending: true });
    if (!e.isGlobalMode && e.farmId) {
      q = q.or(`fazenda_id.eq.${e.farmId},fazenda_id.is.null`);
    }
    if (loteId) {
      q = q.eq('lote_id', loteId);
    }
    return q.range(from, to) as any;
  });
}

/** Linhas da grade a partir dos animais: última pesagem e data de entrada de cada um. */
export async function montarLinhasPesagem(
  tenantId: string,
  animData: any[]
): Promise<{ linhas: WeightRow[]; invalidos: number }> {
  const animIds: string[] = animData.map((a: any) => a.id);

  // Última pesagem de cada animal, em blocos de 200 animais, cada bloco paginado
  const lastWeighingsMap: Record<string, any> = {};
  const blocks = await Promise.all(
    chunk(animIds, 200).map((ids) =>
      fetchAllRows<any>(
        (from, to) =>
          supabase
            .from('pesagens')
            .select('animal_id, peso, data_pesagem')
            .eq('tenant_id', tenantId)
            .in('animal_id', ids)
            .order('data_pesagem', { ascending: false })
            .order('id', { ascending: false })
            .range(from, to) as any
      )
    )
  );
  blocks.flat().forEach((w: any) => {
    // ordem decrescente: a 1ª ocorrência de cada animal é a mais recente
    if (!lastWeighingsMap[w.animal_id]) {
      lastWeighingsMap[w.animal_id] = w;
    }
  });

  // Entrada do animal = data da compra (lotes_compra) ou, sem compra, o cadastro.
  const compraIds = Array.from(
    new Set(animData.map((a: any) => a.lote_compra_id).filter(Boolean))
  ) as string[];
  const dataCompra: Record<string, string> = {};
  const compraBlocks = await Promise.all(
    chunk(compraIds, 200).map(async (ids) => {
      const { data } = await supabase
        .from('lotes_compra')
        .select('id, data_compra')
        .eq('tenant_id', tenantId)
        .in('id', ids);
      return data || [];
    })
  );
  compraBlocks.flat().forEach((c: any) => {
    if (c.data_compra) {
      dataCompra[c.id] = String(c.data_compra).split('T')[0];
    }
  });

  const validAnimals = (animData || []).filter((a: any) => a.brinco && a.brinco.trim().length >= 2);
  const invalidos = (animData || []).length - validAnimals.length;

  const linhas = validAnimals.map((a: any): WeightRow => {
    const lastW = lastWeighingsMap[a.id];
    const lastWeight = lastW
      ? Number(lastW.peso)
      : a.peso_atual
        ? Number(a.peso_atual)
        : Number(a.peso_inicial || 0);
    const lastDate = lastW ? lastW.data_pesagem : null;
    const cadastroDia = a.created_at
      ? new Date(new Date(a.created_at).getTime() - new Date().getTimezoneOffset() * 60000)
          .toISOString()
          .split('T')[0]
      : null;
    let entrada: string | null = (a.lote_compra_id && dataCompra[a.lote_compra_id]) || cadastroDia;
    // Histórico já existente nunca vira "inválido" (o servidor faz o mesmo).
    const ultimoDia = lastDate ? String(lastDate).split('T')[0] : null;
    if (ultimoDia && (!entrada || ultimoDia < entrada)) {
      entrada = ultimoDia;
    }
    return {
      animal_id: a.id,
      fazenda_id: a.fazenda_id ?? null,
      brinco: a.brinco,
      brinco_eletronico: a.brinco_eletronico ?? null,
      lastWeight,
      lastDate,
      newWeight: '',
      evolucao: 0,
      gmd: 0,
      hasGmd: false,
      isTypoWarning: false,
      isTimeTravelWarning: false,
      entrada,
      dateError: null,
      outOfRange: false,
      arrobas: 0,
      diasParaAbate: null,
      isAbate: false,
      raca: a.raca,
      sexo: a.sexo,
      categoria: a.categoria,
    };
  });
  linhas.sort((a, b) => a.brinco.localeCompare(b.brinco, undefined, { numeric: true }));
  return { linhas, invalidos };
}
