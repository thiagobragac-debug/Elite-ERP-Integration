import { concordar } from './concordar';
import { confirmar } from './dialogos';
import { semRede } from './contaOffline';
import { getJobStore } from './offlineJobs';

/** Registros digitados neste aparelho que ainda não chegaram ao servidor (curral e Frota). */
export async function contarNaoEnviados(): Promise<number> {
  let total = 0;
  try {
    for (let i = 0; i < localStorage.length; i += 1) {
      const chave = localStorage.key(i) || '';
      if (/^tauze:frota_\w+_fila:/.test(chave)) {
        const lista = JSON.parse(localStorage.getItem(chave) || '[]');
        total += Array.isArray(lista) ? lista.length : 0;
      }
    }
  } catch {
    // armazenamento bloqueado: não há o que contar
  }
  try {
    total += (await getJobStore().list()).length;
  } catch {
    // idem
  }
  return total;
}

/**
 * Antes de sair pelo botão: sem sinal a pessoa não consegue entrar de novo, e o que está guardado só
 * sobe depois que alguém da mesma empresa entrar neste aparelho.
 */
export async function confirmarSaida(): Promise<boolean> {
  const n = await contarNaoEnviados();
  const offline = semRede();
  if (n === 0 && !offline) {
    return true;
  }
  const partes = [
    n > 0 &&
      concordar(
        `Há ${n} registro(s) neste aparelho que ainda não foram enviados. Eles continuam guardados, mas só sobem depois que você entrar de novo aqui.`
      ),
    offline && 'Você está sem internet: para entrar de novo vai precisar de sinal.',
  ].filter(Boolean);
  return confirmar(partes.join(' '), {
    confirmText: 'Sair mesmo assim',
    cancelText: 'Continuar na conta',
    variant: 'warning',
  });
}
