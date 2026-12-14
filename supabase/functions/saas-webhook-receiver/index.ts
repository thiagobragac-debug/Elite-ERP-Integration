/* eslint-disable @typescript-eslint/no-explicit-any */
import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import Stripe from 'https://esm.sh/stripe@12.0.0?target=deno';
import {
  assinaturaPagarmeValida,
  confirmarEventoPagarmeNaApi,
  normalizarEventoAsaas,
  normalizarEventoPagarme,
  normalizarEventoStripe,
  tokenAsaasValido,
  type EventoNormalizado,
} from '../_shared/cobranca.ts';
import { adaptadoresDoAmbiente, clienteServico } from '../_shared/cobranca-edge.ts';

// ─── RECEBIMENTO ÚNICO DE WEBHOOKS DA ASSINATURA (SAAS-02 / SAAS-03) ────────────
// Este é o ÚNICO endpoint de webhook de cobrança (a função antiga `saas-payment-webhook`, que não
// validava assinatura, foi apagada). Cada gateway é autenticado antes de qualquer leitura do banco:
//   • Asaas   → header `asaas-access-token` igual ao segredo ASAAS_WEBHOOK_TOKEN
//   • Pagar.me→ header `X-Hub-Signature` (HMAC do corpo bruto) com PAGARME_WEBHOOK_SECRET ou, na falta, a chave secreta da conta (PAGARME_SECRET_KEY)
//   • Stripe  → `stripe-signature` (legado; fora da tela, ainda recebe eventos de assinaturas antigas)
// Idempotência, localização da fatura, mudança de plano e validade acontecem em UMA transação no banco
// (fn_saas_processar_evento). Erro de banco → 500, para o gateway reenviar o evento.

const resposta = (corpo: unknown, status = 200) =>
  new Response(JSON.stringify(corpo), { status, headers: { 'Content-Type': 'application/json' } });

// Recusa registrada para diagnóstico (só nomes de headers e formato da assinatura; nunca valores, segredos ou corpo).
async function registrarRecusa(req: Request, corpoBruto: string, motivo: string) {
  try {
    let tipo: string | null = null;
    try {
      tipo = String(JSON.parse(corpoBruto)?.type ?? '') || null;
    } catch {
      /* corpo não era JSON */
    }
    const assinatura = req.headers.get('x-hub-signature');
    await clienteServico()
      .from('saas_audit_logs')
      .insert([
        {
          action_type: 'WEBHOOK_RECUSADO',
          details: {
            motivo,
            headers: [...req.headers.keys()].slice(0, 40),
            formato_assinatura: assinatura ? assinatura.split('=')[0].slice(0, 10) : null,
            tipo_evento: tipo,
            tamanho_corpo: corpoBruto.length,
          },
        },
      ]);
  } catch (e) {
    console.error('Não consegui registrar a recusa do webhook:', e);
  }
}

serve(async (req) => {
  if (req.method !== 'POST') {
    return new Response('Method not allowed', { status: 405 });
  }

  try {
    const corpoBruto = await req.text();
    let evento: EventoNormalizado | null = null;

    // ── 1) AUTENTICAÇÃO (antes de tocar no banco) ───────────────────────────
    if (req.headers.has('stripe-signature')) {
      const segredo = Deno.env.get('STRIPE_WEBHOOK_SECRET');
      if (!segredo) {
        return new Response('Stripe webhook secret missing', { status: 401 });
      }
      let payload: any;
      try {
        const stripe = new Stripe(Deno.env.get('STRIPE_SECRET_KEY') || '', {
          apiVersion: '2022-11-15',
        });
        payload = await stripe.webhooks.constructEventAsync(
          corpoBruto,
          req.headers.get('stripe-signature')!,
          segredo
        );
      } catch (err: any) {
        console.error('Assinatura Stripe inválida:', err.message);
        return new Response('Invalid Stripe signature', { status: 400 });
      }
      evento = normalizarEventoStripe(payload);
    } else if (req.headers.has('asaas-access-token')) {
      if (
        !tokenAsaasValido(
          req.headers.get('asaas-access-token'),
          Deno.env.get('ASAAS_WEBHOOK_TOKEN')
        )
      ) {
        return new Response('Invalid Asaas access token', { status: 401 });
      }
      evento = normalizarEventoAsaas(JSON.parse(corpoBruto));
    } else if (req.headers.has('x-hub-signature')) {
      // A tela de webhook do Pagar.me não tem campo de segredo: nas versões documentadas o HMAC usa a própria
      // chave secreta da conta. Aceita o segredo dedicado (se existir) OU a PAGARME_SECRET_KEY.
      const assinatura = req.headers.get('x-hub-signature');
      const segredos = [Deno.env.get('PAGARME_WEBHOOK_SECRET'), Deno.env.get('PAGARME_SECRET_KEY')];
      let ok = false;
      for (const s of segredos) {
        if (s && (await assinaturaPagarmeValida(corpoBruto, assinatura, s))) {
          ok = true;
        }
      }
      if (!ok) {
        await registrarRecusa(req, corpoBruto, 'pagarme_assinatura_invalida');
        return new Response('Invalid Pagar.me signature', { status: 401 });
      }
      evento = normalizarEventoPagarme(JSON.parse(corpoBruto));
    } else {
      // Pagar.me desta conta envia SEM assinatura: o corpo vira só um aviso e a verdade vem da API do gateway.
      let corpo: any = null;
      try {
        corpo = JSON.parse(corpoBruto);
      } catch {
        /* não é JSON */
      }
      const { pagarme } = adaptadoresDoAmbiente();
      if (!corpo || !pagarme?.consultarObjeto) {
        await registrarRecusa(req, corpoBruto, 'sem_credencial_conhecida');
        return new Response('Unauthorized Webhook Request', { status: 401 });
      }
      const conf = await confirmarEventoPagarmeNaApi(corpo, (rota, id) =>
        pagarme.consultarObjeto!(rota, id)
      );
      if (!conf.ok) {
        if (conf.motivo === 'tipo_nao_tratado') {
          return resposta({ received: true, message: 'Evento ignorado' });
        }
        await registrarRecusa(req, corpoBruto, `pagarme_nao_confirmado_${conf.motivo}`);
        return new Response('Webhook not confirmed', { status: 401 });
      }
      evento = conf.evento;
    }

    // Evento autêntico mas que não interessa (ex.: PAYMENT_CREATED): 200 para o gateway não reenviar.
    if (!evento) {
      return resposta({ received: true, message: 'Evento ignorado' });
    }

    // ── 2) APLICAÇÃO NO BANCO (idempotente, transação única) ────────────────
    const supabase = clienteServico();
    const { data: r, error } = await supabase.rpc('fn_saas_processar_evento', {
      p_gateway: evento.gateway,
      p_event_id: evento.eventId,
      p_tipo: evento.tipo,
      p_payment_ids: evento.paymentIds,
      p_subscription_id: evento.subscriptionId,
      p_customer_id: evento.customerId,
      p_referencia: evento.referencia,
      p_documento: evento.documento,
      p_valor: evento.valor,
      p_payload: JSON.parse(corpoBruto),
    });
    if (error) {
      console.error('Erro ao aplicar evento de pagamento:', error);
      return resposta({ error: 'Falha ao processar o evento' }, 500);
    }

    // ── 3) Troca de plano paga: a assinatura velha para de cobrar no gateway ──
    const anterior = r?.assinatura_anterior;
    if (
      anterior?.subscriptionId &&
      (anterior.gateway === 'asaas' || anterior.gateway === 'pagarme')
    ) {
      try {
        await adaptadoresDoAmbiente()[anterior.gateway as 'asaas' | 'pagarme']?.cancelarAssinatura(
          anterior.subscriptionId
        );
      } catch (e) {
        // O dinheiro novo já foi aplicado; o dono cancela a velha à mão se o gateway recusar.
        console.error('Não consegui cancelar a assinatura anterior:', anterior, e);
        await supabase.from('saas_audit_logs').insert([
          {
            action_type: 'ASSINATURA_ANTERIOR_NAO_CANCELADA',
            target_tenant_id: r.tenant_id,
            details: { ...anterior, erro: String((e as Error)?.message ?? e).slice(0, 300) },
          },
        ]);
      }
    }

    // ── 4) Upgrade (SAAS-09) ou módulo extra (SAAS-08) pago/estornado: a recorrência do gateway passa a cobrar o valor novo ──
    const atualizar = r?.atualizar_assinatura;
    if (
      atualizar?.subscriptionId &&
      (atualizar.gateway === 'asaas' || atualizar.gateway === 'pagarme')
    ) {
      try {
        await adaptadoresDoAmbiente()[
          atualizar.gateway as 'asaas' | 'pagarme'
        ]?.atualizarValorAssinatura?.(atualizar.subscriptionId, Number(atualizar.valor));
      } catch (e) {
        // O plano já mudou e o dinheiro entrou; o dono ajusta o valor da recorrência à mão se o gateway recusar.
        console.error('Não consegui atualizar o valor da assinatura:', atualizar, e);
        await supabase.from('saas_audit_logs').insert([
          {
            action_type: 'ASSINATURA_VALOR_NAO_ATUALIZADO',
            target_tenant_id: r.tenant_id,
            details: { ...atualizar, erro: String((e as Error)?.message ?? e).slice(0, 300) },
          },
        ]);
      }
    }

    return resposta({ received: true, status: r?.status ?? 'ok' });
  } catch (error: any) {
    console.error('Webhook error:', error);
    return resposta({ error: 'Falha ao processar o webhook' }, 500);
  }
});
