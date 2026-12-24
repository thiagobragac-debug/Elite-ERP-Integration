import { createContext, useContext, useEffect, useRef, useSyncExternalStore } from 'react';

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
  /** Há um cadastro começado e não salvo: o painel pergunta se é para continuar. */
  oferta?: OfertaDeRascunho;
}

interface OfertaDeRascunho {
  /** "hoje às 14:32" */
  quando: string;
  continuar: () => void;
  comecarDoZero: () => void;
}

const paineis: symbol[] = [];
const rascunhos = new Map<symbol, RascunhoDoPainel>();

const ouvintes = new Set<() => void>();
const ofertas = new Map<symbol, OfertaDeRascunho>();
const publicarOferta = (id: symbol, oferta?: OfertaDeRascunho) => {
  if (oferta) {
    ofertas.set(id, oferta);
  } else if (!ofertas.delete(id)) {
    return;
  }
  ouvintes.forEach((avisar) => avisar());
};

/** O painel redesenha quando o formulário acha (ou resolve) um rascunho. */
export const useOfertaDeRascunho = (id: symbol): OfertaDeRascunho | undefined =>
  useSyncExternalStore(
    (avisar) => {
      ouvintes.add(avisar);
      return () => ouvintes.delete(avisar);
    },
    () => ofertas.get(id)
  );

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
  const idRef = useRef<symbol | null>(null);
  useEffect(() => {
    atual.current = rascunho;
  });
  useEffect(() => {
    const id = paineis.at(-1);
    if (!ativo || !id || rascunhos.has(id)) {
      return;
    }
    idRef.current = id;
    rascunhos.set(id, {
      guardar: () => atual.current.guardar(),
      descartar: () => atual.current.descartar(),
      semItens: atual.current.semItens,
    });
    return () => {
      rascunhos.delete(id);
      idRef.current = null;
      publicarOferta(id);
    };
  }, [ativo]);

  const quando = rascunho.oferta?.quando;
  useEffect(() => {
    if (idRef.current) {
      publicarOferta(
        idRef.current,
        quando
          ? {
              quando,
              continuar: () => atual.current.oferta?.continuar(),
              comecarDoZero: () => atual.current.oferta?.comecarDoZero(),
            }
          : undefined
      );
    }
  }, [ativo, quando]);
}
