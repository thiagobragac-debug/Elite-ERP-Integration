import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { corsHeaders, trocarDePlano } from '../_shared/cobranca-edge.ts';

// SAAS-01/SAAS-09 — Troca de plano com regra (ver trocarDePlano em _shared/cobranca-edge.ts): upgrade cobra a
// diferença proporcional, downgrade é agendado para o fim do ciclo e o uso é checado contra os limites do plano novo.
// O plano só muda quando o pagamento é confirmado (webhook → fn_saas_processar_evento).
// Corpo: { tenant_id, new_plan_id, forma?: 'pix'|'boleto'|'cartao', dry_run?: boolean, cupom?: string }.
serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  return trocarDePlano(req);
});
