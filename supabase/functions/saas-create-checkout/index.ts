import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { corsHeaders, iniciarCobrancaDePlano } from '../_shared/cobranca-edge.ts';

// SAAS-01 — Primeira assinatura (checkout): mesma regra da troca de plano; o plano NÃO é gravado aqui.
// Corpo: { tenant_id, plan_id, forma: 'pix'|'boleto'|'cartao', cupom?: string }. Para pagar uma fatura que já existe,
// use `saas-pay-invoice` (SAAS-07).
serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  return iniciarCobrancaDePlano(req, 'assinatura', 'plan_id');
});
