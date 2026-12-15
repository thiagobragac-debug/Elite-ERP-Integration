// Envia a notificação push (Web Push / VAPID) de uma aprovação que chegou à etapa de alguém, ou cujo prazo venceu.
// Chamada só pelo banco (gatilho de approval_queue e varredura do pg_cron via pg_net), com o segredo no x-cron-key.
// Quem recebe é calculado no banco (fn_aprovacao_destinatarios): só quem pode decidir a etapa agora.
import { createClient } from 'jsr:@supabase/supabase-js@2';
import webpush from 'npm:web-push@3.6.7';

const json = (corpo: unknown, status = 200) =>
  new Response(JSON.stringify(corpo), { status, headers: { 'Content-Type': 'application/json' } });

const brl = (v: number) =>
  Number(v).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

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
  webpush.setVapidDetails('mailto:suporte@tauzeclass.com.br', vapidPublic, vapidPrivate);

  const supabase = createClient(
    Deno.env.get('SUPABASE_URL')!,
    Deno.env.get('APP_SECRET_KEY') ?? Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
  );

  let queueId: string | undefined;
  let tipo: 'etapa' | 'vencida';
  try {
    const corpo = await req.json();
    queueId = corpo.queue_id;
    tipo = corpo.tipo === 'vencida' ? 'vencida' : 'etapa';
  } catch {
    return json({ success: false, error: 'corpo_invalido' }, 400);
  }
  if (!queueId) {
    return json({ success: false, error: 'queue_id_ausente' }, 400);
  }

  const { data: item } = await supabase
    .from('approval_queue')
    .select('id, tenant_id, type, amount, status, current_stage, total_stages')
    .eq('id', queueId)
    .maybeSingle();
  if (!item || String(item.status).toLowerCase() !== 'pending') {
    return json({ success: false, error: 'item_nao_pendente' }, 404);
  }

  const { data: destinatarios, error: errDest } = await supabase.rpc('fn_aprovacao_destinatarios', {
    p_queue: queueId,
  });
  if (errDest) {
    console.error('[aprovacao-push-aviso] destinatarios', errDest.message);
    return json({ success: false, error: 'destinatarios_indisponiveis' }, 500);
  }
  const ids = (destinatarios ?? []).map((d: { user_id: string }) => d.user_id);
  if (ids.length === 0) {
    return json({ success: true, destinatarios: 0, enviados: 0 });
  }

  const { data: inscricoes } = await supabase
    .from('push_subscriptions')
    .select('id, endpoint, p256dh, auth')
    .eq('tenant_id', item.tenant_id)
    .in('user_id', ids);

  const etapa =
    Number(item.total_stages) > 1 ? ` (etapa ${item.current_stage} de ${item.total_stages})` : '';
  const carga = JSON.stringify({
    title: tipo === 'vencida' ? 'Aprovação com prazo vencido' : 'Aprovação aguardando você',
    body: `${item.type} · ${brl(item.amount)}${etapa}`,
    url: '/aprovacoes',
    tag: `aprovacao-${item.id}-${tipo}`,
  });

  let enviados = 0;
  let removidos = 0;
  let falhas = 0;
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
        removidos++;
      } else {
        falhas++;
        console.error('[aprovacao-push-aviso] falha no envio', status, (e as Error).message);
      }
    }
  }
  return json({
    success: true,
    destinatarios: ids.length,
    inscricoes: inscricoes?.length ?? 0,
    enviados,
    removidos,
    falhas,
  });
});
