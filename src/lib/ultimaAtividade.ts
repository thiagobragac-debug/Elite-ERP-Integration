/**
 * Hora do último uso do sistema neste aparelho, a mesma para todas as abas. Contada por aba, uma aba
 * esquecida aberta encerrava a sessão de quem estava trabalhando em outra.
 */
const CHAVE = 'tauze:ultima_atividade';

/** Rolar a página dispara dezenas de avisos por segundo: grava no máximo um a cada 2 s. */
const INTERVALO_DE_GRAVACAO_MS = 2000;

let nestaAba = 0;
let gravadaEm = 0;

export function registrarAtividade(agora = Date.now()): void {
  nestaAba = agora;
  if (Math.abs(agora - gravadaEm) < INTERVALO_DE_GRAVACAO_MS) {
    return;
  }
  gravadaEm = agora;
  try {
    localStorage.setItem(CHAVE, String(agora));
  } catch {
    // armazenamento bloqueado: vale só o uso desta aba
  }
}

export function lerUltimaAtividade(agora = Date.now()): number {
  let guardada = 0;
  try {
    guardada = Number(localStorage.getItem(CHAVE)) || 0;
  } catch {
    // idem
  }
  // hora no futuro (relógio do aparelho foi atrasado) deixaria a sessão aberta sem prazo
  return Math.max(nestaAba, guardada > agora ? 0 : guardada);
}
