/**
 * Abrir o app sem sinal (modo campo): quem já estava logado continua, com a última cópia da conta
 * guardada no aparelho. Serve só à tela: o servidor segue exigindo sessão válida para qualquer dado,
 * e "Sair" apaga a cópia (`limparCachesDeLeitura`).
 */
import { cacheGet, cacheSet } from './offlineCache';

export const semRede = (): boolean =>
  typeof navigator !== 'undefined' && navigator.onLine === false;

export interface SessaoGuardada {
  user: { id: string; email?: string; user_metadata: Record<string, any> };
  aal: 'aal1' | 'aal2';
  /** 'aal2' quando a conta tem aplicativo de verificação cadastrado. */
  proximoAal: 'aal1' | 'aal2';
}

/**
 * Sessão que o Supabase deixou no aparelho, mesmo com o token vencido (sem rede ele não renova e
 * devolveria "sem sessão", mandando o peão para um login que não tem como funcionar).
 */
export function lerSessaoGuardada(): SessaoGuardada | null {
  try {
    const chave = Object.keys(localStorage).find((k) => /^sb-.*-auth-token$/.test(k));
    const sessao = chave ? JSON.parse(localStorage.getItem(chave) || 'null') : null;
    if (!sessao?.user?.id || !sessao.refresh_token) {
      return null;
    }
    let aal: 'aal1' | 'aal2' = 'aal1';
    try {
      const corpo = String(sessao.access_token).split('.')[1];
      const dados = JSON.parse(atob(corpo.replace(/-/g, '+').replace(/_/g, '/')));
      aal = dados.aal === 'aal2' ? 'aal2' : 'aal1';
    } catch {
      // token ilegível: fica o nível mais baixo
    }
    const temFator = (sessao.user.factors ?? []).some((f: any) => f?.status === 'verified');
    return {
      user: { ...sessao.user, user_metadata: sessao.user.user_metadata ?? {} },
      aal,
      proximoAal: temFator ? 'aal2' : aal,
    };
  } catch {
    return null;
  }
}

const chaveDaConta = (userId: string) => `conta:${userId}`;

export const guardarConta = (userId: string, conta: unknown): Promise<void> =>
  cacheSet(chaveDaConta(userId), conta);

export const lerConta = async <T>(userId: string): Promise<T | null> =>
  (await cacheGet<T>(chaveDaConta(userId)))?.data ?? null;
