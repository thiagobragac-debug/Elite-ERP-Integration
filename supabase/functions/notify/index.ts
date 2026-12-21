import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

// SAAS-23: e-mails transacionais do SaaS (boas-vindas, fim do teste, fatura, acesso reduzido, aprovação).
// Roda por agendamento (pg_cron/pg_net ou agendador externo) com o segredo NOTIFY_CRON_SECRET no header
// `x-cron-secret`. Lê `notificacoes_pendentes()`, envia pelo Resend (EMAIL_API_KEY, remetente EMAIL_FROM)
// e grava em `notificacoes_enviadas` para nunca mandar o mesmo aviso duas vezes.

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers':
    'authorization, x-client-info, apikey, content-type, x-cron-secret',
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });

const brl = (v: unknown) =>
  new Intl.NumberFormat('pt-BR', { style: 'currency', currency: 'BRL' }).format(Number(v) || 0);
const dia = (v: unknown) => (v ? new Date(String(v)).toLocaleDateString('pt-BR') : '—');
const esc = (t: unknown) =>
  String(t ?? '').replace(
    /[&<>"']/g,
    (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!
  );

interface Pendente {
  tenant_id: string;
  tipo: string;
  ref_id: string;
  email: string;
  nome: string;
  dados: Record<string, unknown>;
}

function montar(p: Pendente): { assunto: string; corpo: string } | null {
  const nome = esc(p.nome);
  const d = p.dados ?? {};
  switch (p.tipo) {
    case 'boas_vindas':
      return {
        assunto: 'Bem-vindo ao Tauze',
        corpo: `Olá, ${nome}! Sua conta foi criada. Entre e siga o passo a passo "Primeiros passos" na tela inicial.`,
      };
    case 'trial_3_dias':
      return {
        assunto: 'Seu teste grátis termina em 3 dias',
        corpo: `Olá, ${nome}. Seu teste grátis termina em ${dia(d.fim)}. Escolha um plano em Administração › Assinatura para continuar lançando.`,
      };
    case 'trial_fim':
      return {
        assunto: 'Seu teste grátis terminou',
        corpo: `Olá, ${nome}. Seu teste terminou em ${dia(d.fim)}. Seus dados estão guardados e você pode consultá-los. Para voltar a lançar, escolha um plano.`,
      };
    case 'fatura_emitida':
      return {
        assunto: 'Nova fatura disponível',
        corpo: `Olá, ${nome}. Fatura de ${brl(d.valor)} (${esc(d.plano)}), vencimento ${dia(d.vencimento)}. Veja em Administração › Assinatura.`,
      };
    case 'fatura_atrasada':
      return {
        assunto: 'Fatura em atraso',
        corpo: `Olá, ${nome}. A fatura de ${brl(d.valor)} com vencimento em ${dia(d.vencimento)} está em atraso. Regularize para evitar o modo somente consulta.`,
      };
    case 'pagamento_confirmado':
      return {
        assunto: 'Pagamento confirmado',
        corpo: `Olá, ${nome}. Recebemos o pagamento de ${brl(d.valor)} em ${dia(d.pago_em)}. Obrigado!`,
      };
    case 'acesso_somente_leitura':
      return {
        assunto: 'Sua conta está em modo somente consulta',
        corpo: `Olá, ${nome}. Por pendência de pagamento sua conta passou ao modo somente consulta: você vê tudo, mas não lança. Regularize em Administração › Assinatura.`,
      };
    case 'acesso_suspenso':
      return {
        assunto: 'Sua conta foi suspensa',
        corpo: `Olá, ${nome}. Sua conta foi suspensa por pendência de pagamento. Fale com o suporte ou regularize a assinatura para reativar.`,
      };
    case 'aprovacao_pendente':
      return {
        assunto: 'Há uma aprovação esperando você',
        corpo: `Olá, ${nome}. Há uma aprovação pendente: ${esc(d.descricao)} (${brl(d.valor)}). Abra Administração › Aprovações.`,
      };
    default:
      return null;
  }
}

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  const segredo = Deno.env.get('NOTIFY_CRON_SECRET') ?? '';
  const enviado = req.headers.get('x-cron-secret') ?? '';
  // comparação em tempo constante (mesmo padrão das outras funções de agendador), não com !==
  let igual = segredo.length > 0 && segredo.length === enviado.length;
  if (igual) {
    let diff = 0;
    for (let i = 0; i < segredo.length; i++) {
      diff |= segredo.charCodeAt(i) ^ enviado.charCodeAt(i);
    }
    igual = diff === 0;
  }
  if (!igual) {
    return json({ error: 'Não autorizado.' }, 401);
  }
  const chaveEmail = Deno.env.get('EMAIL_API_KEY') ?? '';
  const remetente = Deno.env.get('EMAIL_FROM') ?? '';
  if (!chaveEmail || !remetente) {
    return json({ error: 'EMAIL_API_KEY e EMAIL_FROM não configurados.' }, 503);
  }

  const admin = createClient(
    Deno.env.get('SUPABASE_URL') ?? '',
    Deno.env.get('APP_SECRET_KEY') ?? Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? ''
  );
  const { data, error } = await admin.rpc('notificacoes_pendentes');
  if (error) {
    return json({ error: 'Falha ao ler notificações pendentes.' }, 500);
  }

  let enviados = 0;
  let falhas = 0;
  for (const p of (data ?? []) as Pendente[]) {
    const msg = montar(p);
    if (!msg) {
      continue;
    }
    const r = await fetch('https://api.resend.com/emails', {
      method: 'POST',
      headers: { Authorization: `Bearer ${chaveEmail}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        from: remetente,
        to: [p.email],
        subject: msg.assunto,
        html: `<p>${msg.corpo}</p><p style="color:#64748b;font-size:12px">Mensagem automática do Tauze.</p>`,
      }),
    });
    if (!r.ok) {
      falhas++;
      continue;
    }
    // Só marca como enviado depois que o provedor aceitou; falha tenta de novo na próxima rodada.
    await admin
      .from('notificacoes_enviadas')
      .insert({ tenant_id: p.tenant_id, tipo: p.tipo, ref_id: p.ref_id, destino: p.email });
    enviados++;
  }
  return json({ ok: true, enviados, falhas });
});
