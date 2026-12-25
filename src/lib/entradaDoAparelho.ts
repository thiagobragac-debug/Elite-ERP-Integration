import { useSyncExternalStore } from 'react';

/**
 * Onde o sistema abre neste aparelho. Sem escolha feita: celular e tablet no Campo, computador no painel.
 * Quem toca em "Sistema completo" passa a abrir no painel; quem volta ao Campo no celular, ou escolhe
 * "Usar só o Campo neste computador", passa a abrir no Campo.
 */
const CHAVE = 'tauze:entrada-do-aparelho';

/** Celular e tablet: o dedo é o jeito principal de apontar. Janela pequena no computador não conta. */
export const APARELHO_DE_MAO = '(pointer: coarse)';

export type Entrada = 'campo' | 'completo';

const ouvintes = new Set<() => void>();

export function lerEntrada(): Entrada | null {
  try {
    const guardada = localStorage.getItem(CHAVE);
    return guardada === 'campo' || guardada === 'completo' ? guardada : null;
  } catch {
    return null;
  }
}

export function guardarEntrada(entrada: Entrada): void {
  try {
    localStorage.setItem(CHAVE, entrada);
  } catch {
    // sem armazenamento, vale o padrão do aparelho
  }
  ouvintes.forEach((avisar) => avisar());
}

const ouvir = (avisar: () => void) => {
  ouvintes.add(avisar);
  return () => {
    ouvintes.delete(avisar);
  };
};

export const useEntrada = (): Entrada | null => useSyncExternalStore(ouvir, lerEntrada, () => null);
