import type { OfflineJob } from './offlineJobs';
import {
  enfileirarOuExecutar,
  type MoverPastoAnimaisPayload,
  type MoverPastoLotePayload,
} from './offlineJobHandlers';
import { concordar } from './concordar';

interface NoPasto {
  id: string;
  lote_id?: string | null;
  pasto_id?: string | null;
}

/** Trocas de pasto guardadas no aparelho já valem na lista: sem isto a boiada seguia no pasto antigo. */
export function comPastoGuardado<A extends NoPasto>(animais: A[], jobs: OfflineJob[]): A[] {
  const trocas = jobs.filter(
    (j) =>
      (j.kind === 'mover_pasto_lote' || j.kind === 'mover_pasto_animais') && j.state === 'pending'
  );
  if (trocas.length === 0) {
    return animais;
  }
  return animais.map((a) => {
    let pasto = a.pasto_id;
    for (const j of trocas) {
      const p = j.payload as MoverPastoAnimaisPayload | MoverPastoLotePayload;
      if ('loteId' in p ? p.loteId === a.lote_id : p.animalIds.includes(a.id)) {
        pasto = p.pastoDestino;
      }
    }
    return pasto === a.pasto_id ? a : { ...a, pasto_id: pasto };
  });
}

/**
 * REB-02: se foram escolhidos todos os animais de um lote que está neste pasto, e só eles, a troca é do
 * LOTE: o pasto do lote muda junto.
 */
export function loteInteiroNoPasto<
  L extends { id: string; nome: string; pasto_id?: string | null },
>(escolhidos: NoPasto[], doPasto: NoPasto[], lotes: L[], pastoOrigem: string): L | null {
  const loteId = escolhidos[0]?.lote_id;
  if (!loteId || escolhidos.some((a) => a.lote_id !== loteId)) {
    return null;
  }
  const lote = lotes.find((l) => l.id === loteId);
  return lote?.pasto_id === pastoOrigem &&
    doPasto.filter((a) => a.lote_id === loteId).length === escolhidos.length
    ? lote
    : null;
}

export function mudarDePasto(p: {
  chave: string;
  tenantId: string;
  animalIds: string[];
  lote: { id: string; nome: string } | null;
  origem: string;
  destino: { id: string; nome: string };
  data: string;
  motivo: string;
  alturaSaidaCm: number | null;
  alturaEntradaCm: number | null;
  /** Se a origem ficar mesmo sem animais, o servidor a coloca em descanso. */
  origemDescanso: boolean;
}): Promise<'saved' | 'queued'> {
  const comum = {
    chave: p.chave,
    pastoDestino: p.destino.id,
    data: p.data,
    motivo: p.motivo,
    alturaSaidaCm: p.alturaSaidaCm,
    alturaEntradaCm: p.alturaEntradaCm,
    origemDescanso: p.origemDescanso,
  };
  const ctx = {
    tenantId: p.tenantId,
    chave: p.chave,
    label: concordar(
      `Troca de pasto · ${p.lote ? `lote ${p.lote.nome}, ` : ''}${p.animalIds.length} animal(is) → ${p.destino.nome}`
    ),
  };
  return p.lote
    ? enfileirarOuExecutar<MoverPastoLotePayload>('mover_pasto_lote', {
        ...ctx,
        payload: { ...comum, loteId: p.lote.id },
      })
    : enfileirarOuExecutar<MoverPastoAnimaisPayload>('mover_pasto_animais', {
        ...ctx,
        payload: {
          ...comum,
          tenantId: p.tenantId,
          animalIds: p.animalIds,
          pastoOrigem: p.origem,
        },
      });
}
