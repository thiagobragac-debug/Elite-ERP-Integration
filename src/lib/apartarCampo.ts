import { concordar } from './concordar';
import { enfileirarOuExecutar, novaChave, usuarioAtualId } from './offlineJobHandlers';

/** BOV-A-11: separa os animais escolhidos por lote de origem (quem já está no destino fica de fora). */
export function gruposDeApartacao(
  animais: { id: string; lote_id?: string | null }[],
  destino: string
): { origem: string | null; ids: string[] }[] {
  const grupos = new Map<string | null, string[]>();
  animais
    .filter((a) => (a.lote_id ?? null) !== destino)
    .forEach((a) => {
      const origem = a.lote_id ?? null;
      grupos.set(origem, [...(grupos.get(origem) ?? []), a.id]);
    });
  return [...grupos].map(([origem, ids]) => ({ origem, ids }));
}

interface MudancaDeLote {
  tenantId: string;
  animais: { id: string; lote_id?: string | null }[];
  destino: { id: string; nome: string };
  data: string;
  /** Vai para o histórico do lote. */
  motivo: string;
}

/**
 * Leva os animais para outro lote pelas mesmas funções e pela mesma fila das telas de lote. Devolve
 * 'nada' quando todos já estão no destino; lança o motivo quando o servidor recusa.
 */
export async function mudarDeLote({
  tenantId,
  animais,
  destino,
  data,
  motivo,
}: MudancaDeLote): Promise<'saved' | 'queued' | 'nada'> {
  const grupos = gruposDeApartacao(animais, destino.id);
  if (grupos.length === 0) {
    return 'nada';
  }
  const userId = (await usuarioAtualId()) ?? '';
  let naFila = false;
  for (const g of grupos) {
    const chave = novaChave();
    const ctx = {
      tenantId,
      chave,
      label: concordar(`Mudança de lote · ${g.ids.length} animal(is) para ${destino.nome}`),
    };
    // eslint-disable-next-line no-await-in-loop
    const r = await (g.origem
      ? enfileirarOuExecutar('remanejar_animais', {
          ...ctx,
          payload: {
            chave,
            animalIds: g.ids,
            sourceLotId: g.origem,
            targetLotId: destino.id,
            date: data,
            motivo,
            tenantId,
            userId,
            gtaConfirmada: false,
          },
        })
      : enfileirarOuExecutar('associar_lote', {
          ...ctx,
          payload: {
            chave,
            animalIds: g.ids,
            loteDestinoId: destino.id,
            data,
            motivo,
            tenantId,
            userId,
          },
        }));
    naFila = naFila || r === 'queued';
  }
  return naFila ? 'queued' : 'saved';
}
