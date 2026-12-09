/* eslint-disable @typescript-eslint/no-explicit-any */
// PCT-01 · adaptadores Asaas / Pagar.me e o orquestrador de cobrança (D-01).
//
// Regras que este arquivo garante:
//  - o número do cartão NUNCA passa por aqui: cartão é sempre página hospedada do gateway
//    (fatura do Asaas / link de pagamento do Pagar.me);
//  - a fatura nasce 'pendente' ANTES de chamar o gateway; falha → 'cancelado' com o motivo (sem fatura órfã);
//  - o plano do cliente NÃO muda aqui (só o webhook de pagamento confirmado muda — fn_saas_processar_evento);
//  - roteamento por forma com gateway reserva, só para cobrança nova;
//  - Pagar.me com dia de cobrança nunca acima de 28.
//
// Sem Deno.* e sem imports de rede: configuração, banco e fetch entram por parâmetro (testável).

import {
  diaDeCobranca,
  emCentavos,
  ordemDeGateways,
  type Forma,
  type GatewayId,
  type Roteamento,
} from './cobranca.ts';

export class ErroCobranca extends Error {
  status: number;
  constructor(mensagem: string, status = 400) {
    super(mensagem);
    this.status = status;
  }
}

export interface ConfigGateways {
  asaasKey: string;
  asaasUrl: string; // https://sandbox.asaas.com ou https://api.asaas.com
  pagarmeKey: string;
  pagarmeUrl: string; // https://api.pagar.me/core/v5
}

export interface TenantCobranca {
  id: string;
  nome?: string | null;
  /** Nome da coluna real em `tenants` (CPF/CNPJ). */
  document?: string | null;
  /** Apelido aceito para chamadores/testes que já usavam `documento`. */
  documento?: string | null;
  email?: string | null;
  gateway_ids?: Record<string, any> | null;
}

/** CPF/CNPJ só com dígitos, vindo da coluna `document` (ou do apelido `documento`). */
const documentoDe = (tenant: TenantCobranca): string =>
  soDigitos(tenant.document ?? tenant.documento);

export interface PedidoCobranca {
  modo: 'assinatura' | 'avulsa';
  forma: Forma;
  valor: number;
  descricao: string;
  vencimento: string; // AAAA-MM-DD
  diaCobranca: number;
  faturaId: string;
}

/** O que a tela precisa para mostrar o pagamento. Cartão → só checkoutUrl (página do gateway). */
export interface DadosPagamento {
  type: Forma;
  gateway: GatewayId;
  pixCode?: string;
  qrCodeBase64?: string;
  boletoBarcode?: string;
  boletoPdf?: string;
  checkoutUrl?: string;
}

export interface ResultadoCobranca {
  gateway: GatewayId;
  forma: Forma;
  /** Vão para saas_invoices.gateway_payment_ids (chaves: asaas_payment, asaas_subscription, pagarme_link …). */
  paymentIds: Record<string, string>;
  customerId: string | null;
  subscriptionId: string | null;
  dados: DadosPagamento;
}

export interface Adaptador {
  id: GatewayId;
  criarCobranca(tenant: TenantCobranca, pedido: PedidoCobranca): Promise<ResultadoCobranca>;
  consultarCobranca(
    paymentIds: Record<string, string>,
    forma: Forma
  ): Promise<DadosPagamento | null>;
  cancelarAssinatura(subscriptionId: string): Promise<void>;
}

type FetchFn = typeof fetch;

const soDigitos = (v: unknown) => String(v ?? '').replace(/\D/g, '');

async function lerJson(res: Response): Promise<any> {
  const t = await res.text();
  try {
    return t ? JSON.parse(t) : {};
  } catch {
    return { raw: t };
  }
}

// ─── Asaas ──────────────────────────────────────────────────────────────────────

/**
 * URL da API do Asaas a partir do que estiver em ASAAS_API_URL. Aceita:
 *  • já com versão:      https://api-sandbox.asaas.com/v3  (usa como está)
 *  • host de API:        https://api-sandbox.asaas.com  /  https://api.asaas.com  (+ /v3)
 *  • host legado:        https://sandbox.asaas.com  /  https://www.asaas.com      (+ /api/v3)
 */
export function baseApiAsaas(url: string): string {
  const limpa = String(url ?? '')
    .trim()
    .replace(/\/+$/, '');
  if (/\/v3$/.test(limpa)) return limpa;
  const host = limpa.replace(/^https?:\/\//, '').split('/')[0];
  return host.startsWith('api') ? `${limpa}/v3` : `${limpa}/api/v3`;
}

const BILLING_ASAAS: Record<Forma, string> = {
  pix: 'PIX',
  boleto: 'BOLETO',
  cartao: 'CREDIT_CARD',
};

export function criarAdaptadorAsaas(cfg: ConfigGateways, fetchImpl: FetchFn = fetch): Adaptador {
  const base = baseApiAsaas(cfg.asaasUrl);
  const chamar = async (metodo: string, caminho: string, corpo?: unknown) => {
    const res = await fetchImpl(`${base}${caminho}`, {
      method: metodo,
      headers: {
        access_token: cfg.asaasKey,
        'Content-Type': 'application/json',
        'User-Agent': 'tauze-erp',
      },
      body: corpo === undefined ? undefined : JSON.stringify(corpo),
    });
    const obj = await lerJson(res);
    if (!res.ok || obj?.errors) {
      const msg = obj?.errors?.[0]?.description ?? `Asaas respondeu ${res.status}`;
      throw new Error(msg);
    }
    return obj;
  };

  const detalhes = async (paymentId: string, forma: Forma): Promise<DadosPagamento> => {
    const dados: DadosPagamento = { type: forma, gateway: 'asaas' };
    if (forma === 'pix') {
      const qr = await chamar('GET', `/payments/${paymentId}/pixQrCode`);
      dados.pixCode = qr.payload;
      dados.qrCodeBase64 = qr.encodedImage ? `data:image/png;base64,${qr.encodedImage}` : undefined;
    } else if (forma === 'boleto') {
      const [pag, linha] = await Promise.all([
        chamar('GET', `/payments/${paymentId}`),
        chamar('GET', `/payments/${paymentId}/identificationField`),
      ]);
      dados.boletoBarcode = linha.identificationField;
      dados.boletoPdf = pag.bankSlipUrl;
    } else {
      // Cartão: a própria fatura do Asaas (página hospedada) recebe os dados do cartão.
      const pag = await chamar('GET', `/payments/${paymentId}`);
      dados.checkoutUrl = pag.invoiceUrl;
    }
    return dados;
  };

  return {
    id: 'asaas',

    async criarCobranca(tenant, pedido) {
      const documento = documentoDe(tenant);
      if (documento.length !== 11 && documento.length !== 14) {
        throw new ErroCobranca('Cadastre o CPF ou CNPJ da fazenda antes de gerar a cobrança.', 422);
      }
      let customerId: string | null = tenant.gateway_ids?.asaas?.customerId ?? null;
      if (!customerId) {
        const c = await chamar('POST', '/customers', {
          name: tenant.nome || 'Cliente Tauze',
          cpfCnpj: documento,
          email: tenant.email || undefined,
          externalReference: tenant.id,
        });
        customerId = c.id;
      }
      const ids: Record<string, string> = {};
      let paymentId: string | null;
      let subscriptionId: string | null = null;
      let desfazer: (() => Promise<void>) | null = null;

      try {
        if (pedido.modo === 'assinatura') {
          const sub = await chamar('POST', '/subscriptions', {
            customer: customerId,
            billingType: BILLING_ASAAS[pedido.forma],
            value: pedido.valor,
            nextDueDate: pedido.vencimento,
            cycle: 'MONTHLY',
            description: pedido.descricao,
          });
          subscriptionId = sub.id;
          ids.asaas_subscription = sub.id;
          desfazer = async () => {
            await chamar('DELETE', `/subscriptions/${sub.id}`);
          };
          const lista = await chamar('GET', `/subscriptions/${sub.id}/payments`);
          paymentId = lista.data?.[0]?.id ?? null;
        } else {
          const pag = await chamar('POST', '/payments', {
            customer: customerId,
            billingType: BILLING_ASAAS[pedido.forma],
            value: pedido.valor,
            dueDate: pedido.vencimento,
            description: pedido.descricao,
            externalReference: pedido.faturaId,
          });
          paymentId = pag.id;
          desfazer = async () => {
            await chamar('DELETE', `/payments/${pag.id}`);
          };
        }
        if (!paymentId) throw new Error('O Asaas não devolveu a primeira cobrança.');
        ids.asaas_payment = paymentId;
        return {
          gateway: 'asaas',
          forma: pedido.forma,
          paymentIds: ids,
          customerId,
          subscriptionId,
          dados: await detalhes(paymentId, pedido.forma),
        };
      } catch (e) {
        // Algo ficou criado no Asaas mas a cobrança não pôde ser entregue: cancela para não cobrar à toa.
        try {
          await desfazer?.();
        } catch (e2) {
          console.error('Não consegui desfazer a cobrança parcial no Asaas:', ids, motivo(e2));
        }
        throw e;
      }
    },

    async consultarCobranca(paymentIds, forma) {
      const id = paymentIds.asaas_payment ?? paymentIds.asaas_pix;
      return id ? detalhes(id, forma) : null;
    },

    async cancelarAssinatura(subscriptionId) {
      await chamar('DELETE', `/subscriptions/${subscriptionId}`);
    },
  };
}

// ─── Pagar.me ───────────────────────────────────────────────────────────────────

const METODOS_PAGARME: Record<Forma, string> = {
  pix: 'pix',
  boleto: 'boleto',
  cartao: 'credit_card',
};

/**
 * Corpo do link de pagamento hospedado do Pagar.me (checkout/tokenização na página deles).
 * ATENÇÃO — confirmar no sandbox antes de ligar em produção: os nomes de campo da recorrência
 * (`type: 'subscription'`, `cart_settings.recurrences`, `billing_day`) seguem a documentação v5, mas não
 * foram exercitados contra a API real nesta sessão (faltou chave de sandbox).
 */
export function montarPayloadLinkPagarme(
  tenant: TenantCobranca,
  pedido: PedidoCobranca
): Record<string, unknown> {
  const centavos = emCentavos(pedido.valor);
  const base: Record<string, any> = {
    is_building: false,
    name: pedido.descricao,
    type: pedido.modo === 'assinatura' ? 'subscription' : 'order',
    payment_settings: {
      accepted_payment_methods: [METODOS_PAGARME[pedido.forma]],
      ...(pedido.forma === 'cartao'
        ? {
            credit_card_settings: {
              operation_type: 'auth_and_capture',
              installments: [{ number: 1, total: centavos }],
            },
          }
        : {}),
    },
    customer_settings: {
      customer: {
        name: tenant.nome || 'Cliente Tauze',
        email: tenant.email || undefined,
        document: documentoDe(tenant) || undefined,
        type: documentoDe(tenant).length === 14 ? 'company' : 'individual',
      },
    },
    metadata: { invoice_id: pedido.faturaId, tenant_id: tenant.id },
  };
  if (pedido.modo === 'assinatura') {
    base.cart_settings = {
      recurrences: [
        {
          description: pedido.descricao,
          amount: centavos,
          interval: 'month',
          interval_count: 1,
          // Pagar.me não aceita dia de cobrança acima de 28.
          billing_day: Math.min(pedido.diaCobranca, 28),
        },
      ],
    };
  } else {
    base.cart_settings = {
      items: [
        {
          name: pedido.descricao,
          description: pedido.descricao,
          amount: centavos,
          default_quantity: 1,
        },
      ],
    };
  }
  return base;
}

export function criarAdaptadorPagarme(cfg: ConfigGateways, fetchImpl: FetchFn = fetch): Adaptador {
  const base = cfg.pagarmeUrl.replace(/\/$/, '');
  const auth = `Basic ${btoa(`${cfg.pagarmeKey}:`)}`;
  const chamar = async (metodo: string, caminho: string, corpo?: unknown) => {
    const res = await fetchImpl(`${base}${caminho}`, {
      method: metodo,
      headers: { Authorization: auth, 'Content-Type': 'application/json' },
      body: corpo === undefined ? undefined : JSON.stringify(corpo),
    });
    const obj = await lerJson(res);
    if (!res.ok) {
      const detalhe = obj?.errors ? JSON.stringify(obj.errors) : undefined;
      throw new Error(obj?.message ?? detalhe ?? `Pagar.me respondeu ${res.status}`);
    }
    return obj;
  };

  return {
    id: 'pagarme',

    async criarCobranca(tenant, pedido) {
      const link = await chamar('POST', '/paymentlinks', montarPayloadLinkPagarme(tenant, pedido));
      if (!link?.id || !link?.url) throw new Error('O Pagar.me não devolveu o link de pagamento.');
      return {
        gateway: 'pagarme',
        forma: pedido.forma,
        paymentIds: { pagarme_link: link.id },
        customerId: null, // o cliente nasce na página hospedada; o webhook devolve o id e o banco guarda
        subscriptionId: null,
        dados: { type: pedido.forma, gateway: 'pagarme', checkoutUrl: link.url },
      };
    },

    async consultarCobranca(paymentIds, forma) {
      const id = paymentIds.pagarme_link;
      if (!id) return null;
      const link = await chamar('GET', `/paymentlinks/${id}`);
      return { type: forma, gateway: 'pagarme', checkoutUrl: link.url };
    },

    async cancelarAssinatura(subscriptionId) {
      await chamar('DELETE', `/subscriptions/${subscriptionId}`);
    },
  };
}

// ─── Orquestrador ───────────────────────────────────────────────────────────────

export interface FaturaAberta {
  id: string;
  gateway: string | null;
  gateway_payment_ids: Record<string, string> | null;
}

/** Tudo que o orquestrador precisa do banco — a Edge Function implementa com o cliente Supabase. */
export interface PortaCobranca {
  criarFatura(f: Record<string, unknown>): Promise<{ id: string }>;
  atualizarFatura(id: string, patch: Record<string, unknown>): Promise<void>;
  definirPlanoPendente(tenantId: string, plano: string | null): Promise<void>;
  guardarCliente(tenantId: string, gateway: GatewayId, customerId: string): Promise<void>;
  faturasAbertas(tenantId: string, kinds: string[], exceto: string): Promise<FaturaAberta[]>;
}

export interface PedidoDeInicio {
  tenant: TenantCobranca;
  plano: { id: string; name: string };
  valor: number; // plano + add-ons ativos
  kind: 'assinatura' | 'troca_plano';
  forma: Forma;
  hoje: Date;
  vencimento: string;
  nota: string;
}

export interface DepsCobranca {
  porta: PortaCobranca;
  adaptadores: Partial<Record<GatewayId, Adaptador>>;
  roteamento: Roteamento;
  /** Gateways ligados no painel E com chave configurada. */
  disponiveis: ReadonlySet<GatewayId>;
}

export interface ResultadoInicio {
  faturaId: string;
  gateway: GatewayId;
  forma: Forma;
  dados: DadosPagamento;
  /** Gateways que falharam antes de o reserva funcionar (para o log). */
  tentativas: Array<{ gateway: GatewayId; erro: string }>;
}

/** Descrição curta e segura do erro do gateway para guardar em notes. */
const motivo = (e: unknown) => (e instanceof Error ? e.message : String(e)).slice(0, 300);

export async function iniciarCobranca(
  deps: DepsCobranca,
  p: PedidoDeInicio
): Promise<ResultadoInicio> {
  const ordem = ordemDeGateways(p.forma, deps.roteamento, deps.disponiveis);
  if (ordem.length === 0) {
    throw new ErroCobranca(
      'Nenhum meio de pagamento está ativo para esta forma. Fale com o suporte da Tauze.',
      503
    );
  }

  // 1) Fatura primeiro, como pendente.
  const fatura = await deps.porta.criarFatura({
    tenant_id: p.tenant.id,
    plan_name: p.plano.name,
    amount: p.valor,
    status: 'pendente',
    due_date: p.vencimento,
    gateway: ordem[0],
    forma: p.forma,
    kind: p.kind,
    target_plan_id: p.plano.id,
    gateway_payment_ids: {},
    notes: p.nota,
  });

  // 2) Gateway principal e, se não der, reserva (só para cobrança nova).
  const tentativas: ResultadoInicio['tentativas'] = [];
  for (const g of ordem) {
    const adaptador = deps.adaptadores[g];
    if (!adaptador) continue;
    let r: ResultadoCobranca;
    try {
      r = await adaptador.criarCobranca(p.tenant, {
        modo: 'assinatura',
        forma: p.forma,
        valor: p.valor,
        descricao: `Assinatura Tauze — ${p.plano.name}`,
        vencimento: p.vencimento,
        diaCobranca: diaDeCobranca(g, p.hoje),
        faturaId: fatura.id,
      });
    } catch (e) {
      tentativas.push({ gateway: g, erro: motivo(e) });
      console.error(`Cobrança em ${g} falhou:`, motivo(e));
      continue;
    }

    // A cobrança já existe no gateway. Se o banco falhar daqui em diante NÃO se tenta a reserva (geraria uma
    // segunda cobrança): desfaz a assinatura recém-criada e falha.
    try {
      const primeiroId = Object.values(r.paymentIds)[0] ?? null;
      await deps.porta.atualizarFatura(fatura.id, {
        gateway: r.gateway,
        forma: r.forma,
        gateway_payment_ids: r.paymentIds,
        payment_id: primeiroId,
        boleto_url: r.dados.boletoPdf ?? null,
        payment_link: r.dados.checkoutUrl ?? r.dados.boletoPdf ?? null,
        updated_at: new Date().toISOString(),
      });
      if (r.customerId) await deps.porta.guardarCliente(p.tenant.id, r.gateway, r.customerId);
      if (p.kind === 'troca_plano')
        await deps.porta.definirPlanoPendente(p.tenant.id, p.plano.name);
    } catch (e) {
      console.error('Falha ao registrar a cobrança já criada no gateway:', motivo(e));
      if (r.subscriptionId) {
        try {
          await adaptador.cancelarAssinatura(r.subscriptionId);
        } catch (e2) {
          console.error('Assinatura criada e não cancelada:', g, r.subscriptionId, motivo(e2));
        }
      }
      try {
        await deps.porta.atualizarFatura(fatura.id, {
          status: 'cancelado',
          notes: `Falha ao registrar a cobrança: ${motivo(e)}`,
          updated_at: new Date().toISOString(),
        });
      } catch {
        // a fatura segue pendente; o dono vê no painel
      }
      throw new ErroCobranca('Não foi possível registrar a cobrança agora. Tente de novo.', 500);
    }

    // 3) Faturas abertas anteriores do mesmo tipo deixam de valer (e suas assinaturas não cobram à toa).
    // Limpeza de melhor esforço: a cobrança nova já está valendo, então falha aqui não derruba a resposta.
    try {
      const antigas = await deps.porta.faturasAbertas(
        p.tenant.id,
        ['troca_plano', 'assinatura'],
        fatura.id
      );
      for (const a of antigas) {
        await deps.porta.atualizarFatura(a.id, {
          status: 'cancelado',
          notes: 'Substituída por uma nova cobrança do cliente.',
          updated_at: new Date().toISOString(),
        });
        const ids = a.gateway_payment_ids ?? {};
        for (const [chave, valor] of Object.entries(ids)) {
          const dono =
            chave === 'asaas_subscription'
              ? 'asaas'
              : chave === 'pagarme_subscription'
                ? 'pagarme'
                : null;
          if (!dono || !deps.adaptadores[dono]) continue;
          // Nunca derruba a assinatura que está valendo (paga); só as que nasceram de cobrança não paga.
          if (valor === p.tenant.gateway_ids?.assinatura?.subscriptionId) continue;
          try {
            await deps.adaptadores[dono]!.cancelarAssinatura(valor);
          } catch (e) {
            console.error(
              'Não consegui cancelar a assinatura antiga no gateway:',
              dono,
              valor,
              motivo(e)
            );
          }
        }
      }
    } catch (e) {
      console.error('Não consegui limpar as faturas abertas anteriores:', motivo(e));
    }
    return {
      faturaId: fatura.id,
      gateway: r.gateway,
      forma: r.forma,
      dados: r.dados,
      tentativas,
    };
  }

  // 4) Todos falharam: a fatura não pode ficar órfã e o plano não muda.
  await deps.porta.atualizarFatura(fatura.id, {
    status: 'cancelado',
    notes: `Não foi possível gerar a cobrança: ${tentativas.map((t) => `${t.gateway}: ${t.erro}`).join(' | ')}`,
    updated_at: new Date().toISOString(),
  });
  const primeiro = tentativas[0]?.erro ?? '';
  const erroDoCliente = tentativas.find((t) => /CPF ou CNPJ/.test(t.erro));
  throw new ErroCobranca(
    erroDoCliente
      ? erroDoCliente.erro
      : `Não foi possível gerar a cobrança agora. Tente de novo em alguns minutos. (${primeiro})`,
    502
  );
}

// ─── Pagar fatura existente (SAAS-07) ───────────────────────────────────────────

export interface FaturaParaPagar {
  id: string;
  tenant_id: string;
  amount: number;
  status: string;
  due_date: string;
  gateway: string | null;
  forma: string | null;
  kind: string;
  plan_name: string;
  gateway_payment_ids: Record<string, string> | null;
  payment_link?: string | null;
  boleto_url?: string | null;
}

/**
 * Reabre o pagamento de uma fatura SEM criar outra linha em saas_invoices:
 *  - fatura que já tem cobrança no gateway → busca de novo o mesmo Pix / boleto / link (mesmo QR Code);
 *  - fatura sem nada (lançada à mão) → cria cobrança avulsa pelo roteamento e grava na MESMA fatura.
 */
export async function pagarFatura(
  deps: DepsCobranca,
  tenant: TenantCobranca,
  fatura: FaturaParaPagar,
  formaEscolhida: Forma | null,
  hoje: Date
): Promise<{ gateway: GatewayId; forma: Forma; dados: DadosPagamento }> {
  if (fatura.status !== 'pendente' && fatura.status !== 'atrasado') {
    throw new ErroCobranca('Esta fatura não está em aberto.', 409);
  }
  const ids = fatura.gateway_payment_ids ?? {};
  const gatewayDaFatura =
    fatura.gateway === 'asaas' || fatura.gateway === 'pagarme' ? fatura.gateway : null;
  const formaDaFatura = (fatura.forma as Forma | null) ?? null;

  if (Object.keys(ids).length > 0 && !gatewayDaFatura) {
    // Fatura antiga (criada pela função anterior): não sobrescreve os ids que ainda podem ser pagos.
    const link = fatura.payment_link ?? fatura.boleto_url ?? null;
    if (!link) {
      throw new ErroCobranca(
        'Esta fatura é de um meio de pagamento antigo. Peça uma nova troca de plano para gerar outra cobrança.',
        409
      );
    }
    const forma = formaDaFatura ?? 'pix';
    return {
      gateway: 'asaas',
      forma,
      dados: { type: forma, gateway: 'asaas', checkoutUrl: link },
    };
  }

  if (Object.keys(ids).length > 0 && gatewayDaFatura) {
    const adaptador = deps.adaptadores[gatewayDaFatura];
    if (!adaptador)
      throw new ErroCobranca('O meio de pagamento desta fatura está indisponível no momento.', 503);
    const forma = formaDaFatura ?? formaEscolhida ?? 'pix';
    const dados = await adaptador.consultarCobranca(ids, forma);
    if (!dados) throw new ErroCobranca('Não encontrei a cobrança desta fatura no gateway.', 404);
    return { gateway: gatewayDaFatura, forma, dados };
  }

  // Fatura sem cobrança no gateway (lançada à mão): gera avulsa, na mesma fatura.
  const forma = formaEscolhida ?? 'pix';
  const ordem = ordemDeGateways(forma, deps.roteamento, deps.disponiveis);
  if (ordem.length === 0)
    throw new ErroCobranca('Nenhum meio de pagamento está ativo para esta forma.', 503);
  const erros: string[] = [];
  for (const g of ordem) {
    const adaptador = deps.adaptadores[g];
    if (!adaptador) continue;
    let r: ResultadoCobranca;
    try {
      const vencimento =
        fatura.due_date >= hoje.toISOString().slice(0, 10)
          ? fatura.due_date
          : hoje.toISOString().slice(0, 10);
      r = await adaptador.criarCobranca(tenant, {
        modo: 'avulsa',
        forma,
        valor: Number(fatura.amount),
        descricao: `Tauze — ${fatura.plan_name}`,
        vencimento,
        diaCobranca: diaDeCobranca(g, hoje),
        faturaId: fatura.id,
      });
    } catch (e) {
      erros.push(`${g}: ${motivo(e)}`);
      continue;
    }
    // Cobrança criada: falha de banco daqui em diante não tenta a reserva (o externalReference = id da fatura
    // ainda permite ao webhook casar o pagamento).
    {
      await deps.porta.atualizarFatura(fatura.id, {
        gateway: r.gateway,
        forma: r.forma,
        gateway_payment_ids: r.paymentIds,
        payment_id: Object.values(r.paymentIds)[0] ?? null,
        boleto_url: r.dados.boletoPdf ?? null,
        payment_link: r.dados.checkoutUrl ?? r.dados.boletoPdf ?? null,
        updated_at: new Date().toISOString(),
      });
      if (r.customerId) await deps.porta.guardarCliente(tenant.id, r.gateway, r.customerId);
      return { gateway: r.gateway, forma: r.forma, dados: r.dados };
    }
  }
  throw new ErroCobranca(
    `Não foi possível gerar a cobrança agora. Tente de novo em alguns minutos. (${erros[0] ?? ''})`,
    502
  );
}
