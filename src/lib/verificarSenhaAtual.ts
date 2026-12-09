import { createClient } from '@supabase/supabase-js';

/**
 * Confere a senha atual SEM mexer na sessão aberta: entra em um cliente descartável, que não grava
 * nada no navegador e é encerrado em seguida. (Entrar no cliente principal trocaria a sessão —
 * e derrubaria o nível de verificação em duas etapas de quem a tem.)
 */
export const senhaAtualConfere = async (email: string, senha: string): Promise<boolean> => {
  const url = import.meta.env.VITE_SUPABASE_URL;
  const chave = import.meta.env.VITE_SUPABASE_ANON_KEY;
  const temporario = createClient(url, chave, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
  const { error } = await temporario.auth.signInWithPassword({ email, password: senha });
  if (!error) {
    await temporario.auth.signOut({ scope: 'local' });
  }
  return !error;
};
