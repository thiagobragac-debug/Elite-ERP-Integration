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

/** Animais de vários lotes vão em mais de um envio: parte foi, e o servidor recusou o resto. */
export class MudancaParcial extends Error {
  readonly movidos: string[];

  constructor(movidos: string[], total: number, lote: string, motivo: string) {
    super(
      `${movidos.length} de ${total} animais foram para ${lote}. Os outros continuam onde estavam: ${motivo}`
    );
    this.movidos = movidos;
  }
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
  const movidos: string[] = [];
  for (const g of grupos) {
    const chave = novaChave();
    const ctx = {
      tenantId,
      chave,
      label: concordar(`Mudança de lote · ${g.ids.length} animal(is) para ${destino.nome}`),
    };
    const envio = g.origem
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
        });
    try {
      // eslint-disable-next-line no-await-in-loop
      naFila = (await envio) === 'queued' || naFila;
    } catch (e) {
      if (movidos.length === 0) {
        throw e;
      }
      const total = grupos.reduce((s, x) => s + x.ids.length, 0);
      throw new MudancaParcial(
        movidos,
        total,
        destino.nome,
        (e as Error)?.message ?? 'sem resposta'
      );
    }
    movidos.push(...g.ids);
  }
  return naFila ? 'queued' : 'saved';
}
