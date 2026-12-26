import type { OfflineJob } from './offlineJobs';
import type { AssociarLotePayload, BaixaPayload, RemanejamentoPayload } from './offlineJobHandlers';

/** Novilha muito precoce entra em estação com 12 a 14 meses; abaixo de 18 meses de idade não há parto. */
const IDADE_MINIMA_PARTO_DIAS = 540;

/**
 * Pode aparecer em "Qual matriz pariu?". A bezerra recém-nascida saía na lista logo abaixo da mãe.
 * Prenhez lançada vale mais que a idade; sem data de nascimento mostra, e o servidor confere.
 */
export function podeTerParido(
  a: {
    sexo?: string | null;
    data_nascimento?: string | null;
    situacao_reprodutiva?: string | null;
    tipo_id?: string | null;
  },
  hojeIso: string
): boolean {
  // burro e mula não reproduzem: o servidor recusaria o parto
  if ((a.sexo && !/^f/i.test(a.sexo)) || a.tipo_id === 'muar') {
    return false;
  }
  if (!a.data_nascimento || /prenh/i.test(String(a.situacao_reprodutiva ?? ''))) {
    return true;
  }
  const dias = (Date.parse(hojeIso) - Date.parse(a.data_nascimento.slice(0, 10))) / 86_400_000;
  return dias >= IDADE_MINIMA_PARTO_DIAS;
}

/**
 * Mudanças de lote guardadas no aparelho já valem na lista. Sem isto, mudar o mesmo animal outra vez saía
 * com o lote antigo como origem, e o servidor recusava a segunda mudança.
 */
export function comLoteGuardado<A extends { id: string; lote_id?: string | null }>(
  animais: A[],
  jobs: OfflineJob[]
): A[] {
  const destinos = new Map<string, string>();
  for (const j of jobs) {
    if (j.state === 'pending' && j.kind === 'remanejar_animais') {
      const p = j.payload as RemanejamentoPayload;
      p.animalIds.forEach((id) => destinos.set(id, p.targetLotId));
    } else if (j.state === 'pending' && j.kind === 'associar_lote') {
      const p = j.payload as AssociarLotePayload;
      p.animalIds.forEach((id) => destinos.set(id, p.loteDestinoId));
    }
  }
  return destinos.size === 0
    ? animais
    : animais.map((a) => (destinos.has(a.id) ? { ...a, lote_id: destinos.get(a.id) } : a));
}

/** Animais com baixa guardada no aparelho, à espera de sinal: não podem ser escolhidos de novo. */
export const comBaixaGuardada = (jobs: OfflineJob[]): Set<string> =>
  new Set(
    jobs
      .filter((j) => j.kind === 'baixar_animais' && j.state === 'pending')
      .flatMap((j) => (j.payload as BaixaPayload).animalIds)
  );
