import { concordar } from '../../lib/concordar';

/** Texto único da situação: o mesmo na faixa e na lista. */
export function textoDaSituacao(
  semSinal: boolean,
  aguardando: number,
  recusados: number,
  servidorLento = false
): string {
  const partes: string[] = [];
  if (aguardando > 0) {
    partes.push(concordar(`${aguardando} lançamento(s) aguardando envio`));
  }
  if (recusados > 0) {
    partes.push(concordar(`${recusados} recusado(s)`));
  }
  if (semSinal) {
    return partes.length > 0
      ? `Sem sinal. ${partes.join(', ')}.`
      : 'Sem sinal. Os lançamentos de campo ficam guardados neste aparelho.';
  }
  if (servidorLento) {
    return [
      'O servidor está demorando para responder.',
      partes.join(', ') && `${partes.join(', ')}.`,
    ]
      .filter(Boolean)
      .join(' ');
  }
  return partes.join(', ');
}
