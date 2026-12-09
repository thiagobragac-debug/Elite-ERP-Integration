import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

// Remove uma pessoa da organização. Toda a regra mora no banco (RPC `admin_remover_membro`, que roda
// com o JWT de quem chama): permissão em `admin_users`, administrador só é removido por administrador,
// o último administrador ativo nunca é removido, e o cadastro/login só são apagados quando a pessoa
// não pertence a nenhuma outra organização. A tela já chama a RPC direto; esta função fica para
// quem ainda a usa.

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
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  if (req.method !== 'POST') {
    return json({ error: 'Método não permitido.' }, 405);
  }

  try {
    const url = Deno.env.get('SUPABASE_URL') ?? '';
    const anon = Deno.env.get('SUPABASE_ANON_KEY') ?? '';
    const authHeader = req.headers.get('Authorization') ?? '';
    if (!authHeader.startsWith('Bearer ')) {
      return json({ error: 'Não autenticado.' }, 401);
    }

    const asUser = createClient(url, anon, { global: { headers: { Authorization: authHeader } } });
    const { data: u, error: uErr } = await asUser.auth.getUser();
    if (uErr || !u?.user) {
      return json({ error: 'Sessão inválida.' }, 401);
    }

    const body = await req.json();
    const alvoId = String(body?.user_id ?? '');
    if (!alvoId) {
      return json({ error: 'Informe o usuário.' }, 400);
    }

    const { data, error } = await asUser.rpc('admin_remover_membro', {
      p_user_id: alvoId,
      p_tenant: typeof body?.tenant_id === 'string' && body.tenant_id ? body.tenant_id : null,
    });
    if (error) {
      return json({ error: error.message }, error.code === '42501' ? 403 : 400);
    }
    return json({ ok: true, ...(data as Record<string, unknown>) });
  } catch (err) {
    return json({ error: (err as Error).message || 'Erro inesperado.' }, 500);
  }
});
