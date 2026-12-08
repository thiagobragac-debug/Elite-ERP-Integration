import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

// Convite real de usuário do tenant. Quem chama precisa estar logado e ter permissão de escrita em
// `admin_users` (checada pelo próprio banco com o JWT do chamador). O login só é criado aqui, com a
// chave de serviço, porque o navegador não pode criar contas.

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  if (req.method !== 'POST') {
    return json({ error: 'Método não permitido.' }, 405);
  }

  try {
    const url = Deno.env.get('SUPABASE_URL') ?? '';
    const anon = Deno.env.get('SUPABASE_ANON_KEY') ?? '';
    const service = Deno.env.get('APP_SECRET_KEY') ?? Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
    const authHeader = req.headers.get('Authorization') ?? '';
    if (!authHeader.startsWith('Bearer ')) {
      return json({ error: 'Não autenticado.' }, 401);
    }

    // Cliente com o JWT de quem chama: toda checagem de permissão roda como esse usuário.
    const asUser = createClient(url, anon, { global: { headers: { Authorization: authHeader } } });
    const { data: userData, error: userErr } = await asUser.auth.getUser();
    if (userErr || !userData?.user) {
      return json({ error: 'Sessão inválida.' }, 401);
    }

    const { data: pode, error: podeErr } = await asUser.rpc('fn_pode_modulo', {
      p_modulo: 'admin_users',
      p_acao: 'write',
    });
    if (podeErr || pode !== true) {
      return json({ error: 'Sem permissão para convidar usuários.' }, 403);
    }

    const body = await req.json();
    const admin = createClient(url, service);
    const { data: chamador } = await admin
      .from('profiles')
      .select('tenant_id, role')
      .eq('id', userData.user.id)
      .maybeSingle();
    // SAAS_ADMIN que está operando a empresa de um cliente (impersonação) convida PARA essa empresa:
    // o tenant do perfil dele é o da própria operadora. Para os demais, só o tenant do próprio perfil.
    const alvo = typeof body?.tenant_id === 'string' ? body.tenant_id : null;
    let tenantId = chamador?.tenant_id;
    if (alvo && chamador?.role === 'SAAS_ADMIN') {
      const { data: t } = await admin.from('tenants').select('id').eq('id', alvo).maybeSingle();
      if (!t) return json({ error: 'Empresa inválida.' }, 400);
      tenantId = alvo;
    }
    if (!tenantId) {
      return json({ error: 'Usuário sem organização.' }, 403);
    }

    const email = String(body?.email ?? '').trim().toLowerCase();
    const nome = String(body?.full_name ?? '').trim();
    const perfilId = body?.perfil_id || null;
    const cargoId = body?.cargo_id || null;
    const fazendas: string[] = Array.isArray(body?.fazendas_permitidas) ? body.fazendas_permitidas : [];

    if (!nome) return json({ error: 'Informe o nome do usuário.' }, 400);
    if (!EMAIL_RE.test(email)) return json({ error: 'E-mail inválido.' }, 400);

    // Perfil, cargo e fazendas precisam ser do mesmo tenant de quem convida.
    if (perfilId) {
      const { data } = await admin.from('perfis_usuario').select('id').eq('id', perfilId).eq('tenant_id', tenantId).maybeSingle();
      if (!data) return json({ error: 'Perfil de acesso inválido.' }, 400);
    }
    if (cargoId) {
      const { data } = await admin.from('cargos').select('id').eq('id', cargoId).eq('tenant_id', tenantId).maybeSingle();
      if (!data) return json({ error: 'Cargo inválido.' }, 400);
    }
    if (fazendas.length > 0) {
      const { data } = await admin.from('fazendas').select('id').eq('tenant_id', tenantId).in('id', fazendas);
      if ((data?.length ?? 0) !== new Set(fazendas).size) {
        return json({ error: 'Fazenda inválida.' }, 400);
      }
    }

    const { data: convite, error: conviteErr } = await admin.auth.admin.inviteUserByEmail(email, {
      data: { full_name: nome },
      // O convite leva direto à tela de definir senha (se a URL não estiver liberada no Supabase,
      // ele cai no Site URL, sem prejuízo).
      redirectTo: req.headers.get('origin')
        ? `${req.headers.get('origin')}/definir-senha`
        : (Deno.env.get('INVITE_REDIRECT_URL') ?? undefined),
    });
    if (conviteErr || !convite?.user) {
      const jaExiste = /already|registered|exists/i.test(conviteErr?.message ?? '');
      return json(
        { error: jaExiste ? 'Este e-mail já possui cadastro.' : (conviteErr?.message ?? 'Falha ao convidar.') },
        jaExiste ? 409 : 400
      );
    }

    // O gatilho handle_new_user criou um profile sem tenant; vincula ao tenant (o gatilho de limite
    // de usuários dispara nesta atualização).
    const { error: vincErr } = await admin
      .from('profiles')
      .update({
        tenant_id: tenantId,
        role: 'USER',
        full_name: nome,
        email,
        perfil_id: perfilId,
        cargo_id: cargoId,
        fazendas_permitidas: fazendas,
      })
      .eq('id', convite.user.id)
      .is('tenant_id', null);

    if (vincErr) {
      // Não deixa login órfão (sem organização) caso o limite do plano ou outra regra recuse.
      await admin.auth.admin.deleteUser(convite.user.id);
      return json({ error: vincErr.message }, 400);
    }

    return json({ ok: true, user_id: convite.user.id });
  } catch (err) {
    return json({ error: (err as Error).message || 'Erro inesperado.' }, 500);
  }
});
