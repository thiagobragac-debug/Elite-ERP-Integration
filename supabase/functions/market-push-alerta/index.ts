// Envia a notificação push (Web Push / VAPID) de um alerta de preço que disparou.
// Chamada só pelo banco (gatilho trg_market_alerts_push via pg_net), com o segredo no x-cron-key.
import { createClient } from 'jsr:@supabase/supabase-js@2';
import webpush from 'npm:web-push@3.6.7';
import { podeReceber } from './permissao.ts';

const NOMES: Record<string, string> = {
  boi_gordo_cepea: 'Boi Gordo (CEPEA)',
  bezerro_ms_cepea: 'Bezerro MS (CEPEA)',
  bezerro_sp_cepea: 'Bezerro SP (CEPEA)',
  milho_cepea: 'Milho (CEPEA)',
};

const json = (corpo: unknown, status = 200) =>
  new Response(JSON.stringify(corpo), { status, headers: { 'Content-Type': 'application/json' } });

const brl = (v: number) => `R$ ${Number(v).toFixed(2).replace('.', ',')}`;

Deno.serve(async (req) => {
  // Mesma autenticação da coleta CEPEA: só o agendador/banco, com o segredo no cabeçalho.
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

  let alertId: string | undefined;
  try {
    ({ alert_id: alertId } = await req.json());
  } catch {
    return json({ success: false, error: 'corpo_invalido' }, 400);
  }
  if (!alertId) {
    return json({ success: false, error: 'alert_id_ausente' }, 400);
  }

  const { data: alerta, error: errAlerta } = await supabase
    .from('market_alerts')
    .select(
      'id, tenant_id, created_by, indicator, tipo, direction, target_price, triggered_value, is_active, triggered_at'
    )
    .eq('id', alertId)
    .maybeSingle();
  if (errAlerta || !alerta || alerta.is_active || !alerta.triggered_at) {
    return json({ success: false, error: 'alerta_nao_disparado' }, 404);
  }

  // Avisa os navegadores inscritos de quem, hoje, pode ver o conteúdo (FRO-20): usuário ativo do cliente
  // com acesso ao Mercado (e ao Financeiro no alerta de margem). Removido ou bloqueado não recebe.
  const { data: todas } = await supabase
    .from('push_subscriptions')
    .select('id, user_id, endpoint, p256dh, auth')
    .eq('tenant_id', alerta.tenant_id);
  const { data: perfis, error: errPerfis } = await supabase
    .from('profiles')
    .select('id, role, perfis_usuario(permissoes)')
    .eq('tenant_id', alerta.tenant_id);
  if (errPerfis) {
    return json({ success: false, error: 'perfis_indisponiveis' }, 500);
  }
  const permitidos = new Set<string>();
  for (const p of perfis ?? []) {
    if (!podeReceber(p, alerta.tipo)) {
      continue;
    }
    const { data: u } = await supabase.auth.admin.getUserById(p.id);
    const bloqueadoAte = (u?.user as { banned_until?: string } | undefined)?.banned_until;
    if (u?.user && !(bloqueadoAte && new Date(bloqueadoAte) > new Date())) {
      permitidos.add(p.id);
    }
  }
  const inscricoes = (todas ?? []).filter((s) => permitidos.has(s.user_id));

  const nome = NOMES[alerta.indicator] ?? alerta.indicator;
  const carga = JSON.stringify({
    title: `Alerta de preço: ${nome}`,
    body:
      alerta.tipo === 'MARGEM_LOTE'
        ? `Margem do lote ${alerta.direction === 'UP' ? 'subiu até' : 'caiu até'} ${brl(alerta.triggered_value)} por @ (alvo ${brl(alerta.target_price)}).`
        : alerta.tipo === 'BASE'
          ? `Base da praça ${alerta.direction === 'UP' ? 'subiu até' : 'caiu até'} ${brl(alerta.triggered_value)} por @ (alvo ${brl(alerta.target_price)}).`
          : alerta.tipo === 'RELACAO_TROCA'
            ? `Relação de troca ${nome} ${alerta.direction === 'UP' ? 'subiu até' : 'caiu até'} ${Number(alerta.triggered_value).toFixed(2).replace('.', ',')} @ por bezerro (alvo ${Number(alerta.target_price).toFixed(2).replace('.', ',')}).`
            : `${nome} ${alerta.direction === 'UP' ? 'subiu até' : 'caiu até'} ${brl(alerta.triggered_value)} (alvo ${brl(alerta.target_price)}).`,
    url: '/mercado',
    tag: `market-alert-${alerta.id}`,
  });

  let enviados = 0;
  let removidos = 0;
  let falhas = 0;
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
        // inscrição expirada/revogada no navegador: limpa
        await supabase.from('push_subscriptions').delete().eq('id', s.id);
        removidos++;
      } else {
        falhas++;
        console.error('[market-push-alerta] falha no envio', status, (e as Error).message);
      }
    }
  }

  return json({ success: true, inscricoes: inscricoes?.length ?? 0, enviados, removidos, falhas });
});
