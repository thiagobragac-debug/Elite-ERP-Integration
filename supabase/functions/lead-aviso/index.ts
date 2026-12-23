// LAND-07: avisa o comercial quando alguém pede contato pelo site. Chamada só pelo banco (gatilho de saas_leads,
// via pg_net), com o segredo no x-cron-key. Notificação (Web Push) para os SAAS_ADMIN que ativaram o aviso no
// aparelho e e-mail (Resend) para o contato do site. Sem EMAIL_API_KEY e EMAIL_FROM, só a notificação sai.
import { createClient } from 'jsr:@supabase/supabase-js@2';
import webpush from 'npm:web-push@3.6.7';
import { montarEmail, type Lead } from './mensagem.ts';

const json = (corpo: unknown, status = 200) =>
  new Response(JSON.stringify(corpo), { status, headers: { 'Content-Type': 'application/json' } });

Deno.serve(async (req) => {
  const cronSecret = Deno.env.get('CRON_SECRET') ?? '';
  const enviado = req.headers.get('x-cron-key') ?? '';
  let igual = cronSecret.length > 0 && cronSecret.length === enviado.length;
  if (igual) {
    let diff = 0;
    for (let i = 0; i < cronSecret.length; i++) {
      diff |= cronSecret.charCodeAt(i) ^ enviado.charCodeAt(i);
    }
    igual = diff === 0;
  }
  if (!igual) {
    return json({ success: false, error: 'unauthorized' }, 401);
  }

  const leadId = (await req.json().catch(() => null))?.lead_id;
  if (!leadId) {
    return json({ success: false, error: 'lead_id_ausente' }, 400);
  }
  const supabase = createClient(
    Deno.env.get('SUPABASE_URL')!,
    Deno.env.get('APP_SECRET_KEY') ?? Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
  );
  const { data: lead } = await supabase
    .from('saas_leads')
    .select('id, name, email, phone, company_name, notes')
    .eq('id', leadId)
    .maybeSingle();
  if (!lead) {
    return json({ success: false, error: 'lead_nao_encontrado' }, 404);
  }

  const [push, email] = await Promise.all([
    enviarPush(supabase, lead as Lead),
    enviarEmail(supabase, lead as Lead),
  ]);
  return json({ success: true, push, email });
});

// deno-lint-ignore no-explicit-any
async function enviarPush(supabase: any, lead: Lead) {
  const publica = Deno.env.get('VAPID_PUBLIC_KEY');
  const privada = Deno.env.get('VAPID_PRIVATE_KEY');
  if (!publica || !privada) {
    return 'vapid_nao_configurado';
  }
  webpush.setVapidDetails('mailto:contato@tauze.com.br', publica, privada);
  const { data: admins } = await supabase.from('profiles').select('id').eq('role', 'SAAS_ADMIN');
  const { data: inscricoes } = await supabase
    .from('push_subscriptions')
    .select('id, endpoint, p256dh, auth')
    .in(
      'user_id',
      (admins ?? []).map((a: { id: string }) => a.id)
    );
  // a tela bloqueada mostra só o nome; telefone e e-mail ficam no painel
  const carga = JSON.stringify({
    title: 'Novo contato pelo site',
    body: `${lead.name}${lead.company_name ? ` (${lead.company_name})` : ''} pediu contato.`,
    url: '/saas/leads',
    tag: `lead-${lead.id}`,
  });
  let enviados = 0;
  for (const s of inscricoes ?? []) {
    try {
      await webpush.sendNotification(
        { endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } },
        carga,
        { TTL: 60 * 60 * 24 }
      );
      enviados++;
    } catch (e) {
      const status = (e as { statusCode?: number }).statusCode;
      if (status === 404 || status === 410) {
        await supabase.from('push_subscriptions').delete().eq('id', s.id);
      } else {
        console.error('[lead-aviso] falha no push', status, (e as Error).message);
      }
    }
  }
  return `${enviados} de ${inscricoes?.length ?? 0}`;
}

// deno-lint-ignore no-explicit-any
async function enviarEmail(supabase: any, lead: Lead) {
  const chave = Deno.env.get('EMAIL_API_KEY');
  const remetente = Deno.env.get('EMAIL_FROM');
  if (!chave || !remetente) {
    return 'email_nao_configurado';
  }
  const { data: cfg } = await supabase
    .from('system_settings')
    .select('landing_contact_email')
    .limit(1)
    .maybeSingle();
  const destino = cfg?.landing_contact_email;
  if (!destino) {
    return 'sem_destino';
  }
  try {
    const r = await fetch('https://api.resend.com/emails', {
      method: 'POST',
      headers: { Authorization: `Bearer ${chave}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ from: remetente, to: [destino], ...montarEmail(lead) }),
    });
    if (!r.ok) {
      console.error('[lead-aviso] e-mail recusado', r.status, (await r.text()).slice(0, 200));
      return `recusado_${r.status}`;
    }
    return 'enviado';
  } catch (e) {
    console.error('[lead-aviso] falha no e-mail', (e as Error).message);
    return 'falhou';
  }
}
