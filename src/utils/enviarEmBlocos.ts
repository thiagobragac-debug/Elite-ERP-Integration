import { foiTempoEsgotado } from '../lib/tempoEsgotado';

interface ErroDoServidor {
  code?: string;
  message?: string;
}

/**
 * Manda as linhas em blocos. Quando o servidor cancela um bloco por demora (nada dele fica gravado), o bloco é
 * dividido ao meio e reenviado, até o mínimo. Devolve as linhas que faltaram quando algo parou o envio.
 */
export async function enviarEmBlocos<L>(
  linhas: L[],
  tamanho: number,
  minimo: number,
  enviar: (bloco: L[]) => Promise<{ error: ErroDoServidor | null }>,
  aoGravar: (gravadas: number) => void
): Promise<{ restantes: L[]; erro: ErroDoServidor | null }> {
  let passo = tamanho;
  let feitas = 0;
  while (feitas < linhas.length) {
    const bloco = linhas.slice(feitas, feitas + passo);
    // eslint-disable-next-line no-await-in-loop -- um bloco por vez: o servidor já está no limite
    const { error } = await enviar(bloco);
    if (error) {
      if (foiTempoEsgotado(error) && bloco.length > minimo) {
        passo = Math.max(minimo, Math.floor(bloco.length / 2));
        continue;
      }
      return { restantes: linhas.slice(feitas), erro: error };
    }
    feitas += bloco.length;
    aoGravar(feitas);
  }
  return { restantes: [], erro: null };
}
