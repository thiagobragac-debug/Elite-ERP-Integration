import { useSyncExternalStore } from 'react';

/** Criação aberta nas telas do Rebanho, guardada no aparelho por fazenda ("todas" quando vê a conta inteira). */
const ouvintes = new Set<() => void>();
/** Vale quando o navegador não deixa gravar: a escolha dura até fechar a página. */
const naMemoria = new Map<string, string>();

const chave = (conta: string | null, fazenda: string | null) =>
  `tauze_criacao:${conta ?? ''}:${fazenda ?? 'todas'}`;

const ler = (k: string): string | null => {
  try {
    return localStorage.getItem(k) ?? naMemoria.get(k) ?? null;
  } catch {
    return naMemoria.get(k) ?? null;
  }
};

export const guardarCriacao = (
  conta: string | null,
  fazenda: string | null,
  especieId: string
): void => {
  const k = chave(conta, fazenda);
  naMemoria.set(k, especieId);
  try {
    localStorage.setItem(k, especieId);
  } catch {
    // sem espaço ou navegação privada: fica só na memória
  }
  ouvintes.forEach((avisar) => avisar());
};

const ouvir = (avisar: () => void) => {
  ouvintes.add(avisar);
  window.addEventListener('storage', avisar);
  return () => {
    ouvintes.delete(avisar);
    window.removeEventListener('storage', avisar);
  };
};

export const useCriacaoGuardada = (conta: string | null, fazenda: string | null): string | null =>
  useSyncExternalStore(ouvir, () => ler(chave(conta, fazenda)));
