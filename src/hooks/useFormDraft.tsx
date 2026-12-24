import { useCallback, useEffect, useRef, useState } from 'react';
import { useRascunhoNoPainel } from '../components/Layout/painelContexto';
import {
  apagarRascunho,
  chaveDoRascunho,
  guardarRascunho,
  interrompidoAgora,
  lerRascunho,
  quandoFoi,
  type Rascunho,
} from '../lib/rascunhos';

/**
 * A pessoa trocou de tela com o formulário aberto? A página usa para reabri-lo ao voltar. Rascunho de outro
 * dia, ou guardado em "Sair e guardar rascunho", não reabre nada: aparece quando ela tocar em "Novo".
 */
export const hasDraftForKey = (key: string): boolean => interrompidoAgora(key);

interface OpcoesRascunho<T> {
  /** Chave do formulário, sempre com a empresa. Pessoa e fazenda entram sozinhas. */
  chave: string | null;
  /** Formulário aberto, em cadastro novo. */
  ativo: boolean;
  dados: T;
  /** Há algo digitado que valha a pena guardar? */
  vale: (dados: T) => boolean;
  /** A pessoa escolheu continuar de onde parou. */
  aoContinuar: (dados: T) => void;
  itensForaDoRascunho?: boolean;
}

/**
 * Guarda o que está sendo digitado e, na próxima abertura, PERGUNTA dentro do próprio painel se é para
 * continuar. O formulário nunca volta preenchido sozinho (UX-11): data, peso ou lote de um lançamento antigo
 * iam parar no novo.
 */
export function useRascunho<T>({
  chave,
  ativo,
  dados,
  vale,
  aoContinuar,
  itensForaDoRascunho = false,
}: OpcoesRascunho<T>) {
  const [oferta, setOferta] = useState<Rascunho<T> | null>(null);
  const [usouRascunho, setUsouRascunho] = useState(false);
  // Calculada na abertura: trocar de fazenda no meio não muda o dono do que já estava sendo digitado.
  const chaveRef = useRef<string | null>(null);
  const timerRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const valeRef = useRef(vale);
  const dadosRef = useRef(dados);
  useEffect(() => {
    valeRef.current = vale;
    dadosRef.current = dados;
  });

  const cancelarTimer = () => {
    if (timerRef.current) {
      clearTimeout(timerRef.current);
      timerRef.current = null;
    }
  };

  useEffect(() => {
    chaveRef.current = ativo && chave ? chaveDoRascunho(chave) : null;
    const achado = chaveRef.current ? lerRascunho<T>(chaveRef.current) : null;
    if (achado && chaveRef.current && !valeRef.current(achado.data)) {
      apagarRascunho(chaveRef.current);
    }

    setOferta(achado && valeRef.current(achado.data) ? achado : null);
    setUsouRascunho(false);
  }, [ativo, chave]);

  useEffect(() => {
    // Com a pergunta na tela, o rascunho anterior não pode ser coberto pelo que ainda nem foi decidido.
    if (!ativo || oferta || !valeRef.current(dados)) {
      return;
    }
    const t = setTimeout(() => {
      timerRef.current = null;
      if (chaveRef.current) {
        guardarRascunho(chaveRef.current, dados);
      }
    }, 800);
    timerRef.current = t;
    return () => clearTimeout(t);
  }, [dados, ativo, oferta]);

  const temOferta = oferta !== null;
  /** Salvou ou cancelou. Se a pergunta não foi respondida, o rascunho antigo continua guardado. */
  const clearDraft = useCallback(() => {
    cancelarTimer();
    if (!temOferta && chaveRef.current) {
      apagarRascunho(chaveRef.current);
    }
    setUsouRascunho(false);
  }, [temOferta]);

  useRascunhoNoPainel(ativo && !!chave, {
    guardar: () => {
      cancelarTimer();
      if (chaveRef.current) {
        guardarRascunho(chaveRef.current, dadosRef.current, true);
      }
    },
    descartar: clearDraft,
    semItens: itensForaDoRascunho,
    oferta: oferta
      ? {
          quando: quandoFoi(oferta.savedAt),
          continuar: () => {
            aoContinuar(oferta.data);
            setOferta(null);
            setUsouRascunho(true);
          },
          comecarDoZero: () => {
            if (chaveRef.current) {
              apagarRascunho(chaveRef.current);
            }
            setOferta(null);
          },
        }
      : undefined,
  });

  return { clearDraft, hasDraft: usouRascunho };
}

export interface UseFormDraftOptions<T> {
  /** Chave do formulário: DEVE incluir activeTenantId. */
  key: string;
  /** Estado inicial do formulário (constante INITIAL_FORM) */
  initialState: T;
  /** Controla abertura/fechamento do formulário (isOpen do SidePanel) */
  isOpen: boolean;
  /** Edição: o formulário carrega os próprios dados e o rascunho não interfere. */
  isEditMode?: boolean;
  /** false desliga o rascunho (formulários transacionais). */
  enabled?: boolean;
  /** A lista de itens do formulário fica fora do `formData` e não volta com o rascunho: avisa ao sair. */
  itensForaDoRascunho?: boolean;
}

export interface UseFormDraftReturn<T> {
  formData: T;
  setFormData: React.Dispatch<React.SetStateAction<T>>;
  /** Limpar rascunho: chamar SEMPRE no envio bem-sucedido. */
  clearDraft: () => void;
  /** true depois que a pessoa escolheu continuar um rascunho */
  hasDraft: boolean;
}

/** Verifica se o objeto tem ao menos um campo preenchido pelo usuário */
function hasContent(data: unknown): boolean {
  if (!data || typeof data !== 'object') {
    return false;
  }
  return Object.values(data as Record<string, unknown>).some((v) => {
    if (v === null || v === undefined || v === '' || v === false) {
      return false;
    }
    if (typeof v === 'number') {
      return v !== 0;
    }
    return Array.isArray(v) ? v.length > 0 : true;
  });
}

/** Nada foi digitado: igual ao formulário recém-aberto. A fazenda preenchida sozinha não conta. */
function igualAoInicial(data: unknown, inicial: unknown): boolean {
  const limpo = (o: unknown) => JSON.stringify({ ...(o as object), fazenda_id: undefined });
  try {
    return limpo(data) === limpo(inicial);
  } catch {
    return false;
  }
}

/**
 * Formulário com rascunho.
 * ```tsx
 * const { formData, setFormData, clearDraft } = useFormDraft({
 *   key: `client_${activeTenantId}`, initialState: INITIAL_FORM, isOpen, isEditMode: !!initialData,
 * });
 * ```
 */
export function useFormDraft<T>({
  key,
  initialState,
  isOpen,
  isEditMode = false,
  enabled = true,
  itensForaDoRascunho = false,
}: UseFormDraftOptions<T>): UseFormDraftReturn<T> {
  const [formData, setFormData] = useState<T>(initialState);
  const initialStateRef = useRef(initialState);
  useEffect(() => {
    initialStateRef.current = initialState;
  });
  const ativo = isOpen && enabled && !isEditMode;

  // Abriu um cadastro novo: começa sempre do zero.
  useEffect(() => {
    if (ativo) {
      setFormData(initialStateRef.current);
    }
  }, [ativo, key]);

  const { clearDraft, hasDraft } = useRascunho<T>({
    chave: key,
    ativo,
    dados: formData,
    vale: (d) => hasContent(d) && !igualAoInicial(d, initialStateRef.current),
    // Campo criado depois que o rascunho foi guardado entra com o valor inicial, em vez de vir faltando.
    aoContinuar: (d) => setFormData({ ...initialStateRef.current, ...d }),
    itensForaDoRascunho,
  });

  return { formData, setFormData, clearDraft, hasDraft };
}
