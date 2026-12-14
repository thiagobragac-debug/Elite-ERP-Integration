import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { corsHeaders, sincronizarClienteGateway } from '../_shared/cobranca-edge.ts';

// Ao salvar "Dados de cobrança": completa o cadastro do cliente que já existe no Asaas (celular), para que o
// estorno de cobranças antigas não seja recusado. Corpo: { tenant_id }. Ver sincronizarClienteGateway.
serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  return sincronizarClienteGateway(req);
});
