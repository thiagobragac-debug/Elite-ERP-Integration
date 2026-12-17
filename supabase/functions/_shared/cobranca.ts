// PCT-01 · regras puras da cobrança da assinatura (sem rede, sem banco, sem Deno).
// Usado pelas Edge Functions e testado em src/utils/cobrancaGateway.test.ts.
// Sem imports de propósito: o arquivo roda igual no Deno e no Vitest.

export type Forma = 'pix' | 'boleto' | 'cartao';
export type GatewayId = 'asaas' | 'pagarme';
export type TipoEvento = 'pago' | 'atrasado' | 'estornado' | 'assinatura_cancelada';

export const FORMAS: Forma[] = ['pix', 'boleto', 'cartao'];

export interface Roteamento {
  principal: Record<Forma, GatewayId>;
  reserva: Record<Forma, GatewayId | null>;
  /** Meios que o dono desligou no painel: não são oferecidos nem aceitos (PCT-02). Ausente = todos ligados. */
  desligadas?: Forma[];
}

/** Padrão da decisão D-01: Pix e boleto → Asaas (reserva Pagar.me); cartão recorrente → Pagar.me (reserva Asaas). */
export const ROTEAMENTO_PADRAO: Roteamento = {
  principal: { pix: 'asaas', boleto: 'asaas', cartao: 'pagarme' },
  reserva: { pix: 'pagarme', boleto: 'pagarme', cartao: 'asaas' },
};

/** "Pagar.me", "pagar.me", "pagarme" → 'pagarme'. Stripe (legado) e qualquer outro valor → null. */
export function normalizarGateway(valor: unknown): GatewayId | null {
  const v = String(valor ?? '')
    .trim()
    .toLowerCase()
    .replace(/[^a-z]/g, '');
  if (v === 'asaas') {
    return 'asaas';
  }
  if (v === 'pagarme') {
    return 'pagarme';
  }
  return null;
}

export function normalizarForma(valor: unknown): Forma | null {
  const v = String(valor ?? '')
    .trim()
    .toLowerCase();
  if (v === 'pix') {
    return 'pix';
  }
  if (v === 'boleto') {
    return 'boleto';
  }
  if (v === 'cartao' || v === 'cartão' || v === 'card' || v === 'credit_card') {
    return 'cartao';
  }
  return null;
}

/** Monta o roteamento a partir da linha de saas_payment_settings; valor ausente ou Stripe cai no padrão. */
/** Coluna de saas_payment_settings que liga/desliga cada meio de pagamento. */
const COLUNA_LIGADA: Record<Forma, string> = {
  pix: 'pix_enabled',
  boleto: 'boleto_enabled',
  cartao: 'card_enabled',
};

/** O dono desligou este meio no painel? */
export function formaDesligada(forma: Forma, cfg: Roteamento): boolean {
  return cfg.desligadas?.includes(forma) ?? false;
}

export function roteamentoDeConfiguracao(
  linha: Record<string, unknown> | null | undefined
): Roteamento {
  const cfg: Roteamento = {
    principal: { ...ROTEAMENTO_PADRAO.principal },
    reserva: { ...ROTEAMENTO_PADRAO.reserva },
  };
  if (!linha) {
    return cfg;
  }
  const colunas: Record<Forma, [string, string]> = {
    cartao: ['default_card_gateway', 'reserve_card_gateway'],
    pix: ['default_pix_gateway', 'reserve_pix_gateway'],
    boleto: ['default_boleto_gateway', 'reserve_boleto_gateway'],
  };
  for (const forma of FORMAS) {
    const [colPrincipal, colReserva] = colunas[forma];
    const p = normalizarGateway(linha[colPrincipal]);
    if (p) {
      cfg.principal[forma] = p;
    }
    if (linha[COLUNA_LIGADA[forma]] === false) {
      cfg.desligadas = [...(cfg.desligadas ?? []), forma];
    }
    const reservaBruta = linha[colReserva];
    if (reservaBruta === null || reservaBruta === '' || reservaBruta === 'none') {
      cfg.reserva[forma] = null;
    } else {
      const r = normalizarGateway(reservaBruta);
      if (r) {
        cfg.reserva[forma] = r;
      }
    }
  }
  return cfg;
}

/**
 * Ordem de tentativa para uma cobrança NOVA: principal e, se não der, reserva.
 * Só entram gateways disponíveis (ligados no painel e com chave configurada). Sem duplicar.
 * A reserva nunca troca o gateway de uma assinatura que já existe — vale só para cobrança nova.
 */
export function ordemDeGateways(
  forma: Forma,
  cfg: Roteamento,
  disponiveis: ReadonlySet<GatewayId>
): GatewayId[] {
  const ordem: GatewayId[] = [];
  if (formaDesligada(forma, cfg)) {
    return ordem;
  }
  for (const g of [cfg.principal[forma], cfg.reserva[forma]]) {
    // Só gateways que cobram essa forma DENTRO do sistema (sem mandar o cliente para outro site).
    if (g && FORMAS_NO_SITE[g].includes(forma) && disponiveis.has(g) && !ordem.includes(g)) {
      ordem.push(g);
    }
  }
  return ordem;
}

/**
 * Regra do dono: ninguém sai do site para pagar. Asaas devolve Pix/boleto para mostrarmos na tela;
 * o cartão é digitado num formulário nosso e tokenizado direto no Pagar.me (o número não passa pelo servidor).
 */
export const FORMAS_NO_SITE: Record<GatewayId, Forma[]> = {
  asaas: ['pix', 'boleto'],
  pagarme: ['cartao'],
};

/** Pagar.me não aceita dia de cobrança acima de 28. */
export const DIA_MAXIMO_PAGARME = 28;

export function diaDeCobranca(gateway: GatewayId, data: Date): number {
  const dia = data.getUTCDate();
  return gateway === 'pagarme' ? Math.min(dia, DIA_MAXIMO_PAGARME) : dia;
}

/** Vencimento da 1ª cobrança: hoje + 3 dias (data de calendário, formato AAAA-MM-DD). */
export function vencimentoPadrao(hoje: Date, dias = 3): string {
  const d = new Date(Date.UTC(hoje.getUTCFullYear(), hoje.getUTCMonth(), hoje.getUTCDate() + dias));
  return d.toISOString().slice(0, 10);
}

/** Arredonda para centavos e devolve inteiro (Pagar.me trabalha em centavos). */
export function emCentavos(valor: number): number {
  return Math.round((valor + Number.EPSILON) * 100);
}

// ─── Plano elegível para cobrança ───────────────────────────────────────────────

export interface PlanoCobravel {
  id: string;
  name: string;
  price: number | string | null;
  is_public?: boolean | null;
}

/** SAAS-01: plano não público ou sem preço só pode ser aplicado por SAAS_ADMIN. */
export function planoPodeSerContratado(plano: PlanoCobravel, ehSaasAdmin: boolean): boolean {
  if (ehSaasAdmin) {
    return true;
  }
  return plano.is_public !== false && Number(plano.price ?? 0) > 0;
}

// ─── Assinatura de webhook ──────────────────────────────────────────────────────

/** Comparação em tempo constante (não vaza onde o texto difere). */
/**
 * A chave guardada nos segredos combina com o ambiente escolhido na tela? Evita cobrar na conta REAL com a tela em
 * "Sandbox" (achado na validação ao vivo: um link de teste nasceu na conta de produção do Pagar.me).
 *  • Pagar.me: chave de teste começa com `sk_test_`; a de produção é `sk_…` sem `test`.
 *  • Asaas: chave de sandbox contém `_hmlg_`; a de produção contém `_prod_`.
 * Ambiente desconhecido → recusa (falha fechada).
 */
export function chaveCombinaComAmbiente(
  gateway: GatewayId,
  ambiente: string | null | undefined,
  chave: string
): boolean {
  const teste = ambiente === 'test' || ambiente === 'sandbox';
  const producao = ambiente === 'production';
  if (!chave || (!teste && !producao)) {
    return false;
  }
  if (gateway === 'pagarme') {
    // Vale para a chave secreta (sk_) e para a pública (pk_).
    const ehTeste = /^(sk|pk)_test_/.test(chave);
    return teste ? ehTeste : /^(sk|pk)_/.test(chave) && !ehTeste;
  }
  const ehSandbox = chave.includes('_hmlg_');
  const ehProd = chave.includes('_prod_');
  return teste ? ehSandbox : ehProd;
}

export function igualEmTempoConstante(a: string, b: string): boolean {
  const ea = new TextEncoder().encode(a);
  const eb = new TextEncoder().encode(b);
  let diff = ea.length ^ eb.length;
  const n = Math.max(ea.length, eb.length);
  for (let i = 0; i < n; i++) {
    diff |= (ea[i] ?? 0) ^ (eb[i] ?? 0);
  }
  return diff === 0;
}

/** Asaas: o token que cadastramos no webhook volta no header `asaas-access-token`. */
export function tokenAsaasValido(
  recebido: string | null | undefined,
  esperado: string | null | undefined
): boolean {
  if (!recebido || !esperado) {
    return false;
  }
  return igualEmTempoConstante(recebido, esperado);
}

const para_hex = (buf: ArrayBuffer) =>
  Array.from(new Uint8Array(buf))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');

export async function hmacHex(
  corpo: string,
  segredo: string,
  algoritmo: 'SHA-1' | 'SHA-256'
): Promise<string> {
  const enc = new TextEncoder();
  const chave = await crypto.subtle.importKey(
    'raw',
    enc.encode(segredo),
    { name: 'HMAC', hash: algoritmo },
    false,
    ['sign']
  );
  return para_hex(await crypto.subtle.sign('HMAC', chave, enc.encode(corpo)));
}

/**
 * Pagar.me: header `X-Hub-Signature` = `sha1=<hex>` (HMAC do CORPO BRUTO com o segredo do webhook).
 * Também aceita `sha256=<hex>` caso a conta use esse algoritmo. Sem segredo ou sem header → inválido.
 */
export async function assinaturaPagarmeValida(
  corpo: string,
  header: string | null | undefined,
  segredo: string | null | undefined
): Promise<boolean> {
  if (!header || !segredo) {
    return false;
  }
  const m = /^(sha1|sha256)=([0-9a-fA-F]+)$/.exec(header.trim());
  if (!m) {
    return false;
  }
  const esperado = await hmacHex(
    corpo,
    segredo,
    m[1].toLowerCase() === 'sha1' ? 'SHA-1' : 'SHA-256'
  );
  return igualEmTempoConstante(esperado, m[2].toLowerCase());
}

// ─── Normalização de eventos dos gateways ───────────────────────────────────────

export interface EventoNormalizado {
  gateway: GatewayId | 'stripe';
  eventId: string;
  tipo: TipoEvento;
  paymentIds: string[];
  subscriptionId: string | null;
  customerId: string | null;
  referencia: string | null;
  documento: string | null;
  valor: number | null;
}

type Obj = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any

const texto = (v: unknown): string | null => (typeof v === 'string' && v.trim() !== '' ? v : null);
const unicos = (ids: Array<string | null | undefined>): string[] => [
  ...new Set(ids.filter((x): x is string => typeof x === 'string' && x !== '')),
];

/** Asaas: `id` do evento (evt_…) é a chave de idempotência; sem ele usa evento+pagamento+status. */
export function normalizarEventoAsaas(p: Obj): EventoNormalizado | null {
  const evento = texto(p?.event);
  if (!evento) {
    return null;
  }
  let tipo: TipoEvento | null = null;
  if (evento === 'PAYMENT_RECEIVED' || evento === 'PAYMENT_CONFIRMED') {
    tipo = 'pago';
  } else if (evento === 'PAYMENT_OVERDUE') {
    tipo = 'atrasado';
  } else if (evento === 'PAYMENT_REFUNDED') {
    tipo = 'estornado';
  } else if (evento === 'SUBSCRIPTION_DELETED' || evento === 'SUBSCRIPTION_INACTIVATED') {
    tipo = 'assinatura_cancelada';
  }
  if (!tipo) {
    return null;
  }

  const pagamento: Obj = p.payment ?? {};
  const assinatura: Obj = p.subscription ?? {};
  const paymentId = texto(pagamento.id);
  const subscriptionId = texto(pagamento.subscription) ?? texto(assinatura.id);
  const eventId =
    texto(p.id) ??
    `${evento}:${paymentId ?? subscriptionId ?? 'sem-id'}:${texto(pagamento.status) ?? ''}`;
  return {
    gateway: 'asaas',
    eventId,
    tipo,
    paymentIds: unicos([paymentId]),
    subscriptionId,
    customerId: texto(pagamento.customer) ?? texto(assinatura.customer),
    referencia: texto(pagamento.externalReference),
    documento: null,
    valor: typeof pagamento.value === 'number' ? pagamento.value : null,
  };
}

/** Pagar.me v5: `{ id: 'hook_…', type: 'order.paid' | 'charge.paid' | 'invoice.paid' …, data: {...} }`. Valores em centavos. */
export function normalizarEventoPagarme(p: Obj): EventoNormalizado | null {
  const tipoBruto = texto(p?.type);
  const data: Obj = p?.data ?? {};
  if (!tipoBruto) {
    return null;
  }
  let tipo: TipoEvento | null = null;
  if (['order.paid', 'charge.paid', 'invoice.paid'].includes(tipoBruto)) {
    tipo = 'pago';
  } else if (
    ['charge.payment_failed', 'charge.overdue', 'invoice.payment_failed'].includes(tipoBruto)
  ) {
    tipo = 'atrasado';
  } else if (tipoBruto === 'charge.refunded') {
    // charge.partial_canceled (estorno parcial) fica de fora de propósito: devolver parte do valor não desfaz o upgrade.
    tipo = 'estornado';
  } else if (tipoBruto === 'subscription.canceled') {
    tipo = 'assinatura_cancelada';
  }
  if (!tipo) {
    return null;
  }

  const cobrancas: Obj[] = Array.isArray(data.charges) ? data.charges : [];
  const ehAssinatura = tipoBruto.startsWith('subscription.');
  const paymentIds = unicos([
    ehAssinatura ? null : texto(data.id),
    texto(data.order?.id),
    texto(data.invoice?.id),
    texto(data.charge?.id),
    texto(data.checkout?.id),
    texto(data.payment_link?.id),
    ...cobrancas.map((c) => texto(c.id)),
  ]);
  const subscriptionId = ehAssinatura
    ? texto(data.id)
    : (texto(data.subscription?.id) ?? texto(data.subscription_id));
  const cliente: Obj = data.customer ?? cobrancas[0]?.customer ?? {};
  const centavos = data.amount ?? data.paid_amount ?? cobrancas[0]?.amount;
  const eventId = texto(p.id) ?? `${tipoBruto}:${paymentIds[0] ?? subscriptionId ?? 'sem-id'}`;
  return {
    gateway: 'pagarme',
    eventId,
    tipo,
    paymentIds,
    subscriptionId,
    customerId: texto(cliente.id),
    referencia: texto(data.metadata?.invoice_id) ?? texto(data.code),
    documento: texto(cliente.document),
    valor: typeof centavos === 'number' ? centavos / 100 : null,
  };
}

/** Stripe (legado — fora da tela, mas ainda recebe eventos de assinaturas antigas). */
export function normalizarEventoStripe(p: Obj): EventoNormalizado | null {
  const tipoBruto = texto(p?.type);
  const obj: Obj = p?.data?.object ?? {};
  if (!tipoBruto) {
    return null;
  }
  let tipo: TipoEvento | null = null;
  if (
    ['invoice.paid', 'invoice.payment_succeeded', 'payment_intent.succeeded'].includes(tipoBruto)
  ) {
    tipo = 'pago';
  } else if (tipoBruto === 'invoice.payment_failed') {
    tipo = 'atrasado';
  } else if (tipoBruto === 'charge.refunded') {
    tipo = 'estornado';
  } else if (tipoBruto === 'customer.subscription.deleted') {
    tipo = 'assinatura_cancelada';
  }
  if (!tipo) {
    return null;
  }
  const ehSub = tipoBruto === 'customer.subscription.deleted';
  return {
    gateway: 'stripe',
    eventId: texto(p.id) ?? `${tipoBruto}:${texto(obj.id) ?? 'sem-id'}`,
    tipo,
    paymentIds: unicos([texto(obj.payment_intent), ehSub ? null : texto(obj.id)]),
    subscriptionId: ehSub ? texto(obj.id) : texto(obj.subscription),
    customerId: texto(obj.customer),
    referencia: null,
    documento: null,
    valor:
      typeof (obj.amount_paid ?? obj.amount_received) === 'number'
        ? (obj.amount_paid ?? obj.amount_received) / 100
        : null,
  };
}

/**
 * Traduz o motivo cru do gateway/emissor (inglês, técnico) para uma frase que o cliente entende.
 * O texto original NUNCA vai para a tela: quem chama deve registrá-lo no log.
 */
export function mensagemDeRecusa(bruto: unknown): string {
  const t = String(bruto ?? '').toLowerCase();
  if (/billing|address|endere[cç]o/.test(t)) {
    return 'Informe o endereço de cobrança do cartão (CEP e número).';
  }
  if (/phone|telefone|celular/.test(t)) {
    return 'Informe o celular com DDD para concluir o pagamento.';
  }
  if (/cpf|cnpj|document/.test(t)) {
    return 'O CPF/CNPJ da fazenda parece inválido. Atualize o cadastro e tente de novo.';
  }
  if (/e-?mail/.test(t)) {
    return 'O e-mail da fazenda parece inválido. Atualize o cadastro e tente de novo.';
  }
  if (/insufficient|saldo|limite|limit exceeded|exceeds/.test(t)) {
    return 'Cartão sem limite disponível. Use outro cartão ou pague por Pix ou boleto.';
  }
  if (/expired|expir|vencid|validade|exp_(month|year)/.test(t)) {
    return 'Cartão vencido. Confira a validade ou use outro cartão.';
  }
  if (/cvv|cvc|security code|código de segurança/.test(t)) {
    return 'Código de segurança inválido. Confira o CVV no verso do cartão.';
  }
  if (/invalid.*card|card.*invalid|card number|card_number|número do cart/.test(t)) {
    return 'Número do cartão inválido. Confira os dados e tente de novo.';
  }
  if (
    /not authorized|nao autorizad|não autorizad|declin|recus|refus|denied|honor|restrict|blocked|stolen|lost|fraud/.test(
      t
    )
  ) {
    return 'O banco do cartão não autorizou o pagamento. Use outro cartão ou fale com o seu banco.';
  }
  if (/timeout|timed out|unavailable|indispon|network|fetch|\b5\d\d\b/.test(t)) {
    return 'O processador de pagamento está instável agora. Tente de novo em instantes.';
  }
  return 'Não foi possível processar o cartão. Confira os dados ou tente outro cartão.';
}

// ─── Webhook do Pagar.me sem assinatura: confirma na API (nunca confia no corpo) ──

/**
 * O webhook do Pagar.me desta conta chega SEM cabeçalho de assinatura (achado na validação ao vivo: só
 * content-type/user-agent/headers de infraestrutura). Então o corpo recebido não prova nada. Em vez de confiar nele,
 * o receptor usa o corpo apenas como AVISO: pega o id do objeto, consulta o próprio Pagar.me com a chave secreta,
 * confere que o status real bate com o tipo do evento e monta o evento SÓ com dados vindos da API.
 * Quem forjar um corpo só consegue "avisar" sobre cobranças que realmente existem e já estão naquele status.
 */
const CONSULTA_PAGARME: Record<string, { rota: string; id: RegExp; status: string[] }> = {
  'order.paid': { rota: 'orders', id: /^or_[A-Za-z0-9]+$/, status: ['paid'] },
  'charge.paid': { rota: 'charges', id: /^ch_[A-Za-z0-9]+$/, status: ['paid'] },
  'charge.payment_failed': { rota: 'charges', id: /^ch_[A-Za-z0-9]+$/, status: ['failed'] },
  'charge.refunded': { rota: 'charges', id: /^ch_[A-Za-z0-9]+$/, status: ['canceled', 'refunded'] },
  'charge.partial_canceled': {
    rota: 'charges',
    id: /^ch_[A-Za-z0-9]+$/,
    status: ['paid', 'canceled', 'refunded'],
  },
  'invoice.paid': { rota: 'invoices', id: /^in_[A-Za-z0-9]+$/, status: ['paid'] },
  'invoice.payment_failed': { rota: 'invoices', id: /^in_[A-Za-z0-9]+$/, status: ['failed'] },
  'subscription.canceled': {
    rota: 'subscriptions',
    id: /^sub_[A-Za-z0-9]+$/,
    status: ['canceled'],
  },
};

export type ConfirmacaoPagarme =
  | { ok: true; evento: EventoNormalizado | null }
  | {
      ok: false;
      motivo:
        | 'nao_pagarme'
        | 'tipo_nao_tratado'
        | 'id_invalido'
        | 'consulta_falhou'
        | 'status_diferente';
    };

export async function confirmarEventoPagarmeNaApi(
  corpo: Obj,
  consultar: (rota: string, id: string) => Promise<Obj | null>
): Promise<ConfirmacaoPagarme> {
  const tipo = texto(corpo?.type);
  const id = texto(corpo?.data?.id);
  if (!tipo || !id) {
    return { ok: false, motivo: 'nao_pagarme' };
  }
  const regra = CONSULTA_PAGARME[tipo];
  if (!regra) {
    return { ok: false, motivo: 'tipo_nao_tratado' };
  }
  if (!regra.id.test(id)) {
    return { ok: false, motivo: 'id_invalido' };
  }
  let real: Obj | null;
  try {
    real = await consultar(regra.rota, id);
  } catch {
    return { ok: false, motivo: 'consulta_falhou' };
  }
  if (!real || texto(real.id) !== id) {
    return { ok: false, motivo: 'consulta_falhou' };
  }
  if (!regra.status.includes(String(real.status))) {
    return { ok: false, motivo: 'status_diferente' };
  }
  // Evento deterministico: o mesmo objeto/tipo nunca vira dois eventos (idempotência não depende do corpo recebido).
  const evento = normalizarEventoPagarme({ id: `${tipo}:${id}`, type: tipo, data: real });
  return { ok: true, evento };
}

/** Texto para o cliente quando o cupom digitado não vale (motivo vem de fn_saas_cupom_motivo / fn_saas_calcular_troca_plano). */
export function mensagemDoCupom(motivo: unknown): string | null {
  switch (motivo) {
    case null:
    case undefined:
    case '':
      return null;
    case 'invalido':
      return 'Cupom não encontrado. Confira o código digitado.';
    case 'encerrado':
      return 'Este cupom não está mais valendo.';
    case 'plano':
      return 'Este cupom não vale para o plano escolhido.';
    case 'ja_usado':
      return 'Sua empresa já usou este cupom.';
    case 'esgotado':
      return 'Este cupom atingiu o limite de usos.';
    case 'so_inicio':
      return 'O cupom vale só na contratação ou no início de um ciclo, não em upgrade no meio do ciclo.';
    default:
      return 'Não foi possível aplicar o cupom.';
  }
}

/** Cupom digitado pelo cliente: texto sem espaços nas pontas e até 40 caracteres; vazio = nenhum. */
export function cupomDoCorpo(valor: unknown): string {
  return typeof valor === 'string' ? valor.trim().slice(0, 40) : '';
}
