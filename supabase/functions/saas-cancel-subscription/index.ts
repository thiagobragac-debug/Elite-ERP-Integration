import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { cancelarAssinaturaDoTenant, corsHeaders } from '../_shared/cobranca-edge.ts';

// SAAS-10 — o cliente cancela a assinatura em /admin/assinatura. Ver cancelarAssinaturaDoTenant em
// _shared/cobranca-edge.ts: derruba a recorrência no gateway e grava `settings.acesso_ate` (fim do período pago);
// depois dessa data o process_billing_status passa a conta para "cancelado" (só consulta e exportação).
// Corpo: { tenant_id, dry_run?: boolean }.
serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  return cancelarAssinaturaDoTenant(req);
});
