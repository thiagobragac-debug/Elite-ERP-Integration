import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

// UX-11: API pública de LEITURA. Autenticação por chave (header `x-api-key`), criada em Administração ›
// Integrações. Só o hash da chave existe no banco. Limite de 120 chamadas por minuto por chave.
//   GET /api-v1/animais | /pesagens | /contas-pagar | /contas-receber   ?limit=100&offset=0
// Toda consulta é filtrada pela organização da chave (a chave de serviço ignora RLS, então o filtro é manual).

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'x-api-key, content-type',
  'Access-Control-Allow-Methods': 'GET, OPTIONS',
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });

const RECURSOS: Record<
  string,
  { tabela: string; colunas: string; ordem: string; extra?: (q: any) => any }
> = {
  animais: {
    tabela: 'animais',
    colunas:
      'id, brinco, sexo, raca, categoria, status, lote_id, fazenda_id, peso_atual, data_nascimento, data_entrada, updated_at',
    ordem: 'brinco',
  },
  pesagens: {
    tabela: 'pesagens',
    colunas: 'id, animal_id, lote_id, fazenda_id, peso, data_pesagem',
    ordem: 'data_pesagem',
  },
  'contas-pagar': {
    tabela: 'contas_pagar',
    colunas: 'id, descricao, valor_total, data_vencimento, status, fazenda_id, updated_at',
    ordem: 'data_vencimento',
  },
  'contas-receber': {
    tabela: 'contas_receber',
    colunas: 'id, descricao, valor_total, data_vencimento, status, fazenda_id, updated_at',
    ordem: 'data_vencimento',
  },
};

async function sha256Hex(texto: string): Promise<string> {
  const buf = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(texto));
  return Array.from(new Uint8Array(buf))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  if (req.method !== 'GET') {
    return json({ error: 'Somente leitura (GET).' }, 405);
  }
  const chave = req.headers.get('x-api-key') ?? '';
  if (!chave) {
    return json({ error: 'Informe a chave no header x-api-key.' }, 401);
  }
  const admin = createClient(
    Deno.env.get('SUPABASE_URL') ?? '',
    Deno.env.get('APP_SECRET_KEY') ?? Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? ''
  );
  const { data: v, error: ve } = await admin.rpc('api_key_validar', {
    p_hash: await sha256Hex(chave),
  });
  if (ve) {
    return json({ error: 'Falha ao validar a chave.' }, 500);
  }
  if (!v?.ok) {
    return v?.motivo === 'limite'
      ? json({ error: 'Limite de chamadas por minuto atingido.' }, 429)
      : json({ error: 'Chave inválida ou revogada.' }, 401);
  }

  // ADM-07: conta suspensa não lê dados pela API (a exportação continua no sistema).
  const { data: org } = await admin
    .from('tenants')
    .select('status')
    .eq('id', v.tenant_id)
    .maybeSingle();
  if (org?.status === 'suspenso') {
    return json(
      { error: 'Conta suspensa. Regularize a assinatura para voltar a usar a API.' },
      403
    );
  }

  const caminho = new URL(req.url).pathname.split('/').filter(Boolean);
  const recurso = caminho[caminho.length - 1];
  const def = RECURSOS[recurso];
  if (!def) {
    return json({ error: 'Recurso inexistente.', recursos: Object.keys(RECURSOS) }, 404);
  }
  if (!(v.escopos as string[]).includes(recurso)) {
    return json({ error: 'Esta chave não tem acesso a este recurso.' }, 403);
  }

  const params = new URL(req.url).searchParams;
  const limit = Math.min(Math.max(Number(params.get('limit')) || 100, 1), 500);
  const offset = Math.max(Number(params.get('offset')) || 0, 0);
  const { data, error } = await admin
    .from(def.tabela)
    .select(def.colunas)
    .eq('tenant_id', v.tenant_id)
    .order(def.ordem, { ascending: true })
    .range(offset, offset + limit - 1);
  if (error) {
    return json({ error: 'Falha ao consultar os dados.' }, 500);
  }
  return json({ dados: data, limit, offset });
});
