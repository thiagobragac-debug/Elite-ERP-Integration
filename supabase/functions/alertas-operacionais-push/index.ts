// Aviso diário (pg_cron) de carência, estoque e revisão. Quem recebe o quê é calculado no banco
// (fn_alertas_operacionais_push): só quem ativou o push, conforme o perfil e as fazendas.
import { createClient } from 'jsr:@supabase/supabase-js@2';
import webpush from 'npm:web-push@3.6.7';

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

  const vapidPublic = Deno.env.get('VAPID_PUBLIC_KEY');
  const vapidPrivate = Deno.env.get('VAPID_PRIVATE_KEY');
  if (!vapidPublic || !vapidPrivate) {
    return json({ success: false, error: 'vapid_nao_configurado' }, 500);
  }
  webpush.setVapidDetails('mailto:thiagobraga.c@gmail.com', vapidPublic, vapidPrivate);

  const supabase = createClient(
    Deno.env.get('SUPABASE_URL')!,
    Deno.env.get('APP_SECRET_KEY') ?? Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
  );

  const { data: avisos, error } = await supabase.rpc('fn_alertas_operacionais_push');
  if (error) {
    console.error('[alertas-operacionais-push]', error.message);
    return json({ success: false, error: 'alertas_indisponiveis' }, 500);
  }

  let enviados = 0;
  let removidos = 0;
  let falhas = 0;
  const dia = new Date().toISOString().slice(0, 10);
  for (const aviso of avisos ?? []) {
    const { data: inscricoes } = await supabase
      .from('push_subscriptions')
      .select('id, endpoint, p256dh, auth')
      .eq('tenant_id', aviso.tenant_id)
      .eq('user_id', aviso.user_id);
    const carga = JSON.stringify({
      title: 'Pendências de hoje na fazenda',
      body: aviso.corpo,
      url: aviso.url,
      tag: `operacional-${dia}`,
    });
    for (const s of inscricoes ?? []) {
      try {
        await webpush.sendNotification(
          { endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } },
          carga,
          { TTL: 60 * 60 * 12 }
        );
        enviados++;
      } catch (e) {
        const status = (e as { statusCode?: number }).statusCode;
        if (status === 404 || status === 410) {
          await supabase.from('push_subscriptions').delete().eq('id', s.id);
          removidos++;
        } else {
          falhas++;
          console.error('[alertas-operacionais-push] falha no envio', status, (e as Error).message);
        }
      }
    }
  }
  return json({ success: true, usuarios: avisos?.length ?? 0, enviados, removidos, falhas });
});
