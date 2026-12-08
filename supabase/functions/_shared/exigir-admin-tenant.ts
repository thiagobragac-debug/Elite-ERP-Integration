import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

/**
 * verify_jwt só garante que o token é válido — a chave anon pública também é. As funções de plano
 * gravam com a chave de serviço, então precisam saber QUEM chama: usuário logado, com permissão de
 * escrita em cobrança, e (quando informado) do mesmo tenant que está sendo alterado.
 * Devolve um Response de erro, ou null quando está tudo certo.
 */
export async function exigirAdminDoTenant(
  req: Request,
  corsHeaders: Record<string, string>,
  tenantId?: string
): Promise<Response | null> {
  const negar = (status: number, error: string) =>
    new Response(JSON.stringify({ error }), {
      status,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });

  const url = Deno.env.get('SUPABASE_URL') ?? '';
  const anon = Deno.env.get('SUPABASE_ANON_KEY') ?? '';
  const service = Deno.env.get('APP_SECRET_KEY') ?? Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
  const authHeader = req.headers.get('Authorization') ?? '';
  if (!authHeader.startsWith('Bearer ')) return negar(401, 'Não autenticado.');

  const asUser = createClient(url, anon, { global: { headers: { Authorization: authHeader } } });
  const { data: u, error: uErr } = await asUser.auth.getUser();
  if (uErr || !u?.user) return negar(401, 'Sessão inválida.');

  const { data: pode } = await asUser.rpc('fn_pode_modulo', { p_modulo: 'admin_billing', p_acao: 'write' });
  if (pode !== true) return negar(403, 'Sem permissão para alterar a assinatura.');

  if (tenantId) {
    const admin = createClient(url, service);
    const { data: perfil } = await admin
      .from('profiles')
      .select('tenant_id, role')
      .eq('id', u.user.id)
      .maybeSingle();
    const ehSaasAdmin = String(perfil?.role ?? '').toUpperCase() === 'SAAS_ADMIN';
    if (!ehSaasAdmin && perfil?.tenant_id !== tenantId) {
      return negar(403, 'Esta assinatura pertence a outra organização.');
    }
  }
  return null;
}
