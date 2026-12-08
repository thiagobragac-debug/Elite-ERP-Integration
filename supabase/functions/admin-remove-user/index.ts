import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

// Remove um usuário do tenant por inteiro: cadastro (profiles) E login (auth.users). Antes a tela
// apagava só o cadastro e o login seguia existindo. Quem chama precisa estar logado e ter permissão
// de escrita em `admin_users` (checada pelo banco com o JWT de quem chama).

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });

serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Método não permitido.' }, 405);

  try {
    const url = Deno.env.get('SUPABASE_URL') ?? '';
    const anon = Deno.env.get('SUPABASE_ANON_KEY') ?? '';
    const service = Deno.env.get('APP_SECRET_KEY') ?? Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
    const authHeader = req.headers.get('Authorization') ?? '';
    if (!authHeader.startsWith('Bearer ')) return json({ error: 'Não autenticado.' }, 401);

    const asUser = createClient(url, anon, { global: { headers: { Authorization: authHeader } } });
    const { data: u, error: uErr } = await asUser.auth.getUser();
    if (uErr || !u?.user) return json({ error: 'Sessão inválida.' }, 401);

    const { data: pode } = await asUser.rpc('fn_pode_modulo', { p_modulo: 'admin_users', p_acao: 'write' });
    if (pode !== true) return json({ error: 'Sem permissão para remover usuários.' }, 403);

    const body = await req.json();
    const alvoId = String(body?.user_id ?? '');
    if (!alvoId) return json({ error: 'Informe o usuário.' }, 400);
    if (alvoId === u.user.id) return json({ error: 'Você não pode remover a própria conta.' }, 400);

    const admin = createClient(url, service);
    const [{ data: chamador }, { data: alvo }] = await Promise.all([
      admin.from('profiles').select('tenant_id, role').eq('id', u.user.id).maybeSingle(),
      admin.from('profiles').select('tenant_id, role').eq('id', alvoId).maybeSingle(),
    ]);
    // SAAS_ADMIN operando a empresa de um cliente (impersonação) remove usuário DAQUELA empresa.
    const tenantAlvo =
      String(chamador?.role ?? '').toUpperCase() === 'SAAS_ADMIN' && typeof body?.tenant_id === 'string' && body.tenant_id
        ? body.tenant_id
        : chamador?.tenant_id;
    if (!tenantAlvo || !alvo || alvo.tenant_id !== tenantAlvo) {
      return json({ error: 'Usuário não encontrado nesta organização.' }, 404);
    }
    const papelAlvo = String(alvo.role ?? '').toUpperCase();
    const papelChamador = String(chamador.role ?? '').toUpperCase();
    if (papelAlvo === 'SAAS_ADMIN') return json({ error: 'Administrador SaaS não pode ser removido.' }, 403);
    if (['ADMIN', 'ADMINISTRADOR'].includes(papelAlvo) && !['ADMIN', 'ADMINISTRADOR', 'SAAS_ADMIN'].includes(papelChamador)) {
      return json({ error: 'Apenas um administrador pode remover outro administrador.' }, 403);
    }

    // Sem o cadastro o login ficaria sem organização; apaga o cadastro primeiro e depois o login.
    const { error: perfErr } = await admin.from('profiles').delete().eq('id', alvoId).eq('tenant_id', tenantAlvo);
    if (perfErr) return json({ error: perfErr.message }, 400);

    const { error: authErr } = await admin.auth.admin.deleteUser(alvoId);
    if (authErr && !/not found/i.test(authErr.message)) {
      return json({ error: `Cadastro removido, mas o login não: ${authErr.message}` }, 500);
    }
    return json({ ok: true });
  } catch (err) {
    return json({ error: (err as Error).message || 'Erro inesperado.' }, 500);
  }
});
