import { useEffect, useState } from 'react';

export const movimentoReduzido = (): boolean =>
  typeof window !== 'undefined' &&
  typeof window.matchMedia === 'function' &&
  window.matchMedia('(prefers-reduced-motion: reduce)').matches;

/** Conta de 0 até o alvo quando `ativo` vira verdadeiro. Com movimento reduzido, mostra o alvo direto. */
export function useContagem(alvo: number, ativo: boolean, duracaoMs = 1400): number {
  const [valor, setValor] = useState(0);
  useEffect(() => {
    if (!ativo) {
      return;
    }
    if (movimentoReduzido() || typeof requestAnimationFrame !== 'function') {
      queueMicrotask(() => setValor(alvo));
      return;
    }
    let quadro = 0;
    const inicio = performance.now();
    const passo = (agora: number) => {
      const p = Math.min(1, (agora - inicio) / duracaoMs);
      // desacelera no fim
      setValor(alvo * (1 - Math.pow(1 - p, 3)));
      if (p < 1) {
        quadro = requestAnimationFrame(passo);
      }
    };
    quadro = requestAnimationFrame(passo);
    return () => cancelAnimationFrame(quadro);
  }, [alvo, ativo, duracaoMs]);
  return valor;
}
