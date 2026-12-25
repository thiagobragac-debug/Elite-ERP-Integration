import { supabase } from '../../../../lib/supabase';
import { esquecer, guardarDeHoje, lerDeHoje } from '../../../../lib/umaVezPorDia';

/**
 * Libera da quarentena os animais de compras cujo prazo (chegada + dias de quarentena) venceu:
 * QUARENTENA -> ATIVO. Chamada ao abrir as telas do Rebanho; só vai ao banco uma vez por dia em cada aba
 * (o banco também roda sozinho toda madrugada). Quem grava compra, animal ou manejo sanitário chama
 * `esquecer('quarentena')`, e a próxima tela confere de novo: compra com chegada antiga já nasce vencida.
 * Falha em silêncio (só console): é uma rotina de manutenção, não pode travar a tela.
 * Devolve quantos animais foram liberados.
 */
export async function liberarQuarentenaVencida(tenantId: string): Promise<number> {
  if (lerDeHoje('sessao', 'quarentena', tenantId) !== null) {
    return 0;
  }
  // marca antes de chamar: uma gravação feita durante a chamada ainda consegue pedir nova conferência
  guardarDeHoje('sessao', 'quarentena', tenantId, 1);
  try {
    const { data, error } = await supabase.rpc('liberar_quarentena_vencida', {
      p_tenant_id: tenantId,
    });
    if (error) {
      console.warn('[liberarQuarentenaVencida]', error.message);
      esquecer('quarentena');
      return 0;
    }
    return Number((data as { liberados?: number } | null)?.liberados ?? 0);
  } catch (err) {
    console.warn('[liberarQuarentenaVencida]', err);
    esquecer('quarentena');
    return 0;
  }
}
