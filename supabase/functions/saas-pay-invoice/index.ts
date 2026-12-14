import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { normalizarForma } from '../_shared/cobranca.ts';
import { ErroCobranca, normalizarEndereco, pagarFatura } from '../_shared/gateways.ts';
import { clienteServico, corsHeaders, montarDeps, respostaJson } from '../_shared/cobranca-edge.ts';
import { exigirAdminDoTenant } from '../_shared/exigir-admin-tenant.ts';

// SAAS-07 — "Pagar agora" / "Gerar novo link": reabre o pagamento de uma fatura existente SEM criar outra
// linha em saas_invoices. Corpo: { invoice_id, forma? } (forma só vale para fatura sem cobrança no gateway).
serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  try {
    const corpo = await req.json().catch(() => ({}));
    const invoiceId = corpo?.invoice_id;
    if (!invoiceId) {
      return respostaJson({ error: 'Informe invoice_id.' }, 400);
    }

    const supabase = clienteServico();
    const { data: fatura } = await supabase
      .from('saas_invoices')
      .select('*')
      .eq('id', invoiceId)
      .maybeSingle();
    if (!fatura) {
      return respostaJson({ error: 'Fatura não encontrada.' }, 404);
    }

    // Autorização pelo tenant DA FATURA (não pelo que o navegador disser).
    const negado = await exigirAdminDoTenant(req, corsHeaders, fatura.tenant_id);
    if (negado) {
      return negado;
    }

    const { data: tenant } = await supabase
      .from('tenants')
      .select('*')
      .eq('id', fatura.tenant_id)
      .single();
    if (!tenant) {
      return respostaJson({ error: 'Organização não encontrada.' }, 404);
    }

    // card_token: gerado pelo navegador direto no Pagar.me. É o ÚNICO dado de cartão que chega aqui (e não é logado).
    const cardToken =
      typeof corpo?.card_token === 'string' && /^token_[A-Za-z0-9]{6,64}$/.test(corpo.card_token)
        ? corpo.card_token
        : null;
    const deps = await montarDeps(supabase);
    const r = await pagarFatura(
      deps,
      tenant,
      fatura,
      normalizarForma(corpo?.forma),
      new Date(),
      cardToken,
      typeof corpo?.telefone === 'string'
        ? corpo.telefone.replace(/\D/g, '').slice(0, 13)
        : undefined,
      normalizarEndereco(corpo?.endereco) ?? undefined
    );
    return respostaJson({ fatura_id: fatura.id, transparent_data: r.dados });
  } catch (e) {
    if (e instanceof ErroCobranca) {
      return respostaJson({ error: e.message, ...(e.campo ? { campo: e.campo } : {}) }, e.status);
    }
    console.error('Erro ao pagar fatura:', e);
    return respostaJson(
      { error: 'Não foi possível abrir o pagamento agora. Tente de novo em instantes.' },
      500
    );
  }
});
