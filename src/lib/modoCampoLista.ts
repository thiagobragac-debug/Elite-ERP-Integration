import type { OfflineJob } from './offlineJobs';
import type { BaixaPayload } from './offlineJobHandlers';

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
  },
  hojeIso: string
): boolean {
  if (a.sexo && !/^f/i.test(a.sexo)) {
    return false;
  }
  if (!a.data_nascimento || /prenh/i.test(String(a.situacao_reprodutiva ?? ''))) {
    return true;
  }
  const dias = (Date.parse(hojeIso) - Date.parse(a.data_nascimento.slice(0, 10))) / 86_400_000;
  return dias >= IDADE_MINIMA_PARTO_DIAS;
}

/** Animais com baixa guardada no aparelho, à espera de sinal: não podem ser escolhidos de novo. */
export const comBaixaGuardada = (jobs: OfflineJob[]): Set<string> =>
  new Set(
    jobs
      .filter((j) => j.kind === 'baixar_animais' && j.state === 'pending')
      .flatMap((j) => (j.payload as BaixaPayload).animalIds)
  );
