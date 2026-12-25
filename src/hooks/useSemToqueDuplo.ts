import { useEffect, useRef } from 'react';

const ESPERA_MS = 400;

/**
 * No Campo, um toque troca a tela inteira. O segundo toque de quem tocou duas vezes caía num botão da tela
 * nova e escolhia, sem a pessoa ver, a causa da morte ou o pasto de destino. Aqui ele não conta.
 * `tela` é o que muda quando a tela troca; as propriedades vão no elemento que envolve tudo.
 * Só vale para dedo e mouse: teclado e leitor de tela não passam por aqui.
 */
export function useSemToqueDuplo(tela: unknown) {
  const trocouEm = useRef(-ESPERA_MS);
  const cedo = useRef(false);
  useEffect(() => {
    trocouEm.current = performance.now();
  }, [tela]);
  return {
    onPointerDownCapture: () => {
      cedo.current = performance.now() - trocouEm.current < ESPERA_MS;
    },
    onClickCapture: (e: React.MouseEvent) => {
      if (cedo.current) {
        cedo.current = false;
        e.preventDefault();
        e.stopPropagation();
      }
    },
  };
}
