import React, {
  createContext,
  useContext,
  useRef,
  useState,
  type ReactNode,
  useEffect,
} from 'react';
import { supabase } from '../lib/supabase';
import {
  apagarSessaoGuardada,
  lerSessaoGuardada,
  marcarRedeRuim,
  semRede,
} from '../lib/contaOffline';
import { AuthError } from '@supabase/supabase-js';
import { clearSentryContext, isSentryEnabled, loadSentry } from '../lib/sentry';
import { resetUser } from '../lib/analytics';
import { limparCachesDeLeitura } from '../lib/limparCachesDeLeitura';

interface User {
  id: string;
  name: string;
  email: string;
  role: 'admin' | 'user';
  avatar?: string;
}

interface AuthContextType {
  user: User | null;
  isAuthenticated: boolean;
  aal: 'aal1' | 'aal2' | null;
  setAal: (level: 'aal1' | 'aal2' | null) => void;
  login: (email: string, password: string) => Promise<{ error: AuthError | null }>;
  loginWithGoogle: () => Promise<{ error: AuthError | null }>;
  registerTenant: (payload: {
    email: string;
    password: string;
    fullName: string;
    companyName: string;
    planName?: string;
    /** Versão dos termos aceita no cadastro (gravada como prova do aceite). */
    termsVersion?: string;
    /** WhatsApp com DDD e UF da fazenda (SAAS-14): contato do período de teste. */
    telefone?: string;
    estado?: string;
    origem?: Record<string, string>;
  }) => Promise<{
    error: Error | AuthError | null;
    /** O Supabase exige confirmar o e-mail antes de entrar: não há sessão, a empresa é criada no primeiro acesso. */
    needsEmailConfirmation?: boolean;
  }>;
  /** `soNesteAparelho`: a saída por inatividade não derruba o celular de quem parou no escritório. */
  logout: (opcoes?: { soNesteAparelho?: boolean }) => Promise<void>;
  loading: boolean;
}

/**
 * Voltar para a aba faz o Supabase avisar de novo a mesma entrada. Sem mudança nos dados, o objeto continua o
 * mesmo: trocá-lo refazia todas as conferências de acesso a cada volta.
 */
const manterSeIgual =
  (novo: User) =>
  (atual: User | null): User =>
    atual &&
    atual.id === novo.id &&
    atual.name === novo.name &&
    atual.email === novo.email &&
    atual.role === novo.role
      ? atual
      : novo;

/** Sem sinal, o Supabase insiste antes de desistir de sair: a tela não espera por ele. */
const LIMITE_SAIR_MS = 5000;

const AuthContext = createContext<AuthContextType | undefined>(undefined);

export const AuthProvider: React.FC<{ children: ReactNode }> = ({ children }) => {
  const [user, setUser] = useState<User | null>(null);
  const [aal, setAal] = useState<'aal1' | 'aal2' | null>(null);
  const [loading, setLoading] = useState(true);
  /** saiu sem o servidor confirmar: uma renovação que ainda estava a caminho não pode reabrir a conta */
  const saiu = useRef(false);

  useEffect(() => {
    // Check active sessions and sets the user
    // Sem resposta do servidor: entra com a sessão que já está no aparelho (devolve true se entrou).
    // O Supabase só deixa a sessão guardada quando a falha foi de rede; recusada, ele mesmo a apaga.
    const entrarSemRede = () => {
      const guardada = lerSessaoGuardada();
      if (!guardada) {
        return false;
      }
      marcarRedeRuim(true);
      const u = guardada.user;
      setUser({
        id: u.id,
        name: u.user_metadata.full_name || u.email?.split('@')[0] || 'User',
        email: u.email || '',
        role: (u.user_metadata.role as 'admin' | 'user') || 'user',
      });
      setAal(guardada.aal);
      setLoading(false);
      return true;
    };

    const getSession = async () => {
      if (semRede() && entrarSemRede()) {
        return;
      }
      try {
        const {
          data: { session },
          error,
        } = await supabase.auth.getSession();

        if (error) {
          console.error('Error fetching session:', error);
          if (
            error.message.includes('refresh_token_not_found') ||
            error.message.includes('invalid_grant')
          ) {
            await supabase.auth.signOut();
          }
        }

        if (session?.user) {
          setUser({
            id: session.user.id,
            name:
              session.user.user_metadata.full_name || session.user.email?.split('@')[0] || 'User',
            email: session.user.email || '',
            role: (session.user.user_metadata?.role as 'admin' | 'user') || 'user',
          });
          const { data: aalData } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
          if (aalData) {
            setAal(aalData.currentLevel as 'aal1' | 'aal2' | null);
          } else {
            setAal('aal1');
          }
        } else if (!entrarSemRede()) {
          setAal(null);
        }
      } catch (err) {
        console.error('Unexpected auth error:', err);
      } finally {
        setLoading(false);
      }
    };

    getSession();

    // Listen for changes on auth state (logged in, signed out, etc.)
    const {
      data: { subscription },
    } = supabase.auth.onAuthStateChange(async (evento, session) => {
      if (session?.user && saiu.current && evento !== 'SIGNED_IN') {
        apagarSessaoGuardada();
        return;
      }
      if (session?.user) {
        saiu.current = false;
        marcarRedeRuim(false);
        setUser(
          manterSeIgual({
            id: session.user.id,
            name:
              session.user.user_metadata.full_name || session.user.email?.split('@')[0] || 'User',
            email: session.user.email || '',
            role: (session.user.user_metadata?.role as 'admin' | 'user') || 'user',
          })
        );

        // Fetch AAL asynchronously but wait for it before dropping the loading shield
        try {
          const { data: aalData } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
          if (aalData) {
            setAal(aalData.currentLevel as 'aal1' | 'aal2' | null);
          } else {
            setAal('aal1');
          }
        } catch (e) {
          console.error(e);
          setAal('aal1');
        }
      } else if (evento !== 'SIGNED_OUT' && entrarSemRede()) {
        return;
      } else {
        marcarRedeRuim(false);
        setUser(null);
        setAal(null);
      }
      setLoading(false);
    });

    return () => subscription.unsubscribe();
  }, []);

  const login = async (email: string, password: string) => {
    // Entra pela função `secure-login` (conta tentativas por e-mail e IP). O login direto só vale
    // quando ela não existe ou não responde; se respondeu com erro ou resposta estranha, recusa.
    let dados: any = null;
    let indisponivel = false;
    let status: number | undefined;
    try {
      const resp = await supabase.functions.invoke('secure-login', { body: { email, password } });
      if (resp.error) {
        status = (resp.error as { context?: { status?: number } }).context?.status;
        indisponivel =
          resp.error.name === 'FunctionsFetchError' ||
          resp.error.name === 'FunctionsRelayError' ||
          [404, 502, 503, 504].includes(status ?? 0);
      } else {
        dados = resp.data;
      }
    } catch {
      indisponivel = true;
    }
    if (dados?.error) {
      return { error: new AuthError(String(dados.error), 400) };
    }
    if (dados?.session?.access_token && dados.session.refresh_token) {
      const { error } = await supabase.auth.setSession({
        access_token: dados.session.access_token,
        refresh_token: dados.session.refresh_token,
      });
      return { error };
    }
    if (!indisponivel) {
      return {
        error: new AuthError(
          'Não foi possível entrar agora. Tente de novo em instantes.',
          status ?? 500
        ),
      };
    }
    // fica registrado: o login direto não conta tentativas (ADM-02)
    if (isSentryEnabled()) {
      void loadSentry().then((s) =>
        s.captureMessage('secure-login indisponível: entrada pelo login direto', 'warning')
      );
    }
    const { error } = await supabase.auth.signInWithPassword({ email, password });
    return { error };
  };

  const loginWithGoogle = async () => {
    const { error } = await supabase.auth.signInWithOAuth({
      provider: 'google',
      options: {
        redirectTo: `${window.location.origin}/`,
        queryParams: {
          access_type: 'offline',
          prompt: 'consent',
        },
      },
    });
    return { error };
  };

  const logout = async (opcoes?: { soNesteAparelho?: boolean }) => {
    let confirmado = false;
    try {
      const resposta = await Promise.race([
        supabase.auth.signOut({ scope: opcoes?.soNesteAparelho ? 'local' : 'global' }),
        new Promise<null>((r) => {
          setTimeout(() => r(null), LIMITE_SAIR_MS);
        }),
      ]);
      confirmado = !!resposta && !resposta.error;
    } catch {
      // sem resposta: sai do aparelho mesmo assim
    }
    if (!confirmado) {
      saiu.current = true;
      apagarSessaoGuardada();
    }
    marcarRedeRuim(false);
    await limparCachesDeLeitura(); // nada lido fica no aparelho para o próximo usuário (ADM-08)
    setUser(null);
    setAal(null);
    clearSentryContext();
    resetUser(); // Reset analytics user identity
  };

  const registerTenant = async (payload: {
    email: string;
    password: string;
    fullName: string;
    companyName: string;
    planName?: string;
    termsVersion?: string;
    telefone?: string;
    estado?: string;
    origem?: Record<string, string>;
  }) => {
    try {
      // 1. Criar usuário no auth auth (gera o UUID)
      const { data: authData, error: authError } = await supabase.auth.signUp({
        email: payload.email,
        password: payload.password,
        options: {
          data: {
            full_name: payload.fullName,
            // usados pelo assistente quando a conta só é criada depois de confirmar o e-mail
            company_name: payload.companyName,
            ...(payload.telefone ? { telefone: payload.telefone } : {}),
            ...(payload.estado ? { estado: payload.estado } : {}),
            ...(payload.termsVersion
              ? { terms_version: payload.termsVersion, terms_accepted_at: new Date().toISOString() }
              : {}),
            // origem da conta (UTM e site de referência), para saber de onde vêm os cadastros
            ...(payload.origem && Object.keys(payload.origem).length > 0
              ? { origem: payload.origem }
              : {}),
          },
        },
      });

      if (authError) {
        throw authError;
      }

      const newUserId = authData.user?.id;
      if (!newUserId) {
        throw new Error('Falha ao criar usuário. ID não retornado.');
      }

      // Com confirmação de e-mail ligada não há sessão: a RPC não teria quem a chamasse (e deixaria login sem empresa).
      // O assistente de primeiro acesso (OnboardingGuard) conclui a criação depois que a pessoa confirmar e entrar.
      if (!authData.session) {
        return { error: null, needsEmailConfirmation: true };
      }

      // 2. Chamar a RPC transacionada no banco para criar toda a estrutura do Tenant de forma atômica
      const rpcPayload: any = {
        p_user_id: newUserId,
        p_email: payload.email,
        p_full_name: payload.fullName,
        p_company_name: payload.companyName,
      };

      if (payload.planName) {
        rpcPayload.p_plano = payload.planName;
      }
      if (payload.telefone) {
        rpcPayload.p_telefone = payload.telefone;
      }
      if (payload.estado) {
        rpcPayload.p_estado = payload.estado;
      }

      const { error: rpcError } = await supabase.rpc('register_new_tenant', rpcPayload);

      if (rpcError) {
        throw rpcError;
      }

      // Prova do aceite no banco: sem ela o app pedia o aceite de novo no primeiro acesso.
      if (payload.termsVersion) {
        const { error: aceiteErr } = await supabase.rpc('registrar_aceite_termos', {
          p_versao: payload.termsVersion,
        });
        if (aceiteErr) {
          console.error('Não consegui registrar o aceite dos termos:', aceiteErr);
        }
      }

      return { error: null };
    } catch (error: any) {
      console.error('Erro no registro do tenant:', error);
      return { error: error as Error | AuthError };
    }
  };

  return (
    <AuthContext.Provider
      value={{
        user,
        isAuthenticated: !!user,
        aal,
        setAal,
        login,
        loginWithGoogle,
        registerTenant,
        logout,
        loading,
      }}
    >
      {children}
    </AuthContext.Provider>
  );
};

export const useAuth = () => {
  const context = useContext(AuthContext);
  if (context === undefined) {
    throw new Error('useAuth must be used within an AuthProvider');
  }
  return context;
};
