/**
 * Lista da pesagem em lote (animais + peso anterior) montada fora da tela, para a tela e o
 * o preparo do campo usarem exatamente a mesma consulta e a mesma chave de cache (UX-03).
 */
import { supabase } from './supabase';
import { chunk, fetchAllRows } from '../utils/supabasePaging';
import { chipDaLeitura } from '../utils/leituraBastao';
import { soDigitos } from '../utils/sisbov';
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
  especie_id?: string | null;
  finalidade?: string | null;
  situacao_reprodutiva?: string | null;
  /** Lote em que o animal está agora (origem do remanejamento da sessão de curral). */
  lote_id?: string | null;
  /** REB-34: a pesagem anterior foi em jejum? (par que mistura jejum e cheio tem GMD ajustado). */
  lastEmJejum?: boolean;
  /** GMD calculado com conversão de jejum (selo "ajustado"). */
  gmdAjustado?: boolean;
  /** REB-34: de onde veio o peso digitado (balança/bastão ou teclado). */
  origem?: 'MANUAL' | 'BALANCA' | 'IMPORTACAO';
  /** REB-34: escore de condição corporal opcional (1 a 5), texto da caixa. */
  ecc?: string;
  /** REB-35: dados do animal para as caixas de castrar/desmamar. */
  castrado?: boolean | null;
  data_nascimento?: string | null;
  data_desmama?: string | null;
  /** REB-35: marcas da sessão de curral. */
  castrar?: boolean;
  desmamar?: boolean;
  /** REB-35: destino escolhido à mão; undefined = usa o sugerido pela faixa; '' = fica onde está. */
  destinoManual?: string;
}

export const COLUNAS_ANIMAL_PESAGEM =
  'id, brinco, brinco_eletronico, fazenda_id, peso_atual, peso_inicial, lote_id, raca, especie_id, sexo, categoria, created_at, lote_compra_id, castrado, data_nascimento, data_desmama, data_entrada, finalidade, situacao_reprodutiva';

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

/** Animal lido que não está na lista aberta (outro lote): procura no rebanho pelo chip ou brinco exato. */
export async function buscarAnimalPelaLeitura(e: EscopoPesagem, texto: string): Promise<any[]> {
  const chip = chipDaLeitura(texto);
  let q = supabase
    .from('animais')
    .select(`${COLUNAS_ANIMAL_PESAGEM}, lotes(nome)`)
    .eq('tenant_id', e.tenantId)
    .is('deleted_at', null)
    .or(FILTRO_ANIMAL_PESAVEL);
  if (!e.isGlobalMode && e.farmId) {
    q = q.or(`fazenda_id.eq.${e.farmId},fazenda_id.is.null`);
  }
  q = chip
    ? // O chip é gravado com ou sem espaços ("076 0000 1234 5678").
      q.ilike(
        'brinco_eletronico',
        `%${chip.slice(0, 3)}%${chip.slice(3, 7)}%${chip.slice(7, 11)}%${chip.slice(11)}%`
      )
    : q.ilike('brinco', texto.trim().replace(/[\\%_]/g, '\\$&'));
  const { data, error } = await q.limit(5);
  if (error) {
    throw error;
  }
  return ((data || []) as any[]).filter((a) => !chip || soDigitos(a.brinco_eletronico) === chip);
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
            .select('animal_id, peso, data_pesagem, em_jejum')
            .eq('tenant_id', tenantId)
            .in('animal_id', ids)
            .order('data_pesagem', { ascending: false })
            .order('id', { ascending: false })
            .range(from, to) as any
      )
    )
  );
  const primeiraPesagem: Record<string, string> = {};
  blocks.flat().forEach((w: any) => {
    // ordem decrescente: a última atribuição é a pesagem mais antiga
    primeiraPesagem[w.animal_id] = String(w.data_pesagem).split('T')[0];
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
    const lastEmJejum = lastW ? lastW.em_jejum === true : false;
    const cadastroDia = a.created_at
      ? new Date(new Date(a.created_at).getTime() - new Date().getTimezoneOffset() * 60000)
          .toISOString()
          .split('T')[0]
      : null;
    // Mesma regra do gatilho do servidor: a menor entre data de entrada e compra (ou o cadastro)...
    const informadas = [
      a.data_entrada ? String(a.data_entrada).split('T')[0] : null,
      a.lote_compra_id ? dataCompra[a.lote_compra_id] : null,
    ].filter(Boolean) as string[];
    let entrada: string | null = informadas.sort()[0] ?? cadastroDia;
    // ...e a 1ª pesagem já existente, para o histórico nunca virar "inválido".
    const primeiroDia = primeiraPesagem[a.id];
    if (primeiroDia && (!entrada || primeiroDia < entrada)) {
      entrada = primeiroDia;
    }
    return {
      animal_id: a.id,
      fazenda_id: a.fazenda_id ?? null,
      brinco: a.brinco,
      brinco_eletronico: a.brinco_eletronico ?? null,
      lastWeight,
      lastDate,
      lastEmJejum,
      lote_id: a.lote_id ?? null,
      castrado: a.castrado ?? null,
      data_nascimento: a.data_nascimento ?? null,
      data_desmama: a.data_desmama ?? null,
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
      especie_id: a.especie_id,
      finalidade: a.finalidade ?? null,
      situacao_reprodutiva: a.situacao_reprodutiva ?? null,
    };
  });
  linhas.sort((a, b) => a.brinco.localeCompare(b.brinco, undefined, { numeric: true }));
  return { linhas, invalidos };
}
