import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

// Convite real de usuário do tenant. Quem chama precisa estar logado e ter permissão de escrita em
// `admin_users` (checada pelo próprio banco com o JWT do chamador). O login só é criado aqui, com a
// chave de serviço, porque o navegador não pode criar contas.
//
// - e-mail novo: cria o login, envia o convite e vincula à organização (papel USER ou ADMIN);
// - e-mail que já pertence a outra organização (veterinário, contador, consultor): fica um convite
//   pendente (tabela tenant_convites) que a própria pessoa aceita ou recusa ao entrar no sistema.
//   A resposta é a mesma do e-mail novo, para não revelar quais e-mails existem na plataforma;
// - login sem nenhuma organização: vinculado direto;
// - `resend: true`: reenvia o convite de quem ainda nunca entrou.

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
const ADMIN_ROLES = ['ADMIN', 'ADMINISTRADOR', 'SAAS_ADMIN'];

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
    const service =
      Deno.env.get('APP_SECRET_KEY') ?? Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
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
    const papelChamador = String(chamador?.role ?? '').toUpperCase();
    // SAAS_ADMIN que está operando a empresa de um cliente (impersonação) convida PARA essa empresa:
    // o tenant do perfil dele é o da própria operadora. Para os demais, só o tenant do próprio perfil.
    const alvo = typeof body?.tenant_id === 'string' ? body.tenant_id : null;
    let tenantId = chamador?.tenant_id;
    if (alvo && papelChamador === 'SAAS_ADMIN') {
      const { data: t } = await admin.from('tenants').select('id').eq('id', alvo).maybeSingle();
      if (!t) {
        return json({ error: 'Empresa inválida.' }, 400);
      }
      // Esta função grava com a chave de serviço, que o RLS não alcança: para operar a empresa de OUTRO
      // cliente o dono do SaaS precisa de uma sessão de suporte vigente (motivo e prazo), checada pelo
      // servidor com o JWT de quem chama.
      if (alvo !== chamador?.tenant_id) {
        const { data: vigente, error: vigenteErr } = await asUser.rpc('fn_suporte_sessao_vigente', {
          p_tenant_id: alvo,
        });
        if (vigenteErr || vigente !== true) {
          return json(
            {
              error:
                'Para convidar usuários de um cliente, abra antes uma sessão de suporte com motivo para ele.',
            },
            403
          );
        }
      }
      tenantId = alvo;
    }
    if (!tenantId) {
      return json({ error: 'Usuário sem organização.' }, 403);
    }

    const email = String(body?.email ?? '')
      .trim()
      .toLowerCase();
    const nome = String(body?.full_name ?? '').trim();
    const perfilId = body?.perfil_id || null;
    const cargoId = body?.cargo_id || null;
    const fazendas: string[] = Array.isArray(body?.fazendas_permitidas)
      ? body.fazendas_permitidas
      : [];
    const reenviar = body?.resend === true;
    const papelPedido = String(body?.role ?? 'USER').toUpperCase() === 'ADMIN' ? 'ADMIN' : 'USER';

    if (!reenviar && !nome) {
      return json({ error: 'Informe o nome do usuário.' }, 400);
    }
    if (!EMAIL_RE.test(email)) {
      return json({ error: 'E-mail inválido.' }, 400);
    }
    // Só administrador cria outro administrador (o gatilho do banco confere de novo no UPDATE).
    if (papelPedido === 'ADMIN' && !ADMIN_ROLES.includes(papelChamador)) {
      return json({ error: 'Apenas um administrador pode convidar outro administrador.' }, 403);
    }

    // Perfil, cargo e fazendas precisam ser do mesmo tenant de quem convida.
    if (perfilId) {
      const { data } = await admin
        .from('perfis_usuario')
        .select('id, permissoes')
        .eq('id', perfilId)
        .eq('tenant_id', tenantId)
        .maybeSingle();
      if (!data) {
        return json({ error: 'Perfil de acesso inválido.' }, 400);
      }
      // Quem não é administrador só concede o que já tem. A gravação abaixo usa a chave de serviço,
      // que o gatilho do banco não barra, por isso a conferência é feita aqui.
      const { data: dentro, error: dentroErr } = await asUser.rpc(
        'fn_permissoes_dentro_das_minhas',
        { p_novas: data.permissoes }
      );
      if (dentroErr || dentro !== true) {
        return json(
          { error: 'Você não pode atribuir um perfil com permissões que você mesmo não tem.' },
          403
        );
      }
    }
    if (cargoId) {
      const { data } = await admin
        .from('cargos')
        .select('id')
        .eq('id', cargoId)
        .eq('tenant_id', tenantId)
        .maybeSingle();
      if (!data) {
        return json({ error: 'Cargo inválido.' }, 400);
      }
    }
    if (fazendas.length > 0) {
      const { data } = await admin
        .from('fazendas')
        .select('id')
        .eq('tenant_id', tenantId)
        .in('id', fazendas);
      if ((data?.length ?? 0) !== new Set(fazendas).size) {
        return json({ error: 'Fazenda inválida.' }, 400);
      }
    }
    // Quem só acessa algumas fazendas não convida para as outras (nem deixa a lista vazia, que libera todas).
    if (!reenviar && papelPedido !== 'ADMIN') {
      const { data: dentro, error: dentroErr } = await asUser.rpc('fn_fazendas_dentro_das_minhas', {
        p_novas: fazendas,
      });
      if (dentroErr || dentro !== true) {
        return json({ error: 'Você só pode dar acesso às fazendas que você também acessa.' }, 403);
      }
    }

    const redirectTo = req.headers.get('origin')
      ? `${req.headers.get('origin')}/definir-senha`
      : (Deno.env.get('INVITE_REDIRECT_URL') ?? undefined);
    const enviarConvite = () =>
      admin.auth.admin.inviteUserByEmail(email, {
        data: { full_name: nome || email.split('@')[0] },
        redirectTo,
      });

    // Esse e-mail já tem login?
    const { data: achados } = await admin.rpc('fn_buscar_usuario_por_email', { p_email: email });
    const existente = Array.isArray(achados) ? achados[0] : achados;

    if (existente?.id) {
      const { data: membro } = await admin
        .from('tenant_membros')
        .select('user_id')
        .eq('user_id', existente.id)
        .eq('tenant_id', tenantId)
        .maybeSingle();
      const pendente = !existente.ultimo_acesso;

      if (reenviar) {
        if (!membro) {
          return json({ error: 'Usuário não encontrado nesta organização.' }, 404);
        }
        if (!pendente) {
          return json(
            {
              error:
                'Esta pessoa já entrou no sistema. Se ela esqueceu a senha, use "Esqueci minha senha" na tela de login.',
            },
            409
          );
        }
        const { error: reErr } = await enviarConvite();
        if (reErr) {
          return json({ error: reErr.message || 'Não foi possível reenviar o convite.' }, 400);
        }
        return json({ ok: true, reenviado: true });
      }
      if (membro) {
        return json({ error: 'Esta pessoa já faz parte desta organização.' }, 409);
      }

      // Já pertence a outra organização: só entra nesta depois de aceitar (ADM-15).
      const { data: outras } = await admin
        .from('tenant_membros')
        .select('tenant_id')
        .eq('user_id', existente.id)
        .limit(1);
      // Quem já entrou no sistema também decide, mesmo sem empresa (ADM-04): ninguém é posto numa conta sem aceitar.
      if ((outras && outras.length > 0) || !pendente) {
        const { error: convErr } = await admin.from('tenant_convites').upsert(
          {
            tenant_id: tenantId,
            user_id: existente.id,
            role: papelPedido,
            perfil_id: perfilId,
            cargo_id: cargoId,
            fazendas_permitidas: fazendas,
            convidado_por: userData.user.id,
            expira_em: new Date(Date.now() + 14 * 24 * 60 * 60 * 1000).toISOString(),
          },
          { onConflict: 'tenant_id,user_id' }
        );
        // Antes da migration 20270421650100 a tabela não existe: segue o vínculo direto de antes.
        if (!convErr) {
          if (pendente) {
            await enviarConvite();
          }
          return json({ ok: true });
        }
        if (!['42P01', 'PGRST205'].includes(convErr.code ?? '')) {
          return json({ error: convErr.message }, 400);
        }
      }

      // Sem organização (ou sem a tabela de convites): vincula direto.
      const { error: membroErr } = await admin.from('tenant_membros').insert({
        user_id: existente.id,
        tenant_id: tenantId,
        role: papelPedido,
        perfil_id: perfilId,
        cargo_id: cargoId,
        fazendas_permitidas: fazendas,
      });
      if (membroErr) {
        return json({ error: membroErr.message }, 400);
      }

      // Sem organização ativa (cadastro solto): esta passa a ser a ativa.
      await admin
        .from('profiles')
        .update({
          tenant_id: tenantId,
          role: papelPedido,
          perfil_id: perfilId,
          cargo_id: cargoId,
          fazendas_permitidas: fazendas,
          full_name: nome,
          email,
        })
        .eq('id', existente.id)
        .is('tenant_id', null);

      // Convite antigo que nunca foi aberto: reenvia para a pessoa conseguir definir a senha.
      if (pendente) {
        await enviarConvite();
      }
      return json({ ok: true });
    }

    if (reenviar) {
      return json({ error: 'Usuário não encontrado.' }, 404);
    }

    // ADM-03: sem vaga no plano o convite nem sai (antes a pessoa recebia um link que não funcionava).
    // Antes da migration 20270504210000 a função não existe: vem erro e segue a conferência do banco, abaixo.
    const { data: vagas } = await admin.rpc('fn_vagas_de_usuario', { p_tenant: tenantId });
    if (typeof vagas === 'number' && vagas <= 0) {
      return json(
        {
          error:
            'O plano atingiu o limite de usuários. Inative um acesso ou mude de plano para convidar outra pessoa.',
        },
        400
      );
    }

    const { data: convite, error: conviteErr } = await enviarConvite();
    if (conviteErr || !convite?.user) {
      return json({ error: conviteErr?.message ?? 'Falha ao convidar.' }, 400);
    }

    // O gatilho handle_new_user criou um profile sem tenant; vincula ao tenant (o espelho em
    // tenant_membros e o limite de usuários do plano disparam nesta atualização).
    const { error: vincErr } = await admin
      .from('profiles')
      .update({
        tenant_id: tenantId,
        role: papelPedido,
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

    return json({ ok: true });
  } catch (err) {
    return json({ error: (err as Error).message || 'Erro inesperado.' }, 500);
  }
});
