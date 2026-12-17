import { chaveListaCampo } from './listaComCache';
import type { CochoDia } from '../utils/cocho';

/** Chave do quadro do cocho guardado no aparelho (por empresa, fazenda e dia). */
export const chaveCochoDia = (
  tenantId: string | null | undefined,
  fazendaId: string | null | undefined,
  data: string
): string => chaveListaCampo('cocho-dia', tenantId, fazendaId, data);

/** Mostra no quadro a nota que ficou guardada no aparelho (ainda sem envio), para o tratador ver que registrou. */
export function comNotaNoQuadro(
  quadro: CochoDia,
  loteId: string,
  leitura: { nota: number; ajuste_pct: number; observacao: string | null }
): CochoDia {
  return {
    ...quadro,
    lotes: quadro.lotes.map((l) => (l.lote_id === loteId ? { ...l, leitura_do_dia: leitura } : l)),
  };
}

/** Idem para a sobra de um trato guardada no aparelho. */
export function comSobraNoQuadro(
  quadro: CochoDia,
  tratoId: string,
  sobraKg: number | null
): CochoDia {
  return {
    ...quadro,
    lotes: quadro.lotes.map((l) =>
      l.ultimo_trato?.trato_id === tratoId
        ? { ...l, ultimo_trato: { ...l.ultimo_trato, sobra_kg: sobraKg } }
        : l
    ),
  };
}
