import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { corsHeaders, sincronizarRecorrencia } from '../_shared/cobranca-edge.ts';

// Baixa manual de fatura de upgrade ou módulo extra: ajusta o valor da recorrência no gateway (só SAAS_ADMIN).
// Corpo: { tenant_id }. Ver sincronizarRecorrencia em _shared/cobranca-edge.ts.
serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  return sincronizarRecorrencia(req);
});
