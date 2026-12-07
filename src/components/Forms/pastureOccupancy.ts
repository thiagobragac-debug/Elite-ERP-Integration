/**
 * Apoio das telas de Associar / Remanejar animais de pasto (revisão 2026-12-08):
 *  - lotação por pasto contando TODOS os animais que ocupam o pasto (ATIVO e QUARENTENA),
 *    sem excluídos (deleted_at) e sem o corte de 1.000 linhas do PostgREST;
 *  - histórico de movimentação com data de entrada/saída (tabela pasto_movimentacoes);
 *  - ajuste do status do pasto (descanso -> pastejo ao receber; origem vazia -> descanso).
 */
import { supabase } from '../../lib/supabase';
import { chunk, fetchAllRows } from '../../utils/supabasePaging';
import { PASTURE_STATUS, uaFromPeso } from '../../constants/livestock';

/** Status de animal que ocupa pasto (QUARENTENA também pasta). */
export const STATUS_OCUPA_PASTO = ['ATIVO', 'QUARENTENA'] as const;

export interface LotacaoPasto {
  ua: Record<string, number>;
  cabecas: Record<string, number>;
}

/** UA e cabeças por pasto — paginado e agregado no cliente (a RPC do servidor só traz totais). */
export async function fetchLotacaoPorPasto(
  tenantId: string,
  pastoIds: string[]
): Promise<LotacaoPasto> {
  const ua: Record<string, number> = {};
  const cabecas: Record<string, number> = {};
  for (const ids of chunk(pastoIds, 100)) {
    // eslint-disable-next-line no-await-in-loop
    const linhas = await fetchAllRows<{ pasto_id: string; peso_atual: number | null }>(
      (from, to) =>
        supabase
          .from('animais')
          .select('pasto_id, peso_atual')
          .eq('tenant_id', tenantId)
          .in('pasto_id', ids)
          .in('status', STATUS_OCUPA_PASTO as unknown as string[])
          .is('deleted_at', null)
          .order('id', { ascending: true })
          .range(from, to) as any
    );
    linhas.forEach((row) => {
      ua[row.pasto_id] = (ua[row.pasto_id] || 0) + uaFromPeso(row.peso_atual);
      cabecas[row.pasto_id] = (cabecas[row.pasto_id] || 0) + 1;
    });
  }
  return { ua, cabecas };
}

/** Quantos animais (vivos, não excluídos) ainda ocupam o pasto. */
export async function contarAnimaisNoPasto(tenantId: string, pastoId: string): Promise<number> {
  const { count } = await supabase
    .from('animais')
    .select('id', { count: 'exact', head: true })
    .eq('tenant_id', tenantId)
    .eq('pasto_id', pastoId)
    .in('status', STATUS_OCUPA_PASTO as unknown as string[])
    .is('deleted_at', null);
  return count || 0;
}

export interface MovimentacaoPastoRow {
  animal_id: string;
  pasto_origem_id: string | null;
  pasto_destino_id: string | null;
  data_entrada: string | null;
  data_saida: string | null;
  motivo: string;
}

/**
 * Grava o histórico (tabela pasto_movimentacoes). Falha NUNCA derruba a movimentação já
 * feita: se a migration ainda não foi aplicada só registra no console.
 */
export async function registrarMovimentacoesPasto(
  tenantId: string,
  fazendaId: string | null,
  userId: string | null | undefined,
  rows: MovimentacaoPastoRow[]
): Promise<boolean> {
  if (rows.length === 0) {
    return true;
  }
  try {
    for (const bloco of chunk(rows, 500)) {
      // eslint-disable-next-line no-await-in-loop
      const { error } = await supabase.from('pasto_movimentacoes').insert(
        bloco.map((r) => ({
          tenant_id: tenantId,
          fazenda_id: fazendaId,
          user_id: userId || null,
          ...r,
        }))
      );
      if (error) {
        console.warn('[pasto_movimentacoes] histórico não gravado:', error.message);
        return false;
      }
    }
    return true;
  } catch (err) {
    console.warn('[pasto_movimentacoes] histórico não gravado:', err);
    return false;
  }
}

/** Troca o status do pasto (descanso/pastejo). Retorna true se gravou. */
export async function atualizarStatusPasto(
  tenantId: string,
  pastoId: string,
  status: (typeof PASTURE_STATUS)[keyof typeof PASTURE_STATUS]
): Promise<boolean> {
  const { error } = await supabase
    .from('pastos')
    .update({ status })
    .eq('id', pastoId)
    .eq('tenant_id', tenantId);
  if (error) {
    console.warn('[pastos] status não atualizado:', error.message);
    return false;
  }
  return true;
}
