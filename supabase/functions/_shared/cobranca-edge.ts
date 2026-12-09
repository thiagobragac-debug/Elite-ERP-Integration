/* eslint-disable @typescript-eslint/no-explicit-any */
// PCT-01 · cola das Edge Functions de cobrança: lê segredos do ambiente, monta o roteamento a partir do
// painel do dono e implementa a "porta" de banco do orquestrador (_shared/gateways.ts).
// Chaves de API NUNCA vêm do banco nem do navegador: só de `supabase secrets` (variáveis de ambiente).
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import {
  chaveCombinaComAmbiente,
  normalizarForma,
  planoPodeSerContratado,
  roteamentoDeConfiguracao,
  vencimentoPadrao,
  type GatewayId,
} from './cobranca.ts';
import {
  criarAdaptadorAsaas,
  criarAdaptadorPagarme,
  ErroCobranca,
  iniciarCobranca,
  type ConfigGateways,
  type DepsCobranca,
  type PortaCobranca,
} from './gateways.ts';
import { exigirAdminDoTenant } from './exigir-admin-tenant.ts';

export const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

export const respostaJson = (corpo: unknown, status = 200) =>
  new Response(JSON.stringify(corpo), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });

export function clienteServico() {
  const url = Deno.env.get('SUPABASE_URL') ?? '';
  const chave = Deno.env.get('APP_SECRET_KEY') ?? Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
  return createClient(url, chave);
}

export function configGatewaysDoAmbiente(): ConfigGateways {
  return {
    asaasKey: Deno.env.get('ASAAS_API_KEY') ?? '',
    asaasUrl: Deno.env.get('ASAAS_API_URL') ?? 'https://sandbox.asaas.com',
    pagarmeKey: Deno.env.get('PAGARME_SECRET_KEY') ?? '',
    pagarmeUrl: Deno.env.get('PAGARME_API_URL') ?? 'https://api.pagar.me/core/v5',
  };
}

export function adaptadoresDoAmbiente(cfg = configGatewaysDoAmbiente()) {
  return {
    ...(cfg.asaasKey ? { asaas: criarAdaptadorAsaas(cfg) } : {}),
    ...(cfg.pagarmeKey ? { pagarme: criarAdaptadorPagarme(cfg) } : {}),
  };
}

/** Quem chama é SAAS_ADMIN? (só a conferência do perfil; a autorização já passou por exigirAdminDoTenant) */
export async function chamadorEhSaasAdmin(req: Request): Promise<boolean> {
  const url = Deno.env.get('SUPABASE_URL') ?? '';
  const anon = Deno.env.get('SUPABASE_ANON_KEY') ?? '';
  const auth = req.headers.get('Authorization') ?? '';
  const asUser = createClient(url, anon, { global: { headers: { Authorization: auth } } });
  const { data: u } = await asUser.auth.getUser();
  if (!u?.user) return false;
  const { data: perfil } = await clienteServico()
    .from('profiles')
    .select('role')
    .eq('id', u.user.id)
    .maybeSingle();
  return String(perfil?.role ?? '').toUpperCase() === 'SAAS_ADMIN';
}

export function portaSupabase(supabase: ReturnType<typeof clienteServico>): PortaCobranca {
  return {
    async criarFatura(f) {
      const { data, error } = await supabase
        .from('saas_invoices')
        .insert([f])
        .select('id')
        .single();
      if (error) throw error;
      return { id: data.id };
    },
    async atualizarFatura(id, patch) {
      const { error } = await supabase.from('saas_invoices').update(patch).eq('id', id);
      if (error) throw error;
    },
    async definirPlanoPendente(tenantId, plano) {
      const { error } = await supabase
        .from('tenants')
        .update({ plano_pendente: plano })
        .eq('id', tenantId);
      if (error) throw error;
    },
    async guardarCliente(tenantId, gateway, customerId) {
      const { data: t } = await supabase
        .from('tenants')
        .select('gateway_ids')
        .eq('id', tenantId)
        .single();
      const atual = (t?.gateway_ids ?? {}) as Record<string, any>;
      const novo = { ...atual, [gateway]: { ...(atual[gateway] ?? {}), customerId } };
      const { error } = await supabase
        .from('tenants')
        .update({ gateway_ids: novo })
        .eq('id', tenantId);
      if (error) throw error;
    },
    async faturasAbertas(tenantId, kinds, exceto) {
      const { data, error } = await supabase
        .from('saas_invoices')
        .select('id, gateway, gateway_payment_ids')
        .eq('tenant_id', tenantId)
        .in('status', ['pendente', 'atrasado'])
        .in('kind', kinds)
        .neq('id', exceto);
      if (error) throw error;
      return data ?? [];
    },
  };
}

/** Roteamento do painel + gateways realmente disponíveis (ligados no painel e com chave em `supabase secrets`). */
export async function montarDeps(
  supabase: ReturnType<typeof clienteServico>
): Promise<DepsCobranca> {
  const { data: linha } = await supabase
    .from('saas_payment_settings')
    .select('*')
    .limit(1)
    .maybeSingle();
  const { data: ligados } = await supabase
    .from('saas_gateway_settings')
    .select('gateway_name, is_active, environment');
  const cfg = configGatewaysDoAmbiente();
  const adaptadores = adaptadoresDoAmbiente(cfg);
  const disponiveis = new Set<GatewayId>();
  for (const g of ligados ?? []) {
    if (
      g.is_active &&
      (g.gateway_name === 'asaas' || g.gateway_name === 'pagarme') &&
      adaptadores[g.gateway_name as GatewayId]
    ) {
      const id = g.gateway_name as GatewayId;
      const chave = id === 'asaas' ? cfg.asaasKey : cfg.pagarmeKey;
      // Tela em "Sandbox" com chave de produção (ou o contrário): não cobra, para não gerar cobrança na conta errada.
      if (!chaveCombinaComAmbiente(id, g.environment, chave)) {
        console.error('GATEWAY_CHAVE_AMBIENTE_INCOERENTE', id, g.environment);
        continue;
      }
      disponiveis.add(id);
    }
  }
  // Chave pública do Pagar.me (pk_…) para o formulário de cartão tokenizar direto no gateway; só vale se
  // combinar com o ambiente escolhido na tela (mesma trava da chave secreta).
  const ambientePagarme = (ligados ?? []).find(
    (g: any) => g.gateway_name === 'pagarme'
  )?.environment;
  const publica = Deno.env.get('PAGARME_PUBLIC_KEY') ?? '';
  const chavePublicaPagarme =
    publica && chaveCombinaComAmbiente('pagarme', ambientePagarme, publica) ? publica : undefined;
  return {
    porta: portaSupabase(supabase),
    adaptadores,
    roteamento: roteamentoDeConfiguracao(linha),
    disponiveis,
    chavePublicaPagarme,
  };
}

/**
 * Início de cobrança de plano — compartilhado por saas-change-plan (troca) e saas-create-checkout (1ª assinatura).
 * O plano do cliente NÃO muda aqui: só o webhook de pagamento confirmado (fn_saas_processar_evento).
 */
export async function iniciarCobrancaDePlano(
  req: Request,
  kind: 'assinatura' | 'troca_plano',
  planoCampo: string
) {
  const corpo = await req.json().catch(() => ({}));
  const tenantId = corpo?.tenant_id;
  const planoId = corpo?.[planoCampo];
  const forma = normalizarForma(corpo?.forma);
  if (!tenantId || !planoId)
    return respostaJson({ error: `Informe tenant_id e ${planoCampo}.` }, 400);
  if (!forma)
    return respostaJson({ error: 'Escolha a forma de pagamento: Pix, boleto ou cartão.' }, 400);

  const negado = await exigirAdminDoTenant(req, corsHeaders, tenantId);
  if (negado) return negado;

  const supabase = clienteServico();
  const { data: tenant } = await supabase.from('tenants').select('*').eq('id', tenantId).single();
  if (!tenant) return respostaJson({ error: 'Organização não encontrada.' }, 404);
  const { data: plan } = await supabase
    .from('saas_plans')
    .select('id, name, price, is_public')
    .eq('id', planoId)
    .single();
  if (!plan) return respostaJson({ error: 'Plano não encontrado.' }, 404);

  if (!planoPodeSerContratado(plan, await chamadorEhSaasAdmin(req))) {
    return respostaJson({ error: 'Plano indisponível.' }, 400);
  }

  // Add-ons ativos continuam na mensalidade.
  const { data: addons } = await supabase
    .from('saas_tenant_addons')
    .select('saas_addons(price)')
    .eq('tenant_id', tenantId)
    .eq('status', 'active');
  const totalAddons = (addons ?? []).reduce(
    (s: number, a: any) => s + Number(a.saas_addons?.price ?? 0),
    0
  );
  const valor = Math.round((Number(plan.price) + totalAddons) * 100) / 100;

  const hoje = new Date();
  try {
    const deps = await montarDeps(supabase);
    const r = await iniciarCobranca(deps, {
      tenant,
      plano: { id: plan.id, name: plan.name },
      valor,
      kind,
      forma,
      hoje,
      vencimento: vencimentoPadrao(hoje),
      nota:
        kind === 'troca_plano'
          ? 'Troca de plano — aguardando pagamento'
          : 'Assinatura — aguardando pagamento',
    });
    await supabase.from('saas_audit_logs').insert([
      {
        action_type: kind === 'troca_plano' ? 'TROCA_PLANO_SOLICITADA' : 'CHECKOUT_CRIADO',
        target_tenant_id: tenantId,
        details: {
          fatura_id: r.faturaId,
          plano: plan.name,
          forma: r.forma,
          gateway: r.gateway,
          tentativas: r.tentativas,
        },
      },
    ]);
    return respostaJson({
      message: 'Cobrança gerada. O plano muda assim que o pagamento for confirmado.',
      fatura_id: r.faturaId,
      transparent_data: r.dados,
    });
  } catch (e) {
    if (e instanceof ErroCobranca) return respostaJson({ error: e.message }, e.status);
    console.error('Erro ao iniciar cobrança:', e);
    return respostaJson(
      { error: 'Não foi possível gerar a cobrança agora. Tente de novo em instantes.' },
      500
    );
  }
}
