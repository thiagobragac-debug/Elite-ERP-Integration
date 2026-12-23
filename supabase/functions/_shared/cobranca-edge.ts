/* eslint-disable @typescript-eslint/no-explicit-any */
// PCT-01 · cola das Edge Functions de cobrança: lê segredos do ambiente, monta o roteamento a partir do
// painel do dono e implementa a "porta" de banco do orquestrador (_shared/gateways.ts).
// Chaves de API NUNCA vêm do banco nem do navegador: só de `supabase secrets` (variáveis de ambiente).
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import {
  chaveCombinaComAmbiente,
  cupomDoCorpo,
  mensagemDoCupom,
  normalizarForma,
  planoPodeSerContratado,
  roteamentoDeConfiguracao,
  vencimentoPadrao,
  type GatewayId,
} from './cobranca.ts';
import {
  MSG_SEM_DOCUMENTO,
  atualizarClienteAsaas,
  criarAdaptadorAsaas,
  criarAdaptadorPagarme,
  atualizarValorDaAssinatura,
  cancelarAssinaturaDoCliente,
  cancelarCobrancaAvulsa,
  cancelarTrocasEmAberto,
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

/**
 * Lê a organização com o celular padrão: se o celular de cobrança estiver vazio, o Asaas recebe o WhatsApp da matriz
 * (cadastro inicial não pede um dado a mais).
 */
export async function carregarTenantParaCobranca(supabase: any, tenantId: string) {
  const { data: tenant } = await supabase.from('tenants').select('*').eq('id', tenantId).single();
  if (!tenant) {
    return null;
  }
  const { data: matriz } = await supabase
    .from('unidades')
    .select('telefone')
    .eq('tenant_id', tenantId)
    .ilike('tipo', 'matriz')
    .not('telefone', 'is', null)
    .limit(1)
    .maybeSingle();
  return { ...tenant, celular_padrao: matriz?.telefone ?? null };
}

/** SAAS-14: sem CPF/CNPJ o gateway recusa a cobrança; a tela abre os dados de cobrança em vez de mostrar erro de gateway. */
export function exigirDocumentoValido(tenant: { document?: string | null }): Response | null {
  const d = String(tenant?.document ?? '').replace(/\D/g, '');
  return d.length === 11 || d.length === 14
    ? null
    : respostaJson({ error: MSG_SEM_DOCUMENTO, campo: 'document' }, 422);
}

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

/**
 * Quem chama é SAAS_ADMIN com 2º fator? fn_pode_modulo só responde sim ao super admin em sessão aal2 (SEG-01); olhar só o
 * papel no perfil deixava a senha sozinha ajustar a recorrência de qualquer cliente.
 */
export async function chamadorEhSaasAdmin(req: Request): Promise<boolean> {
  const url = Deno.env.get('SUPABASE_URL') ?? '';
  const anon = Deno.env.get('SUPABASE_ANON_KEY') ?? '';
  const auth = req.headers.get('Authorization') ?? '';
  const asUser = createClient(url, anon, { global: { headers: { Authorization: auth } } });
  const { data: u } = await asUser.auth.getUser();
  if (!u?.user) {
    return false;
  }
  const { data: pode } = await asUser.rpc('fn_pode_modulo', {
    p_modulo: 'admin_billing',
    p_acao: 'write',
  });
  if (pode !== true) {
    return false;
  }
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
      if (error) {
        throw error;
      }
      return { id: data.id };
    },
    async atualizarFatura(id, patch) {
      const { error } = await supabase.from('saas_invoices').update(patch).eq('id', id);
      if (error) {
        throw error;
      }
    },
    async definirPlanoPendente(tenantId, plano) {
      const { error } = await supabase
        .from('tenants')
        .update({ plano_pendente: plano })
        .eq('id', tenantId);
      if (error) {
        throw error;
      }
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
      if (error) {
        throw error;
      }
    },
    async faturasAbertas(tenantId, kinds, exceto) {
      const { data, error } = await supabase
        .from('saas_invoices')
        .select('id, kind, status, due_date, target_plan_id, gateway, gateway_payment_ids')
        .eq('tenant_id', tenantId)
        .in('status', ['pendente', 'atrasado'])
        .in('kind', kinds)
        .neq('id', exceto);
      if (error) {
        throw error;
      }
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
  const cupom = cupomDoCorpo(corpo?.cupom);
  if (!tenantId || !planoId) {
    return respostaJson({ error: `Informe tenant_id e ${planoCampo}.` }, 400);
  }
  if (!forma) {
    return respostaJson({ error: 'Escolha a forma de pagamento: Pix, boleto ou cartão.' }, 400);
  }

  const negado = await exigirAdminDoTenant(req, corsHeaders, tenantId);
  if (negado) {
    return negado;
  }

  const supabase = clienteServico();
  const tenant = await carregarTenantParaCobranca(supabase, tenantId);
  if (!tenant) {
    return respostaJson({ error: 'Organização não encontrada.' }, 404);
  }
  const { data: plan } = await supabase
    .from('saas_plans')
    .select('id, name, price, is_public')
    .eq('id', planoId)
    .single();
  if (!plan) {
    return respostaJson({ error: 'Plano não encontrado.' }, 404);
  }

  if (!planoPodeSerContratado(plan, await chamadorEhSaasAdmin(req))) {
    return respostaJson({ error: 'Plano indisponível.' }, 400);
  }
  const semDocumento = exigirDocumentoValido(tenant);
  if (semDocumento) {
    return semDocumento;
  }

  // SAAS-03: com mensalidade vencida não se abre cobrança nova (a troca de plano já fazia esta conferência).
  const { data: atraso, error: erroAtraso } = await supabase.rpc('fn_tenant_dias_em_atraso', {
    p_tenant: tenantId,
  });
  if (erroAtraso) {
    console.error('Erro ao conferir mensalidade em atraso:', erroAtraso);
    return respostaJson(
      { error: 'Não foi possível conferir a assinatura agora. Tente de novo.' },
      500
    );
  }
  if (atraso != null) {
    const bloqueio = 'Há mensalidade em atraso. Pague em Faturas antes de contratar outro plano.';
    return respostaJson({ error: bloqueio, bloqueio }, 409);
  }

  // Quanto cobrar ao iniciar o ciclo: o banco decide (add-ons ativos continuam na mensalidade e a campanha vigente
  // desconta só o plano — SAAS-17).
  const { data: preco, error: erroPreco } = await supabase.rpc('fn_saas_preco_inicio', {
    p_tenant: tenantId,
    p_plano: plan.id,
    ...(cupom ? { p_codigo: cupom } : {}),
  });
  if (erroPreco || !preco) {
    console.error('Erro ao calcular o preço do plano:', erroPreco);
    return respostaJson({ error: 'Não foi possível calcular o valor agora. Tente de novo.' }, 500);
  }
  // PCT-02: cupom digitado que não vale não é ignorado em silêncio (o cliente pagaria sem o desconto que esperava).
  if (cupom && preco.cupom_motivo) {
    return respostaJson({ error: mensagemDoCupom(preco.cupom_motivo), campo: 'cupom' }, 400);
  }
  const valor = Number(preco.valor);

  const hoje = new Date();
  try {
    const deps = await montarDeps(supabase);
    const r = await iniciarCobranca(deps, {
      tenant,
      plano: { id: plan.id, name: plan.name },
      valor,
      valorRecorrencia: Number(preco.valor_proximo_ciclo),
      desconto: Number(preco.desconto),
      campanhaId: preco.campanha?.id ?? undefined,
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
          valor,
          desconto: preco.desconto,
          campanha: preco.campanha?.nome ?? null,
          forma: r.forma,
          gateway: r.gateway,
          tentativas: r.tentativas,
        },
      },
    ]);
    return respostaJson({
      message: 'Cobrança gerada. O plano muda assim que o pagamento for confirmado.',
      fatura_id: r.faturaId,
      valor_agora: valor,
      desconto: preco.desconto,
      transparent_data: r.dados,
    });
  } catch (e) {
    if (e instanceof ErroCobranca) {
      return respostaJson({ error: e.message, ...(e.campo ? { campo: e.campo } : {}) }, e.status);
    }
    console.error('Erro ao iniciar cobrança:', e);
    return respostaJson(
      { error: 'Não foi possível gerar a cobrança agora. Tente de novo em instantes.' },
      500
    );
  }
}

/**
 * SAAS-09 · troca de plano com regra (calculada no banco por fn_saas_calcular_troca_plano):
 *  - `dry_run: true` devolve { tipo, valor_agora, valor_proximo_ciclo, vigencia, excedentes, bloqueio } sem gravar;
 *  - upgrade: cobra só a diferença proporcional (fatura 'upgrade'); o plano muda quando o pagamento é confirmado;
 *  - downgrade: sem cobrança; agenda para o fim do ciclo e já ajusta o valor da recorrência no gateway;
 *  - início de ciclo (teste, ciclo vencido): preço cheio, como antes;
 *  - uso acima do limite do plano novo ou pendência: 409 com { error, excedentes | bloqueio }.
 * Corpo: { tenant_id, new_plan_id, forma?, dry_run? }.
 */
export async function trocarDePlano(req: Request) {
  const corpo = await req.json().catch(() => ({}));
  const tenantId = corpo?.tenant_id;
  const planoId = corpo?.new_plan_id;
  const dryRun = corpo?.dry_run === true;
  const cupom = cupomDoCorpo(corpo?.cupom);
  if (!tenantId || !planoId) {
    return respostaJson({ error: 'Informe tenant_id e new_plan_id.' }, 400);
  }

  const negado = await exigirAdminDoTenant(req, corsHeaders, tenantId);
  if (negado) {
    return negado;
  }

  const supabase = clienteServico();
  const tenant = await carregarTenantParaCobranca(supabase, tenantId);
  if (!tenant) {
    return respostaJson({ error: 'Organização não encontrada.' }, 404);
  }
  const { data: plan } = await supabase
    .from('saas_plans')
    .select('id, name, price, is_public')
    .eq('id', planoId)
    .single();
  if (!plan) {
    return respostaJson({ error: 'Plano não encontrado.' }, 404);
  }
  if (!planoPodeSerContratado(plan, await chamadorEhSaasAdmin(req))) {
    return respostaJson({ error: 'Plano indisponível.' }, 400);
  }

  const { data: calc, error: erroCalc } = await supabase.rpc('fn_saas_calcular_troca_plano', {
    p_tenant: tenantId,
    p_plano: planoId,
    ...(cupom ? { p_codigo: cupom } : {}),
  });
  if (erroCalc || !calc) {
    console.error('Erro ao calcular a troca de plano:', erroCalc);
    return respostaJson({ error: 'Não foi possível calcular a troca de plano agora.' }, 500);
  }
  const avisoDoCupom = cupom ? mensagemDoCupom(calc.cupom_motivo) : null;
  if (dryRun) {
    return respostaJson({ ...calc, cupom_mensagem: avisoDoCupom });
  }
  if (avisoDoCupom) {
    return respostaJson({ error: avisoDoCupom, campo: 'cupom' }, 400);
  }

  if (calc.bloqueio) {
    return respostaJson({ error: calc.bloqueio, bloqueio: calc.bloqueio }, 409);
  }
  if (Array.isArray(calc.excedentes) && calc.excedentes.length > 0) {
    return respostaJson(
      {
        error: 'O uso atual passa dos limites do plano escolhido. Reduza antes de trocar.',
        excedentes: calc.excedentes,
      },
      409
    );
  }

  const assinatura = tenant.gateway_ids?.assinatura as
    | { gateway?: string; subscriptionId?: string }
    | undefined;
  const temRecorrencia = !!(assinatura?.gateway && assinatura?.subscriptionId);
  const valorCicloAtual = async () => {
    const { data } = await supabase.rpc('fn_saas_valor_do_ciclo', {
      p_tenant: tenantId,
      p_plano: tenant.plano,
    });
    return Number(data);
  };

  try {
    // ── mantém o plano: só desfaz uma troca agendada ──
    if (calc.tipo === 'manter') {
      if (!calc.troca_agendada) {
        return respostaJson({ error: 'Este já é o seu plano.' }, 400);
      }
      if (temRecorrencia) {
        await atualizarValorDaAssinatura(
          await montarDeps(supabase),
          assinatura!.gateway!,
          assinatura!.subscriptionId!,
          await valorCicloAtual()
        );
      }
      await supabase.rpc('fn_saas_cancelar_troca_agendada', { p_tenant: tenantId });
      return respostaJson({ tipo: 'manter', message: 'A troca agendada foi cancelada.' });
    }

    // ── downgrade: sem cobrança, vale na virada do ciclo ──
    if (calc.tipo === 'downgrade') {
      const deps = await montarDeps(supabase);
      await cancelarTrocasEmAberto(deps, tenant);
      if (temRecorrencia) {
        await atualizarValorDaAssinatura(
          deps,
          assinatura!.gateway!,
          assinatura!.subscriptionId!,
          Number(calc.valor_proximo_ciclo)
        );
      }
      const { error: erroAgenda } = await supabase.rpc('fn_saas_agendar_downgrade', {
        p_tenant: tenantId,
        p_plano: planoId,
      });
      if (erroAgenda) {
        if (temRecorrencia) {
          // a troca não ficou agendada: devolve o valor de antes no gateway
          await atualizarValorDaAssinatura(
            deps,
            assinatura!.gateway!,
            assinatura!.subscriptionId!,
            await valorCicloAtual()
          ).catch((e) => console.error('Não consegui devolver o valor da assinatura:', e));
        }
        console.error('Erro ao agendar o downgrade:', erroAgenda);
        return respostaJson({ error: 'Não foi possível agendar a troca de plano agora.' }, 500);
      }
      return respostaJson({
        tipo: 'downgrade',
        message: 'Troca agendada. O plano novo vale a partir do fim do ciclo pago.',
        vigencia: calc.vigencia,
        valor_agora: 0,
      });
    }

    // ── upgrade (diferença do mês) ou início de ciclo (preço cheio): gera a cobrança ──
    const semDocumento = exigirDocumentoValido(tenant);
    if (semDocumento) {
      return semDocumento;
    }
    const forma = normalizarForma(corpo?.forma);
    if (!forma) {
      return respostaJson({ error: 'Escolha a forma de pagamento: Pix, boleto ou cartão.' }, 400);
    }
    const kind = calc.tipo === 'upgrade' ? 'upgrade' : 'troca_plano';
    const hoje = new Date();
    const deps = await montarDeps(supabase);
    const r = await iniciarCobranca(deps, {
      tenant,
      plano: { id: plan.id, name: plan.name },
      valor: Number(calc.valor_agora),
      // SAAS-17: só o início de ciclo ganha a campanha; o upgrade no meio do ciclo cobra a diferença cheia.
      ...(calc.tipo === 'inicio'
        ? {
            valorRecorrencia: Number(calc.valor_proximo_ciclo),
            desconto: Number(calc.desconto ?? 0),
            campanhaId: calc.campanha?.id ?? undefined,
          }
        : {}),
      kind,
      forma,
      hoje,
      vencimento: vencimentoPadrao(hoje),
      nota:
        kind === 'upgrade'
          ? 'Upgrade de plano — diferença proporcional, aguardando pagamento'
          : 'Troca de plano — aguardando pagamento',
    });
    await supabase.from('saas_audit_logs').insert([
      {
        action_type: kind === 'upgrade' ? 'UPGRADE_PLANO_SOLICITADO' : 'TROCA_PLANO_SOLICITADA',
        target_tenant_id: tenantId,
        details: {
          fatura_id: r.faturaId,
          plano: plan.name,
          valor: calc.valor_agora,
          desconto: calc.desconto ?? 0,
          campanha: calc.campanha?.nome ?? null,
          dias_restantes: calc.dias_restantes,
          dias_ciclo: calc.dias_ciclo,
          forma: r.forma,
          gateway: r.gateway,
          tentativas: r.tentativas,
        },
      },
    ]);
    return respostaJson({
      tipo: calc.tipo,
      message: 'Cobrança gerada. O plano muda assim que o pagamento for confirmado.',
      fatura_id: r.faturaId,
      valor_agora: calc.valor_agora,
      transparent_data: r.dados,
    });
  } catch (e) {
    if (e instanceof ErroCobranca) {
      return respostaJson({ error: e.message, ...(e.campo ? { campo: e.campo } : {}) }, e.status);
    }
    console.error('Erro na troca de plano:', e);
    return respostaJson(
      { error: 'Não foi possível concluir a troca de plano agora. Tente de novo em instantes.' },
      500
    );
  }
}

/**
 * PCT-02 · SAAS-08 — o cliente contrata e cancela módulos extras (add-ons). Corpo:
 *   { tenant_id, addon_id, action: 'add' | 'cancel', forma?: 'pix'|'boleto'|'cartao', dry_run?: boolean }
 * O cálculo e as regras vivem no banco (fn_saas_calcular_addon / fn_saas_contratar_addon / fn_saas_cancelar_addon);
 * aqui entram a autorização, a cobrança no gateway e o ajuste do valor da recorrência. O add-on só passa a valer
 * quando o pagamento é confirmado (webhook → fn_saas_processar_evento).
 */
export async function gerenciarAddon(req: Request) {
  const corpo = await req.json().catch(() => ({}));
  const tenantId = corpo?.tenant_id;
  const addonId = corpo?.addon_id;
  const acao = corpo?.action;
  const dryRun = corpo?.dry_run === true;
  if (!tenantId || !addonId || (acao !== 'add' && acao !== 'cancel')) {
    return respostaJson(
      { error: "Informe tenant_id, addon_id e action ('add' ou 'cancel')." },
      400
    );
  }

  const negado = await exigirAdminDoTenant(req, corsHeaders, tenantId);
  if (negado) {
    return negado;
  }

  const supabase = clienteServico();
  const tenant = await carregarTenantParaCobranca(supabase, tenantId);
  if (!tenant) {
    return respostaJson({ error: 'Organização não encontrada.' }, 404);
  }
  const { data: addon } = await supabase
    .from('saas_addons')
    .select('id, name')
    .eq('id', addonId)
    .maybeSingle();
  if (!addon) {
    return respostaJson({ error: 'Módulo extra não encontrado.' }, 404);
  }

  const { data: calc, error: erroCalc } = await supabase.rpc('fn_saas_calcular_addon', {
    p_tenant: tenantId,
    p_addon: addonId,
    p_acao: acao,
  });
  if (erroCalc || !calc) {
    console.error('Erro ao calcular o módulo extra:', erroCalc);
    return respostaJson({ error: 'Não foi possível calcular o módulo extra agora.' }, 500);
  }
  if (dryRun) {
    return respostaJson(calc);
  }
  if (calc.bloqueio) {
    return respostaJson({ error: calc.bloqueio, bloqueio: calc.bloqueio }, 409);
  }

  const assinatura = tenant.gateway_ids?.assinatura as
    | { gateway?: string; subscriptionId?: string }
    | undefined;
  const temRecorrencia = !!(assinatura?.gateway && assinatura?.subscriptionId);
  const valorCicloAtual = async () => {
    const { data } = await supabase.rpc('fn_saas_valor_do_ciclo', {
      p_tenant: tenantId,
      p_plano: tenant.plano,
    });
    return Number(data);
  };
  const auditar = (action_type: string, details: Record<string, unknown>) =>
    supabase
      .from('saas_audit_logs')
      .insert([{ action_type, target_tenant_id: tenantId, details }])
      .then(
        () => null,
        () => null
      );

  try {
    const deps = await montarDeps(supabase);

    // ── cancelar ──
    if (acao === 'cancel') {
      const estavaAtivo = calc.status_atual === 'active';
      // Ativo e com recorrência: o gateway passa a cobrar sem o módulo ANTES de gravar o cancelamento;
      // se o banco falhar, o valor volta (senão o cliente seria cobrado por algo que cancelou).
      if (estavaAtivo && temRecorrencia) {
        await atualizarValorDaAssinatura(
          deps,
          assinatura!.gateway!,
          assinatura!.subscriptionId!,
          Number(calc.valor_proximo_ciclo)
        );
      }
      const { data: r, error: erroCancela } = await supabase.rpc('fn_saas_cancelar_addon', {
        p_tenant: tenantId,
        p_addon: addonId,
      });
      if (erroCancela || !r) {
        if (estavaAtivo && temRecorrencia) {
          await atualizarValorDaAssinatura(
            deps,
            assinatura!.gateway!,
            assinatura!.subscriptionId!,
            await valorCicloAtual()
          ).catch((e) => console.error('Não consegui devolver o valor da assinatura:', e));
        }
        console.error('Erro ao cancelar o módulo extra:', erroCancela);
        return respostaJson({ error: 'Não foi possível cancelar o módulo extra agora.' }, 500);
      }
      // Pix/boleto de contratação cancelada antes de pagar não pode mais ser pago.
      for (const fatura of r.faturas_canceladas ?? []) {
        await cancelarCobrancaAvulsa(deps, fatura.gateway_payment_ids);
      }
      return respostaJson({
        acao: 'cancel',
        message: estavaAtivo
          ? 'Cancelamento registrado. O módulo extra continua valendo até o fim do ciclo já pago.'
          : 'Contratação cancelada.',
        vigencia: r.vigencia,
        valor_proximo_ciclo: r.valor_proximo_ciclo,
      });
    }

    // ── contratar (ou reativar dentro do ciclo já pago) ──
    const forma = normalizarForma(corpo?.forma);
    if (calc.tipo === 'contratar' && !forma) {
      return respostaJson({ error: 'Escolha a forma de pagamento: Pix, boleto ou cartão.' }, 400);
    }
    if (calc.tipo === 'contratar') {
      const semDocumento = exigirDocumentoValido(tenant);
      if (semDocumento) {
        return semDocumento;
      }
    }
    const { data: r, error: erroContrata } = await supabase.rpc('fn_saas_contratar_addon', {
      p_tenant: tenantId,
      p_addon: addonId,
    });
    if (erroContrata || !r) {
      console.error('Erro ao contratar o módulo extra:', erroContrata);
      return respostaJson(
        {
          // P0001 = regra de negócio escrita no banco (já em português); o resto é erro técnico e não vai ao cliente
          error:
            erroContrata?.code === 'P0001'
              ? erroContrata.message
              : 'Não foi possível contratar o módulo extra agora.',
        },
        409
      );
    }

    if (r.tipo === 'reativar') {
      // Já estava pago até o fim do ciclo: só volta a valer e a recorrência volta a incluí-lo.
      const sync = r.atualizar_assinatura;
      if (sync?.subscriptionId) {
        try {
          await atualizarValorDaAssinatura(
            deps,
            sync.gateway,
            sync.subscriptionId,
            Number(sync.valor)
          );
        } catch (e) {
          console.error('ASSINATURA_VALOR_NAO_ATUALIZADO', e);
          await auditar('ASSINATURA_VALOR_NAO_ATUALIZADO', {
            motivo: 'reativacao_addon',
            addon_id: addonId,
            valor: sync.valor,
          });
        }
      }
      return respostaJson({
        acao: 'add',
        tipo: 'reativar',
        message: 'O módulo extra voltou a valer, sem nova cobrança.',
        valor_agora: 0,
      });
    }

    const hoje = new Date();
    try {
      const cobranca = await iniciarCobranca(deps, {
        tenant,
        plano: { id: null, name: addon.name },
        valor: Number(r.valor_agora),
        kind: 'addon',
        targetAddonId: r.tenant_addon_id,
        forma: forma!,
        hoje,
        vencimento: vencimentoPadrao(hoje),
        nota: 'Módulo extra — proporcional ao ciclo, aguardando pagamento',
      });
      await auditar('ADDON_COBRANCA_GERADA', {
        fatura_id: cobranca.faturaId,
        addon: addon.name,
        valor: r.valor_agora,
        dias_restantes: r.dias_restantes,
        dias_ciclo: r.dias_ciclo,
        forma: cobranca.forma,
        gateway: cobranca.gateway,
        tentativas: cobranca.tentativas,
      });
      return respostaJson({
        acao: 'add',
        tipo: 'contratar',
        message:
          'Cobrança gerada. O módulo extra passa a valer assim que o pagamento for confirmado.',
        fatura_id: cobranca.faturaId,
        valor_agora: r.valor_agora,
        transparent_data: cobranca.dados,
      });
    } catch (e) {
      // Sem cobrança não há o que esperar: desfaz o pedido para o cliente poder tentar de novo.
      await supabase.rpc('fn_saas_cancelar_addon', { p_tenant: tenantId, p_addon: addonId }).then(
        () => null,
        (e2: unknown) => console.error('Não consegui desfazer a contratação pendente:', e2)
      );
      throw e;
    }
  } catch (e) {
    if (e instanceof ErroCobranca) {
      return respostaJson({ error: e.message, ...(e.campo ? { campo: e.campo } : {}) }, e.status);
    }
    console.error('Erro no módulo extra:', e);
    return respostaJson(
      { error: 'Não foi possível concluir agora. Tente de novo em instantes.' },
      500
    );
  }
}

/** Quem está chamando (id do usuário do token); usado só para a trilha de auditoria. */
export async function usuarioDaRequisicao(
  req: Request
): Promise<{ id: string; email: string | null } | null> {
  const url = Deno.env.get('SUPABASE_URL') ?? '';
  const anon = Deno.env.get('SUPABASE_ANON_KEY') ?? '';
  const auth = req.headers.get('Authorization') ?? '';
  const asUser = createClient(url, anon, { global: { headers: { Authorization: auth } } });
  const { data } = await asUser.auth.getUser();
  return data?.user ? { id: data.user.id, email: data.user.email ?? null } : null;
}

/**
 * SAAS-10 — o cliente cancela a assinatura. O acesso segue até o fim do período já pago; depois a conta vira só consulta.
 * Corpo: { tenant_id, dry_run?: boolean }. Com dry_run devolve o resumo (até quando vale, até quando os dados ficam).
 * Ordem: 1) derruba a recorrência no gateway (404 conta como sucesso; falha aborta SEM mexer no banco);
 *        2) grava o cancelamento no banco. Se o passo 2 falhar, repetir é seguro (o passo 1 é idempotente).
 */
export async function cancelarAssinaturaDoTenant(req: Request) {
  const corpo = await req.json().catch(() => ({}));
  const tenantId = corpo?.tenant_id;
  if (!tenantId) {
    return respostaJson({ error: 'Informe o tenant_id.' }, 400);
  }
  const negado = await exigirAdminDoTenant(req, corsHeaders, tenantId);
  if (negado) {
    return negado;
  }

  const supabase = clienteServico();
  const { data: resumo, error: erroResumo } = await supabase.rpc('fn_saas_simular_cancelamento', {
    p_tenant: tenantId,
  });
  if (erroResumo || !resumo) {
    return respostaJson({ error: 'Organização não encontrada.' }, 404);
  }
  if (corpo?.dry_run === true) {
    return respostaJson(resumo);
  }
  if (!resumo.tem_assinatura_paga) {
    return respostaJson({ error: 'Não há assinatura paga para cancelar.' }, 409);
  }
  if (resumo.ja_cancelado) {
    return respostaJson({ ...resumo, ja_cancelado: true });
  }

  try {
    const { data: tenant } = await supabase
      .from('tenants')
      .select('gateway_ids')
      .eq('id', tenantId)
      .single();
    const { data: pendentes } = await supabase
      .from('saas_invoices')
      .select('id, gateway_payment_ids')
      .eq('tenant_id', tenantId)
      .eq('status', 'pendente');
    const deps = await montarDeps(supabase);
    await cancelarAssinaturaDoCliente(deps, tenant ?? {}, pendentes ?? []);

    const usuario = await usuarioDaRequisicao(req);
    const { data: feito, error } = await supabase.rpc('fn_saas_cancelar_assinatura', {
      p_tenant: tenantId,
      p_usuario: usuario?.id ?? null,
    });
    if (error) {
      console.error('Gateway cancelado, mas o banco recusou:', error);
      return respostaJson(
        {
          error:
            'A cobrança recorrente foi cancelada, mas não consegui registrar agora. Clique em cancelar de novo para concluir.',
        },
        500
      );
    }
    return respostaJson({
      ...resumo,
      ...feito,
      acesso_ate: feito?.acesso_ate ?? resumo.acesso_ate,
      dados_guardados_ate: resumo.dados_guardados_ate,
    });
  } catch (e) {
    if (e instanceof ErroCobranca) {
      return respostaJson({ error: e.message }, e.status);
    }
    console.error('Erro ao cancelar a assinatura:', e);
    return respostaJson(
      { error: 'Não foi possível cancelar agora. Tente de novo em instantes.' },
      500
    );
  }
}

/**
 * Baixa manual de fatura de upgrade ou módulo extra (feita pelo dono da plataforma no painel): o banco já aplicou o
 * pagamento, mas só o webhook do gateway ajustava o valor da recorrência. Esta função refaz esse ajuste a partir do
 * banco (fn_saas_sincronizar_valor_ciclo), então repetir é seguro. Só SAAS_ADMIN. Corpo: { tenant_id }.
 */
/** Salvou os dados de cobrança: leva o celular ao cliente que já existe no Asaas (melhor esforço). */
export async function sincronizarClienteGateway(req: Request) {
  const corpo = await req.json().catch(() => ({}));
  const tenantId = corpo?.tenant_id;
  if (!tenantId) {
    return respostaJson({ error: 'Informe o tenant_id.' }, 400);
  }
  const negado = await exigirAdminDoTenant(req, corsHeaders, tenantId);
  if (negado) {
    return negado;
  }
  const supabase = clienteServico();
  const tenant = await carregarTenantParaCobranca(supabase, tenantId);
  if (!tenant) {
    return respostaJson({ error: 'Organização não encontrada.' }, 404);
  }
  try {
    const enviado = await atualizarClienteAsaas(configGatewaysDoAmbiente(), tenant);
    return respostaJson({ atualizado: enviado });
  } catch (e) {
    console.error('Não consegui atualizar o cliente no Asaas:', e);
    return respostaJson(
      { atualizado: false, error: 'O gateway não aceitou o celular agora.' },
      502
    );
  }
}

export async function sincronizarRecorrencia(req: Request) {
  if (!(await chamadorEhSaasAdmin(req))) {
    return respostaJson({ error: 'Somente a administração da plataforma pode fazer isso.' }, 403);
  }
  const corpo = await req.json().catch(() => ({}));
  const tenantId = corpo?.tenant_id;
  if (!tenantId) {
    return respostaJson({ error: 'Informe o tenant_id.' }, 400);
  }
  const supabase = clienteServico();
  const { data: alvo, error } = await supabase.rpc('fn_saas_sincronizar_valor_ciclo', {
    p_tenant: tenantId,
  });
  if (error) {
    console.error('Não consegui calcular o valor da recorrência:', error);
    return respostaJson({ error: 'Não foi possível calcular o valor da recorrência.' }, 500);
  }
  if (!alvo?.subscriptionId) {
    return respostaJson({ atualizada: false, motivo: 'sem_recorrencia_no_gateway' });
  }
  try {
    const deps = await montarDeps(supabase);
    await atualizarValorDaAssinatura(deps, alvo.gateway, alvo.subscriptionId, Number(alvo.valor));
    await supabase
      .from('saas_audit_logs')
      .insert([
        {
          action_type: 'RECORRENCIA_AJUSTADA_BAIXA_MANUAL',
          target_tenant_id: tenantId,
          details: { gateway: alvo.gateway, valor: Number(alvo.valor) },
        },
      ])
      .then(
        () => null,
        () => null
      );
    return respostaJson({ atualizada: true, valor: Number(alvo.valor), gateway: alvo.gateway });
  } catch (e) {
    console.error('Não consegui ajustar a recorrência no gateway:', e);
    return respostaJson(
      {
        error:
          'A baixa foi feita, mas o gateway recusou o novo valor da recorrência. Ajuste no painel do gateway.',
      },
      502
    );
  }
}
