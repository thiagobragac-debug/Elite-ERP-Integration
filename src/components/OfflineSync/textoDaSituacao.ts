import { concordar } from '../../lib/concordar';

/** Texto único da situação: o mesmo na faixa e na lista. */
export function textoDaSituacao(semSinal: boolean, aguardando: number, recusados: number): string {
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
  return partes.join(', ');
}
