import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { corsHeaders, gerenciarAddon } from '../_shared/cobranca-edge.ts';

// SAAS-08 — o cliente contrata e cancela módulos extras (add-ons). Ver gerenciarAddon em _shared/cobranca-edge.ts:
// valor proporcional aos dias do ciclo, pagamento antes de valer (webhook → fn_saas_processar_evento) e
// cancelamento que vale até o fim do ciclo já pago.
// Corpo: { tenant_id, addon_id, action: 'add' | 'cancel', forma?: 'pix'|'boleto'|'cartao', dry_run?: boolean }.
serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  return gerenciarAddon(req);
});
