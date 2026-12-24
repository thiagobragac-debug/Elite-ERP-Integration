import { supabase } from '../lib/supabase';

interface CustoDoApontamento {
  custo_total?: number | string | null;
  custo_operador?: number | string | null;
}

/**
 * Custo que o apontamento leva ao pasto, ao lote e ao animal: máquina + operador. É a mesma conta de
 * vw_frota_rateio e vw_frota_maquinario_animal: com a folha já rateada no custeio, o operador não entra
 * de novo. null = não há custo nenhum gravado.
 */
export const custoDoApontamento = (a: CustoDoApontamento, folhaRateada: boolean): number | null => {
  const operador = folhaRateada ? 0 : Number(a.custo_operador) || 0;
  if ((a.custo_total === null || a.custo_total === undefined) && operador === 0) {
    return null;
  }
  return (Number(a.custo_total) || 0) + operador;
};

/** O cliente já divide a folha entre os animais (categoria de mão de obra marcada para rateio)? */
export const folhaRateadaNoCusteio = async (tenantId: string): Promise<boolean> => {
  const { data, error } = await supabase
    .from('vw_frota_folha_rateada' as never)
    .select('tenant_id')
    .eq('tenant_id', tenantId)
    .limit(1);
  // visão ainda não publicada no banco: vale a regra de antes, em que o operador ficava fora
  if (error?.code === 'PGRST205' || error?.code === '42P01') {
    return true;
  }
  if (error) {
    throw error;
  }
  return ((data as unknown[] | null)?.length ?? 0) > 0;
};
