import { supabase } from '../../../../lib/supabase';

/**
 * Libera da quarentena os animais de compras cujo prazo (chegada + dias de quarentena) venceu:
 * QUARENTENA -> ATIVO. Chamada ao abrir as telas de Compras e Animais.
 * Falha em silêncio (só console): é uma rotina de manutenção, não pode travar a tela.
 * Devolve quantos animais foram liberados.
 */
export async function liberarQuarentenaVencida(tenantId: string): Promise<number> {
  try {
    const { data, error } = await supabase.rpc('liberar_quarentena_vencida', {
      p_tenant_id: tenantId,
    });
    if (error) {
      console.warn('[liberarQuarentenaVencida]', error.message);
      return 0;
    }
    return Number((data as { liberados?: number } | null)?.liberados ?? 0);
  } catch (err) {
    console.warn('[liberarQuarentenaVencida]', err);
    return 0;
  }
}
