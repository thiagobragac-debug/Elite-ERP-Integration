import { useCallback, useRef, useState } from 'react';

/**
 * Trava de envio: enquanto uma gravação está a caminho, tocar de novo no botão não grava outra vez.
 *
 * A trava fica num ref, que muda na hora. `disabled` sozinho só vale depois que a tela se redesenha: dois
 * toques seguidos passavam. `ocupado(acao)` serve para desligar o botão e mostrar "Gravando...".
 *
 * `idDoEnvio(acao)` devolve o mesmo id até o envio dar certo. Usado como chave do registro, repetir o envio
 * depois de uma queda de rede esbarra no registro já gravado em vez de criar outro.
 */
export function useEnvioUnico() {
  const emCurso = useRef(new Set<string>());
  const ids = useRef(new Map<string, string>());
  const [acoes, setAcoes] = useState<ReadonlySet<string>>(new Set());

  const enviar = useCallback(async (acao: string, gravar: () => Promise<unknown>) => {
    if (emCurso.current.has(acao)) {
      return;
    }
    emCurso.current.add(acao);
    setAcoes(new Set(emCurso.current));
    try {
      await gravar();
    } finally {
      emCurso.current.delete(acao);
      setAcoes(new Set(emCurso.current));
    }
  }, []);

  const idDoEnvio = useCallback((acao: string): string => {
    const guardado = ids.current.get(acao);
    if (guardado) {
      return guardado;
    }
    const novo = crypto.randomUUID();
    ids.current.set(acao, novo);
    return novo;
  }, []);

  const concluirEnvio = useCallback((acao: string) => void ids.current.delete(acao), []);

  const ocupado = useCallback((acao: string) => acoes.has(acao), [acoes]);

  return { enviar, ocupado, idDoEnvio, concluirEnvio };
}

/** O registro com este id já existe: o envio anterior tinha dado certo e só a resposta se perdeu. */
export const jaGravado = (erro: { code?: string; message?: string } | null): boolean =>
  erro?.code === '23505' && /_pkey/.test(erro.message ?? '');
