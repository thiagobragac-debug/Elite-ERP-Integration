import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { corsHeaders, iniciarCobrancaDePlano } from '../_shared/cobranca-edge.ts';

// SAAS-01 — Troca de plano: gera a cobrança (fatura 'troca_plano' pendente + Pix/boleto/cartão no gateway
// roteado) e guarda `tenants.plano_pendente`. O plano só muda quando o pagamento é confirmado
// (webhook → fn_saas_processar_evento). Corpo: { tenant_id, new_plan_id, forma: 'pix'|'boleto'|'cartao' }.
serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  return iniciarCobrancaDePlano(req, 'troca_plano', 'new_plan_id');
});
