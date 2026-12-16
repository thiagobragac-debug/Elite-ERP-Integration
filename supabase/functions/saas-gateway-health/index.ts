import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

// SAAS-19: teste REAL das credenciais dos gateways (só o dono do SaaS). Faz uma leitura barata em cada
// gateway com a chave guardada em `supabase secrets` e devolve o resultado de verdade, sem expor a chave.
//   Asaas:   GET {ASAAS_API_URL}/api/v3/myAccount        (header access_token)
//   Pagar.me: GET {PAGARME_API_URL}/recipients?size=1     (Basic sk:)
//   Stripe:  GET https://api.stripe.com/v1/balance        (só se STRIPE_SECRET_KEY existir)

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });

interface Resultado {
  gateway: string;
  configurado: boolean;
  ok: boolean;
  http?: number;
  detalhe: string;
  ms?: number;
}

async function testar(
  gateway: string,
  chave: string | undefined,
  pedir: (chave: string) => Promise<Response>
): Promise<Resultado> {
  if (!chave) {
    return {
      gateway,
      configurado: false,
      ok: false,
      detalhe: 'Chave não configurada no servidor.',
    };
  }
  const t0 = Date.now();
  try {
    const r = await pedir(chave);
    const ms = Date.now() - t0;
    if (r.ok) {
      return {
        gateway,
        configurado: true,
        ok: true,
        http: r.status,
        ms,
        detalhe: 'Credencial válida.',
      };
    }
    const detalhe =
      r.status === 401 || r.status === 403
        ? 'Credencial recusada pelo gateway (chave errada, vencida ou de outro ambiente).'
        : `O gateway respondeu HTTP ${r.status}.`;
    return { gateway, configurado: true, ok: false, http: r.status, ms, detalhe };
  } catch (e) {
    return {
      gateway,
      configurado: true,
      ok: false,
      ms: Date.now() - t0,
      detalhe: `Não foi possível falar com o gateway: ${(e as Error).message}`,
    };
  }
}

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  const authHeader = req.headers.get('Authorization') ?? '';
  if (!authHeader.startsWith('Bearer ')) {
    return json({ error: 'Não autenticado.' }, 401);
  }
  const url = Deno.env.get('SUPABASE_URL') ?? '';
  const anon = Deno.env.get('SUPABASE_ANON_KEY') ?? '';
  const asUser = createClient(url, anon, { global: { headers: { Authorization: authHeader } } });
  const { data: u, error: ue } = await asUser.auth.getUser();
  if (ue || !u?.user) {
    return json({ error: 'Sessão inválida.' }, 401);
  }
  // Só o dono do SaaS: esta função do banco recusa os demais (erro 42501).
  const { error: pe } = await asUser.rpc('saas_estado_plataforma');
  if (pe) {
    return json({ error: 'Apenas o administrador do SaaS pode testar os gateways.' }, 403);
  }

  const asaasUrl = (Deno.env.get('ASAAS_API_URL') ?? 'https://sandbox.asaas.com').replace(
    /\/$/,
    ''
  );
  const pagarmeUrl = (Deno.env.get('PAGARME_API_URL') ?? 'https://api.pagar.me/core/v5').replace(
    /\/$/,
    ''
  );

  const resultados = await Promise.all([
    testar('asaas', Deno.env.get('ASAAS_API_KEY'), (k) =>
      fetch(`${asaasUrl}/api/v3/myAccount`, { headers: { access_token: k } })
    ),
    testar('pagarme', Deno.env.get('PAGARME_SECRET_KEY'), (k) =>
      fetch(`${pagarmeUrl}/recipients?size=1`, {
        headers: { Authorization: `Basic ${btoa(`${k}:`)}` },
      })
    ),
    ...(Deno.env.get('STRIPE_SECRET_KEY')
      ? [
          testar('stripe', Deno.env.get('STRIPE_SECRET_KEY'), (k) =>
            fetch('https://api.stripe.com/v1/balance', {
              headers: { Authorization: `Bearer ${k}` },
            })
          ),
        ]
      : []),
  ]);
  return json({ ok: resultados.every((r) => !r.configurado || r.ok), resultados });
});
