/**
 * Avisos e contadores da moldura (menu, sino, convites) esperam a tela que a pessoa abriu. Sem isso eles
 * saíam na frente e disputavam o banco com o conteúdo, justamente na entrada.
 */
import { useSyncExternalStore } from 'react';
import { queryClient } from '../contexts/QueryProvider';

const CONFERIR_A_CADA_MS = 200;
/** Conferências seguidas sem nenhuma consulta em andamento para considerar a tela pronta. */
const CONFERENCIAS_QUIETAS = 3;
/** Com internet ruim, os avisos não ficam esperando para sempre. */
export const ESPERA_MAXIMA_MS = 6_000;

// fora da moldura (perfil, escolha de organização) ninguém segura nada
let liberado = true;
const ouvintes = new Set<() => void>();

function definir(valor: boolean): void {
  if (liberado !== valor) {
    liberado = valor;
    ouvintes.forEach((f) => f());
  }
}

/** Chamado antes de a moldura desenhar os filhos: as consultas deles já nascem esperando. */
export function segurarAvisos(): void {
  liberado = false;
}

/** Solta os avisos quando a tela parar de consultar. Devolve o cancelamento (que também solta). */
export function soltarQuandoATelaTerminar(): () => void {
  const inicio = Date.now();
  let quietas = 0;
  liberado = false;
  const relogio = setInterval(() => {
    quietas = queryClient.isFetching() === 0 ? quietas + 1 : 0;
    if (quietas >= CONFERENCIAS_QUIETAS || Date.now() - inicio >= ESPERA_MAXIMA_MS) {
      clearInterval(relogio);
      definir(true);
    }
  }, CONFERIR_A_CADA_MS);
  return () => {
    clearInterval(relogio);
    definir(true);
  };
}

export const useDepoisDaTela = (): boolean =>
  useSyncExternalStore(
    (f) => {
      ouvintes.add(f);
      return () => ouvintes.delete(f);
    },
    () => liberado,
    () => true
  );
