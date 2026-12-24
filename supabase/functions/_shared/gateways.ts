/* eslint-disable @typescript-eslint/no-explicit-any */
// PCT-01 · adaptadores Asaas / Pagar.me e o orquestrador de cobrança (D-01).
//
// Regras que este arquivo garante:
//  - o número do cartão NUNCA passa por aqui: o navegador gera um token direto no Pagar.me e só o token chega;
//  - ninguém sai do site para pagar (Pix/boleto no Asaas, cartão no Pagar.me);
//  - a fatura nasce 'pendente' ANTES de chamar o gateway; falha → 'cancelado' com o motivo (sem fatura órfã);
//  - o plano do cliente NÃO muda aqui (só o webhook de pagamento confirmado muda — fn_saas_processar_evento);
//  - roteamento por forma com gateway reserva, só para cobrança nova;
//  - Pagar.me com dia de cobrança nunca acima de 28.
//
// Sem Deno.* e sem imports de rede: configuração, banco e fetch entram por parâmetro (testável).

import {
  diaDeCobranca,
  emCentavos,
  mensagemDeRecusa,
  formaDesligada,
  ordemDeGateways,
  type Forma,
  type GatewayId,
  type Roteamento,
} from './cobranca.ts';

export class ErroCobranca extends Error {
  status: number;
  /** Campo que o cliente precisa corrigir (ex.: 'document'); a tela abre o formulário certo. */
  campo?: string;
  constructor(mensagem: string, status = 400, campo?: string) {
    super(mensagem);
    this.status = status;
    this.campo = campo;
  }
}

export const MSG_SEM_DOCUMENTO = 'Informe o CPF ou CNPJ para emitir a cobrança.';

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
  /** `settings.cobranca.celular` guarda o celular de cobrança (o Asaas exige para estornar). */
  settings?: Record<string, any> | null;
  /** WhatsApp da matriz, usado quando o celular de cobrança não foi informado. */
  celular_padrao?: string | null;
}

/** Celular de cobrança só com dígitos (DDD + número), ou null se não for um celular válido. */
export const celularDe = (tenant: TenantCobranca): string | null => {
  for (const bruto of [tenant.settings?.cobranca?.celular, tenant.celular_padrao]) {
    let d = soDigitos(bruto);
    if (d.startsWith('55') && d.length > 11) {
      d = d.slice(2);
    }
    if (/^[1-9][0-9]9[0-9]{8}$/.test(d)) {
      return d;
    }
  }
  return null;
};

/** CPF/CNPJ só com dígitos, vindo da coluna `document` (ou do apelido `documento`). */
const documentoDe = (tenant: TenantCobranca): string =>
  soDigitos(tenant.document ?? tenant.documento);

export interface EnderecoCobranca {
  cep: string;
  rua: string;
  numero: string;
  bairro: string;
  cidade: string;
  uf: string;
}

/** Valida e normaliza o endereço vindo do navegador; devolve null se faltar algo. */
export function normalizarEndereco(e: any): EnderecoCobranca | null {
  const t = (v: unknown, max: number) =>
    String(v ?? '')
      .trim()
      .slice(0, max);
  const out: EnderecoCobranca = {
    cep: soDigitos(e?.cep),
    rua: t(e?.rua, 80),
    numero: t(e?.numero, 10),
    bairro: t(e?.bairro, 60),
    cidade: t(e?.cidade, 60),
    uf: t(e?.uf, 2).toUpperCase(),
  };
  if (out.cep.length !== 8 || !out.rua || !out.numero || !out.bairro || !out.cidade) {
    return null;
  }
  if (!/^[A-Z]{2}$/.test(out.uf)) {
    return null;
  }
  return out;
}

export interface PedidoCobranca {
  modo: 'assinatura' | 'avulsa';
  forma: Forma;
  valor: number;
  descricao: string;
  vencimento: string; // AAAA-MM-DD
  diaCobranca: number;
  faturaId: string;
  /** Cartão: token gerado pelo navegador direto no Pagar.me (nunca o número do cartão). */
  cardToken?: string;
  /** Cartão: celular com DDD (o Pagar.me exige ao criar o cliente). Só dígitos. */
  telefone?: string;
  /** Cartão: endereço de cobrança (o Pagar.me não tokeniza o endereço; precisa ir junto no pedido). */
  endereco?: EnderecoCobranca;
}

/** O que a tela precisa para mostrar o pagamento. Tudo acontece dentro do sistema (sem sair do site). */
export interface DadosPagamento {
  type: Forma;
  gateway: GatewayId;
  pixCode?: string;
  qrCodeBase64?: string;
  boletoBarcode?: string;
  boletoPdf?: string;
  /** Só faturas antigas (função anterior) ainda podem ter link externo. */
  checkoutUrl?: string;
  /** Cartão: a tela deve mostrar o formulário e tokenizar com esta chave pública. */
  requerCartao?: boolean;
  chavePublica?: string;
  /** Cartão: resultado imediato da cobrança; o plano só muda quando o webhook confirmar. */
  situacao?: 'processando' | 'pago';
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
  /** SAAS-09: muda o valor que a recorrência cobra daqui para a frente (upgrade pago, downgrade agendado). */
  atualizarValorAssinatura?(
    subscriptionId: string,
    valor: number,
    opcoes?: { cobrancasPendentes?: boolean }
  ): Promise<void>;
  /** SAAS-09: cancela uma cobrança avulsa ainda não paga (Pix/boleto de um upgrade substituído). */
  cancelarCobranca?(paymentId: string): Promise<void>;
  /** Só o Pagar.me: consulta um objeto (pedido, cobrança, fatura, assinatura) para confirmar um webhook. */
  consultarObjeto?(rota: string, id: string): Promise<Record<string, any> | null>;
  /** Só o Pagar.me: cobra o cartão com o token do navegador. */
  cobrarCartao?(tenant: TenantCobranca, pedido: PedidoCobranca): Promise<ResultadoCobranca>;
  /** Só o Pagar.me: tentativa anterior de cartão ainda vale? (evita cobrar duas vezes) */
  situacaoCartao?(ids: Record<string, string>): Promise<'em_andamento' | 'falhou' | null>;
}

type FetchFn = typeof fetch;

/** DELETE de algo que já não existe no gateway (404) não é erro: o que se queria (sumir) já aconteceu. */
function naoEncontradoViraSucesso(e: unknown) {
  if ((e as { status?: number } | null)?.status === 404) {
    return;
  }
  throw e;
}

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
  if (/\/v3$/.test(limpa)) {
    return limpa;
  }
  const host = limpa.replace(/^https?:\/\//, '').split('/')[0];
  return host.startsWith('api') ? `${limpa}/v3` : `${limpa}/api/v3`;
}

const BILLING_ASAAS: Record<Forma, string> = {
  pix: 'PIX',
  boleto: 'BOLETO',
  cartao: 'CREDIT_CARD',
};

/**
 * Completa o cadastro de um cliente que já existe no Asaas (celular). Devolve false quando não há o que enviar.
 * Sem celular válido no cadastro o Asaas recusa o estorno das cobranças desse cliente.
 */
export async function atualizarClienteAsaas(
  cfg: ConfigGateways,
  tenant: TenantCobranca,
  fetchImpl: FetchFn = fetch
): Promise<boolean> {
  const customerId = tenant.gateway_ids?.asaas?.customerId;
  const celular = celularDe(tenant);
  if (!customerId || !celular || !cfg.asaasKey) {
    return false;
  }
  const res = await fetchImpl(`${baseApiAsaas(cfg.asaasUrl)}/customers/${customerId}`, {
    method: 'PUT',
    headers: {
      access_token: cfg.asaasKey,
      'Content-Type': 'application/json',
      'User-Agent': 'tauze-erp',
    },
    body: JSON.stringify({ mobilePhone: celular }),
  });
  if (!res.ok) {
    throw new Error(`Asaas respondeu ${res.status}`);
  }
  return true;
}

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
      throw Object.assign(new Error(msg), { status: res.status });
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
    }
    return dados;
  };

  return {
    id: 'asaas',

    async criarCobranca(tenant, pedido) {
      if (pedido.forma === 'cartao') {
        throw new ErroCobranca('O cartão é cobrado pelo Pagar.me, dentro do sistema.', 422);
      }
      const documento = documentoDe(tenant);
      if (documento.length !== 11 && documento.length !== 14) {
        throw new ErroCobranca(MSG_SEM_DOCUMENTO, 422, 'document');
      }
      const celular = celularDe(tenant);
      let customerId: string | null = tenant.gateway_ids?.asaas?.customerId ?? null;
      if (!customerId) {
        const c = await chamar('POST', '/customers', {
          name: tenant.nome || 'Cliente Tauze',
          cpfCnpj: documento,
          email: tenant.email || undefined,
          mobilePhone: celular ?? undefined,
          externalReference: tenant.id,
        });
        customerId = c.id;
      } else if (celular) {
        // Cliente criado antes de haver celular: completa o cadastro (sem isso o Asaas recusa o estorno).
        // Falha aqui não pode barrar a cobrança.
        try {
          await chamar('PUT', `/customers/${customerId}`, { mobilePhone: celular });
        } catch {
          /* melhor esforço */
        }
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
        if (!paymentId) {
          throw new Error('O Asaas não devolveu a primeira cobrança.');
        }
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
      // 404 = já não existe (cancelada antes, ou apagada no painel): o objetivo está cumprido.
      await chamar('DELETE', `/subscriptions/${subscriptionId}`).catch(naoEncontradoViraSucesso);
    },

    async cancelarCobranca(paymentId) {
      await chamar('DELETE', `/payments/${paymentId}`).catch(naoEncontradoViraSucesso);
    },

    async atualizarValorAssinatura(subscriptionId, valor, opcoes) {
      // updatePendingPayments: a próxima cobrança já gerada (ainda não paga) também passa ao valor novo.
      // Com `cobrancasPendentes: false` (campanha, SAAS-17) a 1ª cobrança segue com desconto e só as seguintes mudam.
      await chamar('PUT', `/subscriptions/${subscriptionId}`, {
        value: valor,
        updatePendingPayments: opcoes?.cobrancasPendentes ?? true,
      });
    },
  };
}

// ─── Pagar.me (cartão, dentro do sistema) ──────────────────────────────────────

/**
 * O número do cartão NUNCA chega ao nosso servidor: o navegador troca os dados por um `card_token` direto com o
 * Pagar.me (chave pública) e o servidor só cobra com o token. Pix e boleto são do Asaas; aqui só cartão.
 * ATENÇÃO — confirmar no sandbox: `billing_type: 'exact_day'` + `billing_day` da assinatura (billing_day só vale com exact_day, confirmado no sandbox) e o casamento dos eventos
 * (`charge.paid`, `invoice.paid`) com a fatura.
 */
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
      // Mensagem + campos recusados: o motivo bruto só vai para log e observações da fatura, nunca para o cliente.
      const partes = [obj?.message, detalhe ?? JSON.stringify(obj).slice(0, 220)].filter(Boolean);
      throw Object.assign(
        new Error(partes.length ? partes.join(' | ') : `Pagar.me respondeu ${res.status}`),
        { status: res.status }
      );
    }
    return obj;
  };

  const clienteDe = (tenant: TenantCobranca, telefone?: string) => {
    const doc = documentoDe(tenant);
    if (doc.length !== 11 && doc.length !== 14) {
      throw new ErroCobranca(MSG_SEM_DOCUMENTO, 422, 'document');
    }
    const salvo = tenant.gateway_ids?.pagarme?.customerId;
    if (salvo) {
      return { customer_id: salvo };
    }
    const fone = soDigitos(telefone).replace(/^55(?=\d{10,11}$)/, '');
    if (fone.length !== 10 && fone.length !== 11) {
      throw new ErroCobranca('Informe o celular com DDD para concluir o pagamento.', 422);
    }
    return {
      customer: {
        name: tenant.nome || 'Cliente Tauze',
        email: tenant.email || undefined,
        document: doc,
        document_type: doc.length === 14 ? 'CNPJ' : 'CPF',
        type: doc.length === 14 ? 'company' : 'individual',
        code: tenant.id,
        phones: {
          mobile_phone: { country_code: '55', area_code: fone.slice(0, 2), number: fone.slice(2) },
        },
      },
    };
  };

  return {
    id: 'pagarme',

    async criarCobranca() {
      throw new ErroCobranca('O Pagar.me cobra só cartão, dentro do sistema.', 422);
    },

    async cobrarCartao(tenant, pedido): Promise<ResultadoCobranca> {
      if (!pedido.cardToken) {
        throw new ErroCobranca('Dados do cartão não informados.', 400);
      }
      const centavos = emCentavos(pedido.valor);
      const cliente = clienteDe(tenant, pedido.telefone);
      const metadata = { invoice_id: pedido.faturaId, tenant_id: tenant.id };
      const end = pedido.endereco;
      if (!end) {
        throw new ErroCobranca('Informe o endereço de cobrança do cartão (CEP e número).', 422);
      }
      // O endereço de cobrança não é tokenizado: vai junto na cobrança (exigido pelo Pagar.me com card_token).
      const card = {
        billing_address: {
          line_1: `${end.numero}, ${end.rua}, ${end.bairro}`,
          zip_code: end.cep,
          city: end.cidade,
          state: end.uf,
          country: 'BR',
        },
      };

      if (pedido.modo === 'assinatura') {
        const sub = await chamar('POST', '/subscriptions', {
          code: pedido.faturaId,
          payment_method: 'credit_card',
          currency: 'BRL',
          interval: 'month',
          interval_count: 1,
          billing_type: 'exact_day',
          // Pagar.me não aceita dia de cobrança acima de 28.
          billing_day: Math.min(pedido.diaCobranca, 28),
          installments: 1,
          statement_descriptor: 'TAUZE',
          card_token: pedido.cardToken,
          card,
          items: [
            {
              description: pedido.descricao,
              quantity: 1,
              pricing_scheme: { scheme_type: 'unit', price: centavos },
            },
          ],
          metadata,
          ...cliente,
        });
        if (!sub?.id) {
          throw new Error('O Pagar.me não devolveu a assinatura.');
        }
        const atual = await chamar('GET', `/subscriptions/${sub.id}`).catch(() => sub);
        if (atual?.status === 'failed' || atual?.status === 'canceled') {
          await chamar('DELETE', `/subscriptions/${sub.id}`).catch(() => null);
          throw new ErroCobranca(
            'O banco do cartão não autorizou o pagamento. Use outro cartão ou fale com o seu banco.',
            402
          );
        }
        return {
          gateway: 'pagarme',
          forma: 'cartao',
          paymentIds: { pagarme_subscription: sub.id },
          customerId: sub.customer?.id ?? null,
          subscriptionId: sub.id,
          dados: { type: 'cartao', gateway: 'pagarme', situacao: 'processando' },
        };
      }

      const ordem = await chamar('POST', '/orders', {
        code: pedido.faturaId,
        items: [{ amount: centavos, description: pedido.descricao, quantity: 1, code: 'fatura' }],
        payments: [
          {
            payment_method: 'credit_card',
            credit_card: {
              installments: 1,
              statement_descriptor: 'TAUZE',
              card_token: pedido.cardToken,
              card,
            },
          },
        ],
        metadata,
        ...cliente,
      });
      const cobranca = ordem?.charges?.[0];
      if (ordem?.status === 'failed' || cobranca?.status === 'failed') {
        const motivoRecusa =
          cobranca?.last_transaction?.acquirer_message ??
          cobranca?.last_transaction?.gateway_response?.errors?.[0]?.message ??
          'não autorizado pelo emissor';
        console.error('Cartão recusado pelo Pagar.me:', String(motivoRecusa).slice(0, 300));
        throw new Error(String(motivoRecusa));
      }
      if (!ordem?.id) {
        throw new Error('O Pagar.me não devolveu o pedido.');
      }
      return {
        gateway: 'pagarme',
        forma: 'cartao',
        paymentIds: {
          pagarme_order: ordem.id,
          ...(cobranca?.id ? { pagarme_charge: cobranca.id } : {}),
        },
        customerId: ordem.customer?.id ?? null,
        subscriptionId: null,
        dados: {
          type: 'cartao',
          gateway: 'pagarme',
          situacao: ordem.status === 'paid' ? 'pago' : 'processando',
        },
      };
    },

    async situacaoCartao(ids) {
      const caminho = ids.pagarme_subscription
        ? `/subscriptions/${ids.pagarme_subscription}`
        : ids.pagarme_order
          ? `/orders/${ids.pagarme_order}`
          : null;
      if (!caminho) {
        return null;
      }
      const obj = await chamar('GET', caminho);
      return ['failed', 'canceled'].includes(String(obj?.status)) ? 'falhou' : 'em_andamento';
    },

    async consultarCobranca() {
      return null;
    },

    async consultarObjeto(rota, id) {
      return await chamar('GET', `/${rota}/${id}`);
    },

    async cancelarAssinatura(subscriptionId) {
      await chamar('DELETE', `/subscriptions/${subscriptionId}`).catch(naoEncontradoViraSucesso);
    },

    // Confirmado no sandbox (14/12/2026): o PUT do item exige `status`; sem ele o Pagar.me responde 422
    // ("The status field is required") e a recorrência seguia cobrando o valor antigo.
    async atualizarValorAssinatura(subscriptionId, valor) {
      const sub = await chamar('GET', `/subscriptions/${subscriptionId}`);
      const item = Array.isArray(sub?.items) ? sub.items[0] : null;
      if (!item?.id) {
        throw new Error('O Pagar.me não devolveu o item da assinatura.');
      }
      await chamar('PUT', `/subscriptions/${subscriptionId}/items/${item.id}`, {
        description: item.description,
        quantity: item.quantity ?? 1,
        status: item.status ?? 'active',
        pricing_scheme: { scheme_type: 'unit', price: emCentavos(valor) },
      });
    },
  };
}

// ─── Orquestrador ───────────────────────────────────────────────────────────────

export interface FaturaAberta {
  id: string;
  kind?: string;
  status?: string;
  due_date?: string | null;
  target_plan_id?: string | null;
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
  /** Para 'addon' o id é nulo e o nome é o do módulo extra. */
  plano: { id: string | null; name: string };
  valor: number; // plano + add-ons ativos
  /**
   * 'upgrade' (SAAS-09): cobrança avulsa da diferença do mês; não cria assinatura nova nem estende a validade.
   * 'addon' (SAAS-08): cobrança avulsa do módulo extra (pro rata do ciclo); só ativa a contratação ao ser paga.
   */
  kind: 'assinatura' | 'troca_plano' | 'upgrade' | 'addon';
  /**
   * SAAS-17: campanha de desconto. `valor` já vem com o desconto (é o que se cobra agora); `valorRecorrencia` é o que a
   * recorrência cobra DEPOIS (preço cheio quando a campanha dura 1 ciclo). Só vale para a 1ª cobrança do ciclo.
   */
  valorRecorrencia?: number;
  desconto?: number;
  campanhaId?: string;
  /** Só 'addon': a contratação (saas_tenant_addons.id) que esta fatura paga. */
  targetAddonId?: string;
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
  /** Chave pública do Pagar.me (pk_…), já conferida com o ambiente; sem ela o cartão fica indisponível. */
  chavePublicaPagarme?: string;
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

/**
 * Derruba no gateway o Pix/boleto AVULSO de uma fatura que o banco já cancelou (upgrade substituído, add-on cancelado antes
 * de pagar). Sem isso o cliente ainda poderia pagar o QR Code antigo e o dinheiro entraria sem efeito. Melhor esforço.
 */
export async function cancelarCobrancaAvulsa(
  deps: Pick<DepsCobranca, 'adaptadores'>,
  ids: Record<string, string> | null | undefined
) {
  const pagamento = ids?.asaas_payment;
  if (!pagamento || !deps.adaptadores.asaas?.cancelarCobranca) {
    return;
  }
  try {
    await deps.adaptadores.asaas.cancelarCobranca(pagamento);
  } catch (e) {
    console.error('Não consegui cancelar a cobrança antiga no Asaas:', pagamento, motivo(e));
  }
}

/**
 * SAAS-10 — cliente cancelou a assinatura: derruba a recorrência no gateway (404 conta como sucesso) e as cobranças
 * avulsas ainda abertas, para nada ser cobrado depois do cancelamento.
 * A recorrência é OBRIGATÓRIA: se o gateway não responde, lança erro e o banco NÃO marca cancelado (senão o cliente
 * cancelaria na tela e continuaria sendo cobrado). As cobranças avulsas são melhor esforço (o banco já as cancela).
 */
export async function cancelarAssinaturaDoCliente(
  deps: Pick<DepsCobranca, 'adaptadores'>,
  tenant: { gateway_ids?: Record<string, any> | null },
  faturasAbertas: Array<{ gateway_payment_ids?: Record<string, string> | null }>
): Promise<{ assinaturaCancelada: boolean }> {
  const assinatura = tenant.gateway_ids?.assinatura as
    | { gateway?: string; subscriptionId?: string }
    | undefined;
  let assinaturaCancelada = false;
  if (assinatura?.gateway && assinatura?.subscriptionId) {
    const adaptador = deps.adaptadores[assinatura.gateway as GatewayId];
    if (!adaptador) {
      throw new ErroCobranca(
        'Não foi possível cancelar agora: o gateway da assinatura está indisponível. Tente de novo em alguns minutos.',
        503
      );
    }
    try {
      await adaptador.cancelarAssinatura(assinatura.subscriptionId);
      assinaturaCancelada = true;
    } catch (e) {
      console.error(
        'Não consegui cancelar a assinatura no gateway:',
        assinatura.gateway,
        motivo(e)
      );
      throw new ErroCobranca(
        'Não foi possível cancelar agora no gateway de pagamento. Nada foi alterado; tente de novo em alguns minutos.',
        502
      );
    }
  }
  for (const f of faturasAbertas) {
    const ids = f.gateway_payment_ids ?? {};
    await cancelarCobrancaAvulsa(deps, ids);
    // Assinatura avulsa nascida de uma cobrança ainda não paga (ex.: troca de plano aberta): também cai.
    for (const [chave, valor] of Object.entries(ids)) {
      const dono =
        chave === 'asaas_subscription'
          ? 'asaas'
          : chave === 'pagarme_subscription'
            ? 'pagarme'
            : null;
      if (!dono || !deps.adaptadores[dono] || valor === assinatura?.subscriptionId) {
        continue;
      }
      try {
        await deps.adaptadores[dono]!.cancelarAssinatura(valor);
      } catch (e) {
        console.error(
          'Não consegui cancelar a assinatura aberta no gateway:',
          dono,
          valor,
          motivo(e)
        );
      }
    }
  }
  return { assinaturaCancelada };
}

/**
 * SAAS-03: mensalidade (ou cobrança avulsa do dono) já vencida é dívida: só pagamento, baixa ou perdão do dono encerra.
 * Antes, iniciar uma cobrança nova e não pagar apagava a dívida e a conta voltava a 'ativo' na rotina da noite.
 * Checkout que o cliente abandonou (tem target_plan_id) não é dívida e continua sendo substituído.
 */
export function ehDividaVencida(f: FaturaAberta, hoje = new Date()): boolean {
  if ((f.kind !== 'assinatura' && f.kind !== 'manual') || f.target_plan_id) {
    return false;
  }
  return f.status === 'atrasado' || (!!f.due_date && f.due_date < hoje.toISOString().slice(0, 10));
}

/** Faturas abertas anteriores do mesmo tipo deixam de valer (e suas assinaturas não cobram à toa). */
async function substituirFaturasAbertas(
  deps: DepsCobranca,
  tenant: TenantCobranca,
  faturaAtualId: string,
  kinds: string[] = ['troca_plano', 'assinatura', 'upgrade']
) {
  // Limpeza de melhor esforço: a cobrança nova já está valendo, então falha aqui não derruba a resposta.
  try {
    const antigas = await deps.porta.faturasAbertas(tenant.id, kinds, faturaAtualId);
    for (const a of antigas) {
      if (ehDividaVencida(a)) {
        continue;
      }
      await deps.porta.atualizarFatura(a.id, {
        status: 'cancelado',
        notes: 'Substituída por uma nova cobrança do cliente.',
        updated_at: new Date().toISOString(),
      });
      const ids = a.gateway_payment_ids ?? {};
      // Upgrade é cobrança avulsa (não há assinatura para cancelar): o Pix/boleto antigo não pode ser pago depois,
      // senão o dinheiro entra e o plano não muda (a fatura já está cancelada).
      if (a.kind === 'upgrade') {
        await cancelarCobrancaAvulsa(deps, ids);
      }
      for (const [chave, valor] of Object.entries(ids)) {
        const dono =
          chave === 'asaas_subscription'
            ? 'asaas'
            : chave === 'pagarme_subscription'
              ? 'pagarme'
              : null;
        if (!dono || !deps.adaptadores[dono]) {
          continue;
        }
        // Nunca derruba a assinatura que está valendo (paga); só as que nasceram de cobrança não paga.
        if (valor === tenant.gateway_ids?.assinatura?.subscriptionId) {
          continue;
        }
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
}

/** O upgrade do mês só substitui outra troca em aberto; a renovação do ciclo (assinatura) segue valendo. */
const kindsSubstituidos = (kind: PedidoDeInicio['kind']) =>
  kind === 'upgrade' ? ['upgrade', 'troca_plano'] : ['troca_plano', 'assinatura', 'upgrade'];

/** Downgrade agendado: cobranças de troca ainda em aberto deixam de valer (e não mudam o plano ao serem pagas). */
export async function cancelarTrocasEmAberto(deps: DepsCobranca, tenant: TenantCobranca) {
  await substituirFaturasAbertas(deps, tenant, '00000000-0000-0000-0000-000000000000', [
    'troca_plano',
    'upgrade',
  ]);
}

/** Muda o valor da recorrência no gateway da assinatura vigente. Lança erro se o gateway recusar. */
export async function atualizarValorDaAssinatura(
  deps: Pick<DepsCobranca, 'adaptadores'>,
  gateway: string,
  subscriptionId: string,
  valor: number
): Promise<void> {
  const adaptador =
    gateway === 'asaas' || gateway === 'pagarme' ? deps.adaptadores[gateway] : undefined;
  if (!adaptador?.atualizarValorAssinatura) {
    throw new Error(`O gateway ${gateway} não está disponível para atualizar a assinatura.`);
  }
  await adaptador.atualizarValorAssinatura(subscriptionId, valor);
}

/** Cartão: registra a fatura pendente e devolve o formulário (sem cobrar). A cobrança sai quando o token chegar. */
async function iniciarCartao(deps: DepsCobranca, p: PedidoDeInicio): Promise<ResultadoInicio> {
  if (!deps.chavePublicaPagarme || !deps.adaptadores.pagarme?.cobrarCartao) {
    throw new ErroCobranca(
      'O pagamento com cartão está indisponível no momento. Use Pix ou boleto.',
      503
    );
  }
  const fatura = await deps.porta.criarFatura({
    tenant_id: p.tenant.id,
    plan_name: p.plano.name,
    amount: p.valor,
    status: 'pendente',
    due_date: p.vencimento,
    gateway: 'pagarme',
    forma: 'cartao',
    kind: p.kind,
    target_plan_id: p.plano.id,
    ...(p.targetAddonId ? { target_addon_id: p.targetAddonId } : {}),
    ...(p.campanhaId ? { campaign_id: p.campanhaId, discount_amount: p.desconto ?? 0 } : {}),
    ...(p.valorRecorrencia != null ? { valor_recorrencia: p.valorRecorrencia } : {}),
    gateway_payment_ids: {},
    notes: p.nota,
  });
  if (p.kind === 'troca_plano' || p.kind === 'upgrade') {
    await deps.porta.definirPlanoPendente(p.tenant.id, p.plano.name);
  }
  if (p.kind !== 'addon') {
    await substituirFaturasAbertas(deps, p.tenant, fatura.id, kindsSubstituidos(p.kind));
  }
  return {
    faturaId: fatura.id,
    gateway: 'pagarme',
    forma: 'cartao',
    dados: {
      type: 'cartao',
      gateway: 'pagarme',
      requerCartao: true,
      chavePublica: deps.chavePublicaPagarme,
    },
    tentativas: [],
  };
}

/** "Pagar agora" no cartão: sem token devolve o formulário; com token cobra no Pagar.me. */
async function pagarComCartao(
  deps: DepsCobranca,
  tenant: TenantCobranca,
  fatura: FaturaParaPagar,
  cardToken: string | null,
  hoje: Date,
  telefone?: string,
  endereco?: EnderecoCobranca
): Promise<{ gateway: GatewayId; forma: Forma; dados: DadosPagamento }> {
  const adaptador = deps.adaptadores.pagarme;
  if (!adaptador?.cobrarCartao || !deps.disponiveis.has('pagarme') || !deps.chavePublicaPagarme) {
    throw new ErroCobranca(
      'O pagamento com cartão está indisponível no momento. Use Pix ou boleto.',
      503
    );
  }
  if (!cardToken) {
    return {
      gateway: 'pagarme',
      forma: 'cartao',
      dados: {
        type: 'cartao',
        gateway: 'pagarme',
        requerCartao: true,
        chavePublica: deps.chavePublicaPagarme,
      },
    };
  }
  // Não cobra duas vezes: se já há tentativa em andamento (ou paga, aguardando o webhook), espera.
  const ids = fatura.gateway_payment_ids ?? {};
  if (Object.keys(ids).length > 0 && adaptador.situacaoCartao) {
    if ((await adaptador.situacaoCartao(ids)) === 'em_andamento') {
      throw new ErroCobranca(
        'Já existe um pagamento desta fatura em processamento. Aguarde a confirmação antes de tentar de novo.',
        409
      );
    }
  }
  const recorrente = fatura.kind === 'assinatura' || fatura.kind === 'troca_plano';
  let r: ResultadoCobranca;
  try {
    r = await adaptador.cobrarCartao(tenant, {
      modo: recorrente ? 'assinatura' : 'avulsa',
      forma: 'cartao',
      valor: Number(fatura.amount),
      descricao: recorrente
        ? `Assinatura Tauze — ${fatura.plan_name}`
        : `Tauze — ${fatura.plan_name}`,
      vencimento: hoje.toISOString().slice(0, 10),
      diaCobranca: diaDeCobranca('pagarme', hoje),
      faturaId: fatura.id,
      cardToken,
      telefone,
      endereco,
    });
  } catch (e) {
    if (e instanceof ErroCobranca) {
      throw e;
    }
    // O texto cru do gateway fica só no log e nas observações da fatura (visível ao admin do SaaS);
    // o cliente recebe uma frase em português.
    console.error('Falha ao cobrar o cartão:', motivo(e));
    await deps.porta
      .atualizarFatura(fatura.id, {
        notes: `Última tentativa de cartão não processada: ${motivo(e)}`,
        updated_at: new Date().toISOString(),
      })
      .catch(() => null);
    throw new ErroCobranca(mensagemDeRecusa(motivo(e)), 402);
  }
  await deps.porta.atualizarFatura(fatura.id, {
    gateway: 'pagarme',
    forma: 'cartao',
    gateway_payment_ids: r.paymentIds,
    payment_id: Object.values(r.paymentIds)[0] ?? null,
    updated_at: new Date().toISOString(),
  });
  // SAAS-17: a 1ª cobrança saiu com desconto; a recorrência passa ao valor cheio nos ciclos seguintes. Se o gateway
  // recusar a mudança o cartão já foi cobrado: não se desfaz, deixa o aviso na fatura para o dono acertar.
  if (
    recorrente &&
    r.subscriptionId &&
    fatura.valor_recorrencia != null &&
    Math.abs(Number(fatura.valor_recorrencia) - Number(fatura.amount)) > 0.004
  ) {
    try {
      await adaptador.atualizarValorAssinatura?.(
        r.subscriptionId,
        Number(fatura.valor_recorrencia)
      );
    } catch (e) {
      console.error('Não consegui ajustar a recorrência após a campanha:', motivo(e));
      await deps.porta
        .atualizarFatura(fatura.id, {
          notes: `ATENÇÃO: a recorrência ${r.subscriptionId} segue no valor com desconto; ajustar para ${fatura.valor_recorrencia}. ${motivo(e)}`,
        })
        .catch(() => null);
    }
  }
  if (r.customerId) {
    await deps.porta.guardarCliente(tenant.id, 'pagarme', r.customerId);
  }
  return { gateway: 'pagarme', forma: 'cartao', dados: r.dados };
}

export async function iniciarCobranca(
  deps: DepsCobranca,
  p: PedidoDeInicio
): Promise<ResultadoInicio> {
  const ordem = ordemDeGateways(p.forma, deps.roteamento, deps.disponiveis);
  if (formaDesligada(p.forma, deps.roteamento)) {
    throw new ErroCobranca(
      'Esta forma de pagamento não está disponível no momento. Escolha outra.',
      400
    );
  }
  if (ordem.length === 0) {
    throw new ErroCobranca(
      'Nenhum meio de pagamento está ativo para esta forma. Fale com o suporte da Tauze.',
      503
    );
  }

  if (p.forma === 'cartao') {
    return iniciarCartao(deps, p);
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
    ...(p.targetAddonId ? { target_addon_id: p.targetAddonId } : {}),
    ...(p.campanhaId ? { campaign_id: p.campanhaId, discount_amount: p.desconto ?? 0 } : {}),
    ...(p.valorRecorrencia != null ? { valor_recorrencia: p.valorRecorrencia } : {}),
    gateway_payment_ids: {},
    notes: p.nota,
  });

  // 2) Gateway principal e, se não der, reserva (só para cobrança nova).
  const tentativas: ResultadoInicio['tentativas'] = [];
  for (const g of ordem) {
    const adaptador = deps.adaptadores[g];
    if (!adaptador) {
      continue;
    }
    let r: ResultadoCobranca;
    try {
      r = await adaptador.criarCobranca(p.tenant, {
        modo: p.kind === 'upgrade' || p.kind === 'addon' ? 'avulsa' : 'assinatura',
        forma: p.forma,
        valor: p.valor,
        descricao:
          p.kind === 'upgrade'
            ? `Tauze — diferença do plano ${p.plano.name}`
            : p.kind === 'addon'
              ? `Tauze — módulo extra ${p.plano.name}`
              : `Assinatura Tauze — ${p.plano.name}`,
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
      if (r.customerId) {
        await deps.porta.guardarCliente(p.tenant.id, r.gateway, r.customerId);
      }
      if (p.kind === 'troca_plano' || p.kind === 'upgrade') {
        await deps.porta.definirPlanoPendente(p.tenant.id, p.plano.name);
      }
      // SAAS-17: a assinatura nasce com o valor da 1ª cobrança (com desconto); os ciclos seguintes voltam ao cheio.
      if (
        r.subscriptionId &&
        p.valorRecorrencia != null &&
        Math.abs(p.valorRecorrencia - p.valor) > 0.004
      ) {
        if (!adaptador.atualizarValorAssinatura) {
          throw new Error('Este gateway não ajusta o valor da recorrência.');
        }
        await adaptador.atualizarValorAssinatura(r.subscriptionId, p.valorRecorrencia, {
          cobrancasPendentes: false,
        });
      }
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

    // 3) Faturas abertas anteriores deixam de valer.
    // Add-on não substitui nada: cada módulo extra tem a sua fatura e as outras cobranças seguem valendo.
    if (p.kind !== 'addon') {
      await substituirFaturasAbertas(deps, p.tenant, fatura.id, kindsSubstituidos(p.kind));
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
  /** SAAS-17: o que a recorrência deve cobrar depois desta fatura (NULL = o mesmo valor). */
  valor_recorrencia?: number | null;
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
  hoje: Date,
  cardToken: string | null = null,
  telefone?: string,
  endereco?: EnderecoCobranca
): Promise<{ gateway: GatewayId; forma: Forma; dados: DadosPagamento }> {
  if (fatura.status !== 'pendente' && fatura.status !== 'atrasado') {
    throw new ErroCobranca('Esta fatura não está em aberto.', 409);
  }
  const ids = fatura.gateway_payment_ids ?? {};
  // Cartão é sempre dentro do sistema (formulário + token), nunca uma página externa.
  if (
    fatura.forma === 'cartao' ||
    (!fatura.forma && Object.keys(ids).length === 0 && formaEscolhida === 'cartao')
  ) {
    return pagarComCartao(deps, tenant, fatura, cardToken, hoje, telefone, endereco);
  }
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
    if (!adaptador) {
      throw new ErroCobranca('O meio de pagamento desta fatura está indisponível no momento.', 503);
    }
    const forma = formaDaFatura ?? formaEscolhida ?? 'pix';
    const dados = await adaptador.consultarCobranca(ids, forma);
    if (!dados) {
      throw new ErroCobranca('Não encontrei a cobrança desta fatura no gateway.', 404);
    }
    return { gateway: gatewayDaFatura, forma, dados };
  }

  // Fatura sem cobrança no gateway (lançada à mão): gera avulsa, na mesma fatura.
  const forma = formaEscolhida ?? 'pix';
  const ordem = ordemDeGateways(forma, deps.roteamento, deps.disponiveis);
  if (formaDesligada(forma, deps.roteamento)) {
    throw new ErroCobranca(
      'Esta forma de pagamento não está disponível no momento. Escolha outra.',
      400
    );
  }
  if (ordem.length === 0) {
    throw new ErroCobranca('Nenhum meio de pagamento está ativo para esta forma.', 503);
  }
  const erros: string[] = [];
  for (const g of ordem) {
    const adaptador = deps.adaptadores[g];
    if (!adaptador) {
      continue;
    }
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
      if (r.customerId) {
        await deps.porta.guardarCliente(tenant.id, r.gateway, r.customerId);
      }
      return { gateway: r.gateway, forma: r.forma, dados: r.dados };
    }
  }
  throw new ErroCobranca(
    `Não foi possível gerar a cobrança agora. Tente de novo em alguns minutos. (${erros[0] ?? ''})`,
    502
  );
}
