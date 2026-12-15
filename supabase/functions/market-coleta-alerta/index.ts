// E-mail à administração da plataforma quando a coleta de cotações do dia falha (PCT-29, MER-05).
// Chamada só pelo banco (fn_mercado_avisar_falha_coleta, via pg_cron e pg_net), com o segredo no x-cron-key.
// Quem recebe: os SAAS_ADMIN com e-mail cadastrado. O envio usa a API do Resend; sem a chave configurada a função
// não envia nada e registra o motivo em market_coleta_avisos, que aparece em Painel > Saúde do Sistema.
//
// Segredos da função (supabase secrets set): RESEND_API_KEY, MERCADO_EMAIL_FROM (remetente de um domínio
// verificado no Resend, ex.: "Tauze <avisos@seudominio.com.br>").
import { createClient } from 'jsr:@supabase/supabase-js@2';
import { lerDados, montarMensagem } from './aviso.ts';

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

  const dados = lerDados(await req.json().catch(() => null));
  if (!dados) {
    return json({ success: false, error: 'corpo_invalido' }, 400);
  }

  const supabase = createClient(
    Deno.env.get('SUPABASE_URL')!,
    Deno.env.get('APP_SECRET_KEY') ?? Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
  );

  const { data: admins, error: errAdmins } = await supabase
    .from('profiles')
    .select('email')
    .eq('role', 'SAAS_ADMIN')
    .not('email', 'is', null);
  const destinatarios = [
    ...new Set((admins ?? []).map((a: { email: string }) => a.email.trim().toLowerCase())),
  ].filter((e) => /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(e));

  // O que aconteceu, para a tela de Saúde do Sistema e para não repetir a mensagem no mesmo dia.
  const registrar = async (enviadoOk: boolean, erro: string | null) => {
    const { error } = await supabase.from('market_coleta_avisos').upsert(
      {
        dia: dados.dia,
        faltando: dados.faltando,
        falhas_seguidas: dados.falhas_seguidas,
        destinatarios: destinatarios.length,
        enviado: enviadoOk,
        erro,
      },
      { onConflict: 'dia' }
    );
    if (error) {
      console.error('[market-coleta-alerta] falha ao registrar:', error.message);
    }
  };

  if (errAdmins || destinatarios.length === 0) {
    const erro = errAdmins?.message ?? 'nenhum administrador da plataforma com e-mail cadastrado';
    await registrar(false, erro);
    return json({ success: false, error: erro }, 200);
  }

  const chave = Deno.env.get('RESEND_API_KEY');
  const remetente = Deno.env.get('MERCADO_EMAIL_FROM');
  if (!chave || !remetente) {
    const erro = 'e-mail ainda não configurado (faltam RESEND_API_KEY e MERCADO_EMAIL_FROM)';
    await registrar(false, erro);
    return json({ success: false, error: 'email_nao_configurado' }, 200);
  }

  const msg = montarMensagem(dados);
  try {
    const resp = await fetch('https://api.resend.com/emails', {
      method: 'POST',
      headers: { Authorization: `Bearer ${chave}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        from: remetente,
        to: destinatarios,
        subject: msg.assunto,
        text: msg.texto,
        html: msg.html,
      }),
    });
    if (!resp.ok) {
      const corpo = (await resp.text()).slice(0, 300);
      await registrar(false, `provedor de e-mail respondeu ${resp.status}: ${corpo}`);
      return json({ success: false, error: 'provedor_recusou', status: resp.status }, 200);
    }
  } catch (e) {
    await registrar(false, `falha ao falar com o provedor de e-mail: ${(e as Error).message}`);
    return json({ success: false, error: 'provedor_indisponivel' }, 200);
  }

  await registrar(true, null);
  return json({ success: true, destinatarios: destinatarios.length });
});
