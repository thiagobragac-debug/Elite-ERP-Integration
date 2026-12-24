import { supabase } from './supabase';

type Preferencias = Record<string, unknown>;

/**
 * Altera as preferências da pessoa (vale em qualquer aparelho). Lê antes de gravar: a mesma coluna guarda indicadores,
 * metas, avisos, favoritos e histórico de relatórios, e gravar a cópia que a tela tinha apagaria o que outra tela mudou.
 */
export async function alterarPreferencias(
  userId: string | null | undefined,
  mudar: (atual: Preferencias) => Preferencias
): Promise<void> {
  if (!userId) {
    throw new Error('Sessão sem usuário.');
  }
  const { data: atual, error: erroLer } = await supabase
    .from('profiles')
    .select('settings')
    .eq('id', userId)
    .single();
  if (erroLer) {
    throw new Error(erroLer.message);
  }
  const settings = mudar({ ...((atual?.settings as Preferencias | null) ?? {}) });
  const { data, error } = await supabase
    .from('profiles')
    .update({ settings: settings as any })
    .eq('id', userId)
    .select('id');
  if (error || !data?.length) {
    throw new Error(error?.message ?? 'Nada foi gravado.');
  }
}
