import { createContext, useContext, useEffect, useRef } from 'react';

/**
 * Aviso ao painel de que algo mudou por um caminho que não gera digitação (escolher numa lista com o
 * mouse, seta no campo de data). O que é digitado o próprio SidePanel percebe.
 */
export const PainelContexto = createContext<() => void>(() => {});
export const useMarcarAlterado = () => useContext(PainelContexto);

/** Campo marcado com isto tem texto que não dá para aproveitar: o painel não envia enquanto existir. */
export const ATRIBUTO_CAMPO_INVALIDO = 'data-campo-invalido';

/** Botão "Cancelar" de rodapé próprio: pergunta antes de sair, como Esc e X. */
export const ATRIBUTO_SAIR = 'data-sair-do-painel';

export interface RascunhoDoPainel {
  /** Grava já o que está na tela (o salvamento automático espera 800 ms). */
  guardar: () => void;
  descartar: () => void;
  /** O rascunho guarda os campos, mas não a lista de itens. */
  semItens?: boolean;
}

const paineis: symbol[] = [];
const rascunhos = new Map<symbol, RascunhoDoPainel>();

export function registrarPainel(id: symbol): () => void {
  paineis.push(id);
  return () => {
    // O rascunho é de quem o ligou (useRascunhoNoPainel) e sai junto com ele.
    paineis.splice(paineis.indexOf(id), 1);
  };
}

export const rascunhoDoPainel = (id: symbol): RascunhoDoPainel | undefined => rascunhos.get(id);

/**
 * Liga o rascunho de um formulário ao painel que ele desenha. O efeito do painel (filho) roda antes do
 * efeito do formulário (pai), então o último painel registrado é o deste formulário.
 */
export function useRascunhoNoPainel(ativo: boolean, rascunho: RascunhoDoPainel): void {
  const atual = useRef(rascunho);
  useEffect(() => {
    atual.current = rascunho;
  });
  useEffect(() => {
    const id = paineis.at(-1);
    if (!ativo || !id || rascunhos.has(id)) {
      return;
    }
    rascunhos.set(id, {
      guardar: () => atual.current.guardar(),
      descartar: () => atual.current.descartar(),
      semItens: atual.current.semItens,
    });
    return () => {
      rascunhos.delete(id);
    };
  }, [ativo]);
}
