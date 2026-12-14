import { describe, expect, it, vi } from 'vitest';
import {
  assinaturaPagarmeValida,
  diaDeCobranca,
  hmacHex,
  normalizarEventoAsaas,
  normalizarEventoPagarme,
  normalizarForma,
  normalizarGateway,
  mensagemDeRecusa,
  formaDesligada,
  ordemDeGateways,
  planoPodeSerContratado,
  ROTEAMENTO_PADRAO,
  roteamentoDeConfiguracao,
  tokenAsaasValido,
  chaveCombinaComAmbiente,
  confirmarEventoPagarmeNaApi,
  vencimentoPadrao,
  type GatewayId,
} from '../../supabase/functions/_shared/cobranca.ts';
import {
  FORMAS_NO_SITE as _x,
  atualizarClienteAsaas,
  criarAdaptadorAsaas,
  criarAdaptadorPagarme,
  baseApiAsaas,
  ErroCobranca,
  iniciarCobranca,
  normalizarEndereco,
  pagarFatura,
  type Adaptador,
  type DepsCobranca,
  type PortaCobranca,
  type ResultadoCobranca,
} from '../../supabase/functions/_shared/gateways.ts';

const ambos = new Set<GatewayId>(['asaas', 'pagarme']);
const ENDERECO_TESTE = {
  cep: '01310100',
  rua: 'Avenida Paulista',
  numero: '1000',
  bairro: 'Bela Vista',
  cidade: 'São Paulo',
  uf: 'SP',
};

describe('roteamento por forma com gateway reserva (D-01)', () => {
  it('ninguém sai do site: Pix e boleto só no Asaas, cartão só no Pagar.me (a reserva não pode mandar o cliente para outra página)', () => {
    expect(ordemDeGateways('pix', ROTEAMENTO_PADRAO, ambos)).toEqual(['asaas']);
    expect(ordemDeGateways('boleto', ROTEAMENTO_PADRAO, ambos)).toEqual(['asaas']);
    expect(ordemDeGateways('cartao', ROTEAMENTO_PADRAO, ambos)).toEqual(['pagarme']);
  });

  it('gateway desligado ou sem chave sai da fila; a reserva assume', () => {
    expect(ordemDeGateways('cartao', ROTEAMENTO_PADRAO, new Set<GatewayId>(['asaas']))).toEqual([]);
    expect(ordemDeGateways('pix', ROTEAMENTO_PADRAO, new Set<GatewayId>(['pagarme']))).toEqual([]);
    expect(ordemDeGateways('cartao', ROTEAMENTO_PADRAO, new Set<GatewayId>(['pagarme']))).toEqual([
      'pagarme',
    ]);
    expect(ordemDeGateways('pix', ROTEAMENTO_PADRAO, new Set<GatewayId>())).toEqual([]);
  });

  it('principal igual à reserva não duplica', () => {
    const cfg = roteamentoDeConfiguracao({
      default_pix_gateway: 'asaas',
      reserve_pix_gateway: 'asaas',
    });
    expect(ordemDeGateways('pix', cfg, ambos)).toEqual(['asaas']);
  });

  it('lê as colunas do painel; Stripe (legado) cai no padrão e "sem reserva" é respeitado', () => {
    const cfg = roteamentoDeConfiguracao({
      default_card_gateway: 'stripe',
      default_pix_gateway: 'pagarme',
      reserve_pix_gateway: null,
      default_boleto_gateway: 'Pagar.me',
    });
    expect(cfg.principal.cartao).toBe('pagarme'); // Stripe ignorado → padrão
    expect(cfg.principal.pix).toBe('pagarme');
    expect(cfg.reserva.pix).toBeNull();
    expect(cfg.principal.boleto).toBe('pagarme');
    expect(ordemDeGateways('pix', cfg, ambos)).toEqual([]); // Pix no Pagar.me levaria para outra página
  });

  it('normaliza nomes de gateway e forma', () => {
    expect(normalizarGateway('Pagar.me')).toBe('pagarme');
    expect(normalizarGateway('stripe')).toBeNull();
    expect(normalizarForma('cartão')).toBe('cartao');
    expect(normalizarForma('credit_card')).toBe('cartao');
    expect(normalizarForma('dinheiro')).toBeNull();
  });
});

describe('meios de pagamento ligados e desligados pelo dono (PCT-02)', () => {
  it('a configuração lê as chaves pix_enabled, boleto_enabled e card_enabled; ausente = ligado', () => {
    expect(roteamentoDeConfiguracao({}).desligadas).toBeUndefined();
    expect(roteamentoDeConfiguracao(null).desligadas).toBeUndefined();
    const cfg = roteamentoDeConfiguracao({
      pix_enabled: true,
      boleto_enabled: false,
      card_enabled: false,
    });
    expect(cfg.desligadas).toEqual(['boleto', 'cartao']);
    expect(formaDesligada('boleto', cfg)).toBe(true);
    expect(formaDesligada('pix', cfg)).toBe(false);
  });

  it('um meio desligado não tem gateway na ordem; os outros seguem normais', () => {
    const cfg = roteamentoDeConfiguracao({ boleto_enabled: false });
    expect(ordemDeGateways('boleto', cfg, ambos)).toEqual([]);
    expect(ordemDeGateways('pix', cfg, ambos)).toEqual(['asaas']);
    expect(ordemDeGateways('cartao', cfg, ambos)).toEqual(['pagarme']);
  });

  it('iniciarCobranca recusa o meio desligado com aviso claro e sem criar fatura nem chamar o gateway', async () => {
    const criar = vi.fn(async () => resultado('asaas'));
    const asaas = adaptadorFalso('asaas', criar as any);
    const { deps, faturas } = ambienteFalso({ asaas });
    deps.roteamento = roteamentoDeConfiguracao({ pix_enabled: false });
    await expect(iniciarCobranca(deps, pedido())).rejects.toThrow(/não está disponível/);
    expect(faturas.size).toBe(0);
    expect(criar).not.toHaveBeenCalled();
  });
});

describe('dia de cobrança do Pagar.me nunca acima de 28', () => {
  it.each([29, 30, 31])('dia %i vira 28 no Pagar.me e continua no Asaas', (dia) => {
    const d = new Date(Date.UTC(2026, 0, dia));
    expect(diaDeCobranca('pagarme', d)).toBe(28);
    expect(diaDeCobranca('asaas', d)).toBe(dia);
  });
  it('dias até 28 não mudam', () => {
    expect(diaDeCobranca('pagarme', new Date(Date.UTC(2026, 5, 15)))).toBe(15);
    expect(diaDeCobranca('pagarme', new Date(Date.UTC(2026, 5, 28)))).toBe(28);
  });
  it('a assinatura de cartão no Pagar.me leva billing_day ≤ 28 mesmo se pedirem 31', async () => {
    const f = vi.fn(async (url: any, init: any) => {
      const u = String(url);
      if (u.endsWith('/subscriptions') && init.method === 'POST') {
        return json({ id: 'sub_9', status: 'active', customer: { id: 'cus_9' } });
      }
      return json({ id: 'sub_9', status: 'active' });
    });
    const a = criarAdaptadorPagarme(cfg, f as any);
    await a.cobrarCartao!(
      { id: 't1', nome: 'Fazenda ZZ01', documento: '123.456.789-09' },
      {
        modo: 'assinatura',
        forma: 'cartao',
        valor: 197,
        descricao: 'x',
        vencimento: '2026-12-31',
        diaCobranca: 31,
        faturaId: 'f1',
        cardToken: 'token_abc123XYZ',
        telefone: '11999998888',
        endereco: ENDERECO_TESTE,
      }
    );
    const corpo = JSON.parse((f.mock.calls[0] as any)[1].body);
    // billing_day só é aceito pelo Pagar.me com billing_type 'exact_day' (validado no sandbox).
    expect(corpo.billing_type).toBe('exact_day');
    expect(corpo.billing_day).toBe(28);
    // O Pagar.me exige o endereço de cobrança também na assinatura (não vem no token).
    expect(corpo.card.billing_address).toMatchObject({
      zip_code: ENDERECO_TESTE.cep,
      country: 'BR',
    });
    expect(corpo.customer.phones.mobile_phone).toEqual({
      country_code: '55',
      area_code: '11',
      number: '999998888',
    });
    expect(corpo.billing_day).toBe(28);
    expect(corpo.items[0].pricing_scheme.price).toBe(19700);
    expect(corpo.card_token).toBe('token_abc123XYZ');
    expect(corpo.customer.document).toBe('12345678909');
  });

  it('vencimento padrão é hoje + 3 dias', () => {
    expect(vencimentoPadrao(new Date(Date.UTC(2026, 11, 30)))).toBe('2027-01-02');
  });
});

describe('plano contratável (SAAS-01)', () => {
  it('recusa plano não público ou sem preço para quem não é SAAS_ADMIN', () => {
    expect(
      planoPodeSerContratado({ id: 'a', name: 'enterprise', price: 0, is_public: false }, false)
    ).toBe(false);
    expect(
      planoPodeSerContratado({ id: 'b', name: 'X', price: 100, is_public: false }, false)
    ).toBe(false);
    expect(
      planoPodeSerContratado({ id: 'c', name: 'Trial', price: 0, is_public: true }, false)
    ).toBe(false);
    expect(
      planoPodeSerContratado({ id: 'd', name: 'Cria', price: 197, is_public: true }, false)
    ).toBe(true);
  });
  it('SAAS_ADMIN pode aplicar qualquer plano', () => {
    expect(
      planoPodeSerContratado({ id: 'a', name: 'enterprise', price: 0, is_public: false }, true)
    ).toBe(true);
  });
});

describe('assinatura dos webhooks (SAAS-02/03)', () => {
  it('Asaas: token igual passa; diferente, vazio ou ausente é recusado', () => {
    expect(tokenAsaasValido('segredo-teste-zz01', 'segredo-teste-zz01')).toBe(true);
    expect(tokenAsaasValido('outro', 'segredo-teste-zz01')).toBe(false);
    expect(tokenAsaasValido('segredo-teste-zz01', '')).toBe(false);
    expect(tokenAsaasValido(null, 'segredo-teste-zz01')).toBe(false);
    expect(tokenAsaasValido('segredo-teste-zz0', 'segredo-teste-zz01')).toBe(false);
  });

  it('Pagar.me: HMAC-SHA1 do corpo bruto com o segredo passa; corpo adulterado, segredo errado ou sem header falha', async () => {
    const corpo = JSON.stringify({ id: 'hook_1', type: 'order.paid', data: { id: 'or_1' } });
    const segredo = 'segredo-de-teste';
    const assin = `sha1=${await hmacHex(corpo, segredo, 'SHA-1')}`;
    expect(await assinaturaPagarmeValida(corpo, assin, segredo)).toBe(true);
    expect(await assinaturaPagarmeValida(`${corpo} `, assin, segredo)).toBe(false);
    expect(await assinaturaPagarmeValida(corpo, assin, 'outro-segredo')).toBe(false);
    expect(await assinaturaPagarmeValida(corpo, null, segredo)).toBe(false);
    expect(await assinaturaPagarmeValida(corpo, assin, '')).toBe(false);
    expect(await assinaturaPagarmeValida(corpo, 'lixo', segredo)).toBe(false);
  });

  it('Pagar.me: aceita sha256 quando a conta usa esse algoritmo', async () => {
    const corpo = '{"a":1}';
    const assin = `sha256=${await hmacHex(corpo, 's', 'SHA-256')}`;
    expect(await assinaturaPagarmeValida(corpo, assin, 's')).toBe(true);
  });
});

describe('eventos normalizados (idempotência e tipos)', () => {
  it('Asaas: PAYMENT_RECEIVED/CONFIRMED → pago, com o id do evento como chave de idempotência', () => {
    const e = normalizarEventoAsaas({
      id: 'evt_abc',
      event: 'PAYMENT_RECEIVED',
      payment: {
        id: 'pay_1',
        customer: 'cus_1',
        subscription: 'sub_1',
        value: 197,
        externalReference: 'fat-1',
      },
    })!;
    expect(e).toMatchObject({
      gateway: 'asaas',
      eventId: 'evt_abc',
      tipo: 'pago',
      paymentIds: ['pay_1'],
      subscriptionId: 'sub_1',
      customerId: 'cus_1',
      referencia: 'fat-1',
      valor: 197,
    });
    expect(
      normalizarEventoAsaas({ event: 'PAYMENT_CONFIRMED', payment: { id: 'pay_1' } })!.tipo
    ).toBe('pago');
  });

  it('Asaas: sem id de evento, o mesmo evento gera a mesma chave (reenvio não duplica)', () => {
    const a = normalizarEventoAsaas({
      event: 'PAYMENT_RECEIVED',
      payment: { id: 'pay_9', status: 'RECEIVED' },
    })!;
    const b = normalizarEventoAsaas({
      event: 'PAYMENT_RECEIVED',
      payment: { id: 'pay_9', status: 'RECEIVED' },
    })!;
    expect(a.eventId).toBe(b.eventId);
  });

  it('Asaas: atraso, estorno e assinatura removida; eventos irrelevantes são ignorados', () => {
    expect(normalizarEventoAsaas({ event: 'PAYMENT_OVERDUE', payment: { id: 'p' } })!.tipo).toBe(
      'atrasado'
    );
    expect(normalizarEventoAsaas({ event: 'PAYMENT_REFUNDED', payment: { id: 'p' } })!.tipo).toBe(
      'estornado'
    );
    const c = normalizarEventoAsaas({
      id: 'e',
      event: 'SUBSCRIPTION_DELETED',
      subscription: { id: 'sub_1', customer: 'cus_1' },
    })!;
    expect(c).toMatchObject({
      tipo: 'assinatura_cancelada',
      subscriptionId: 'sub_1',
      customerId: 'cus_1',
    });
    expect(normalizarEventoAsaas({ event: 'PAYMENT_CREATED', payment: { id: 'p' } })).toBeNull();
  });

  it('Pagar.me: order.paid em centavos, com ordem, cobrança, cliente e documento', () => {
    const e = normalizarEventoPagarme({
      id: 'hook_1',
      type: 'order.paid',
      data: {
        id: 'or_1',
        amount: 19700,
        customer: { id: 'cus_pm', document: '12345678909' },
        charges: [{ id: 'ch_1' }],
      },
    })!;
    expect(e).toMatchObject({
      gateway: 'pagarme',
      eventId: 'hook_1',
      tipo: 'pago',
      valor: 197,
      customerId: 'cus_pm',
      documento: '12345678909',
    });
    expect(e.paymentIds).toEqual(['or_1', 'ch_1']);
  });

  it('Pagar.me: fatura de assinatura (invoice.paid) devolve o id da assinatura; falha, estorno e cancelamento mapeados', () => {
    const e = normalizarEventoPagarme({
      id: 'h',
      type: 'invoice.paid',
      data: { id: 'in_1', subscription: { id: 'sub_pm' }, amount: 39700 },
    })!;
    expect(e).toMatchObject({
      tipo: 'pago',
      subscriptionId: 'sub_pm',
      paymentIds: ['in_1'],
      valor: 397,
    });
    expect(
      normalizarEventoPagarme({ id: 'h2', type: 'charge.payment_failed', data: { id: 'ch' } })!.tipo
    ).toBe('atrasado');
    expect(
      normalizarEventoPagarme({ id: 'h3', type: 'charge.refunded', data: { id: 'ch' } })!.tipo
    ).toBe('estornado');
    // estorno parcial não desfaz o upgrade nem o módulo: o evento é ignorado
    expect(
      normalizarEventoPagarme({ id: 'h3p', type: 'charge.partial_canceled', data: { id: 'ch' } })
    ).toBeNull();
    expect(
      normalizarEventoPagarme({ id: 'h4', type: 'subscription.canceled', data: { id: 'sub_pm' } })
    ).toMatchObject({
      tipo: 'assinatura_cancelada',
      subscriptionId: 'sub_pm',
      paymentIds: [],
    });
    expect(normalizarEventoPagarme({ id: 'h5', type: 'order.created', data: {} })).toBeNull();
  });
});

// ─── Orquestração com portas falsas ─────────────────────────────────────────────

function ambienteFalso(
  adaptadores: Partial<Record<GatewayId, Adaptador>>,
  disponiveis = ambos,
  chavePublicaPagarme?: string
) {
  const faturas = new Map<string, Record<string, any>>();
  const chamadas = {
    plano: [] as Array<string | null>,
    clientes: [] as any[],
    canceladas: [] as string[],
  };
  let seq = 0;
  const porta: PortaCobranca = {
    async criarFatura(f) {
      const id = `fat-${++seq}`;
      faturas.set(id, { id, ...f });
      return { id };
    },
    async atualizarFatura(id, patch) {
      faturas.set(id, { ...faturas.get(id)!, ...patch });
    },
    async definirPlanoPendente(_t, plano) {
      chamadas.plano.push(plano);
    },
    async guardarCliente(t, g, c) {
      chamadas.clientes.push([t, g, c]);
    },
    async faturasAbertas(_t, _k, exceto) {
      return [...faturas.values()].filter(
        (f) =>
          f.id !== exceto &&
          ['pendente', 'atrasado'].includes(f.status) &&
          ['troca_plano', 'assinatura'].includes(f.kind)
      ) as any;
    },
  };
  const deps: DepsCobranca = {
    porta,
    adaptadores,
    roteamento: ROTEAMENTO_PADRAO,
    disponiveis,
    chavePublicaPagarme,
  };
  return { deps, faturas, chamadas };
}

const resultado = (
  gateway: GatewayId,
  extra: Partial<ResultadoCobranca> = {}
): ResultadoCobranca => ({
  gateway,
  forma: 'pix',
  paymentIds: {
    [`${gateway}_payment`]: `pay_${gateway}`,
    [`${gateway}_subscription`]: `sub_${gateway}`,
  },
  customerId: `cus_${gateway}`,
  subscriptionId: `sub_${gateway}`,
  dados: { type: 'pix', gateway, pixCode: '000201...' },
  ...extra,
});

const adaptadorFalso = (id: GatewayId, criar: Adaptador['criarCobranca']): Adaptador => ({
  id,
  criarCobranca: criar,
  consultarCobranca: vi.fn(async () => ({
    type: 'pix' as const,
    gateway: id,
    pixCode: 'MESMO-QR',
  })),
  cancelarAssinatura: vi.fn(async () => {}),
});

const pedido = (extra: Record<string, unknown> = {}) => ({
  tenant: { id: 't1', nome: 'ZZ01', documento: '12345678909', gateway_ids: {} },
  plano: { id: 'plano-recria', name: 'Plano Recria' },
  valor: 397,
  kind: 'troca_plano' as const,
  forma: 'pix' as const,
  hoje: new Date(Date.UTC(2026, 11, 9)),
  vencimento: '2026-12-12',
  nota: 'teste',
  ...extra,
});

describe('iniciarCobranca — a fatura nasce antes e o plano não muda (SAAS-01)', () => {
  it('sucesso: fatura pendente com target_plan_id, ids gravados na mesma fatura, plano_pendente definido', async () => {
    const asaas = adaptadorFalso('asaas', async () => resultado('asaas'));
    const { deps, faturas, chamadas } = ambienteFalso({ asaas });
    const r = await iniciarCobranca(deps, pedido());
    const f = faturas.get(r.faturaId)!;
    expect(f).toMatchObject({
      status: 'pendente',
      kind: 'troca_plano',
      target_plan_id: 'plano-recria',
      gateway: 'asaas',
      forma: 'pix',
      payment_id: 'pay_asaas',
    });
    expect(f.gateway_payment_ids).toEqual({
      asaas_payment: 'pay_asaas',
      asaas_subscription: 'sub_asaas',
    });
    expect(chamadas.plano).toEqual(['Plano Recria']);
    expect(chamadas.clientes).toEqual([['t1', 'asaas', 'cus_asaas']]);
    expect(faturas.size).toBe(1);
  });

  it('o orquestrador nunca grava tenants.plano (a porta nem tem esse método)', () => {
    const { deps } = ambienteFalso({});
    expect(Object.keys(deps.porta).sort()).toEqual([
      'atualizarFatura',
      'criarFatura',
      'definirPlanoPendente',
      'faturasAbertas',
      'guardarCliente',
    ]);
  });

  it('Pix: o Asaas falha e o Pagar.me NÃO assume (levaria o cliente para outra página); fatura cancelada', async () => {
    const asaas = adaptadorFalso('asaas', async () => {
      throw new Error('Asaas fora do ar');
    });
    const pagarmeCriar = vi.fn();
    const pagarme = adaptadorFalso('pagarme', pagarmeCriar as any);
    const { deps, faturas } = ambienteFalso({ asaas, pagarme });
    await expect(iniciarCobranca(deps, pedido())).rejects.toMatchObject({ status: 502 });
    expect(pagarmeCriar).not.toHaveBeenCalled();
    expect([...faturas.values()][0].status).toBe('cancelado');
  });

  it('todos falham → fatura cancelada com o motivo, plano_pendente não é tocado, erro claro', async () => {
    const falha =
      (n: string): Adaptador['criarCobranca'] =>
      async () => {
        throw new Error(`${n} recusou`);
      };
    const { deps, faturas, chamadas } = ambienteFalso({
      asaas: adaptadorFalso('asaas', falha('Asaas')),
    });
    await expect(iniciarCobranca(deps, pedido())).rejects.toBeInstanceOf(ErroCobranca);
    const [f] = [...faturas.values()];
    expect(f.status).toBe('cancelado');
    expect(f.notes).toContain('asaas: Asaas recusou');
    expect(chamadas.plano).toEqual([]);
  });

  it('nenhum gateway disponível → 503 e nenhuma fatura criada', async () => {
    const { deps, faturas } = ambienteFalso({}, new Set<GatewayId>());
    await expect(iniciarCobranca(deps, pedido())).rejects.toMatchObject({ status: 503 });
    expect(faturas.size).toBe(0);
  });

  it('nova cobrança cancela a fatura aberta anterior e a assinatura não paga dela (mas poupa a vigente)', async () => {
    const asaas = adaptadorFalso('asaas', async () => resultado('asaas'));
    const { deps, faturas } = ambienteFalso({ asaas });
    faturas.set('velha', {
      id: 'velha',
      status: 'pendente',
      kind: 'troca_plano',
      gateway_payment_ids: { asaas_subscription: 'sub_velha' },
    });
    faturas.set('da-vigente', {
      id: 'da-vigente',
      status: 'atrasado',
      kind: 'assinatura',
      gateway_payment_ids: { asaas_subscription: 'sub_vigente' },
    });
    await iniciarCobranca(
      deps,
      pedido({
        tenant: {
          id: 't1',
          documento: '12345678909',
          gateway_ids: { assinatura: { subscriptionId: 'sub_vigente' } },
        },
      })
    );
    expect(faturas.get('velha')!.status).toBe('cancelado');
    expect(asaas.cancelarAssinatura).toHaveBeenCalledWith('sub_velha');
    expect(asaas.cancelarAssinatura).not.toHaveBeenCalledWith('sub_vigente');
  });

  it('cartão: cria a fatura pendente, NÃO cobra e devolve o formulário com a chave pública (nada de página externa)', async () => {
    const cobrarCartao = vi.fn();
    const pagarme = { ...adaptadorFalso('pagarme', vi.fn() as any), cobrarCartao } as Adaptador;
    const { deps, faturas, chamadas } = ambienteFalso({ pagarme }, ambos, 'pk_test_abc');
    const r = await iniciarCobranca(deps, pedido({ forma: 'cartao' }));
    expect(r.dados).toMatchObject({ requerCartao: true, chavePublica: 'pk_test_abc' });
    expect(r.dados.checkoutUrl).toBeUndefined();
    expect(cobrarCartao).not.toHaveBeenCalled();
    expect(faturas.get(r.faturaId)).toMatchObject({
      status: 'pendente',
      gateway: 'pagarme',
      forma: 'cartao',
      target_plan_id: 'plano-recria',
    });
    expect(chamadas.plano).toEqual(['Plano Recria']);
  });

  it('cartão sem chave pública (ou sem Pagar.me) → 503 e nenhuma fatura', async () => {
    const pagarme = {
      ...adaptadorFalso('pagarme', vi.fn() as any),
      cobrarCartao: vi.fn(),
    } as Adaptador;
    const sem = ambienteFalso({ pagarme }, ambos, undefined);
    await expect(iniciarCobranca(sem.deps, pedido({ forma: 'cartao' }))).rejects.toMatchObject({
      status: 503,
    });
    expect(sem.faturas.size).toBe(0);
  });
});

describe('falha depois de a cobrança existir no gateway (sem assinatura órfã)', () => {
  it('banco falha ao registrar → cancela a assinatura recém-criada, NÃO tenta a reserva, fatura cancelada', async () => {
    const asaas = adaptadorFalso('asaas', async () => resultado('asaas'));
    const pagarme = adaptadorFalso('pagarme', async () => resultado('pagarme'));
    const { deps, faturas } = ambienteFalso({ asaas, pagarme });
    let chamada = 0;
    const original = deps.porta.atualizarFatura;
    deps.porta.atualizarFatura = async (id, patch) => {
      chamada += 1;
      if (chamada === 1) {
        throw new Error('banco fora');
      }
      return original(id, patch);
    };
    await expect(iniciarCobranca(deps, pedido())).rejects.toMatchObject({ status: 500 });
    expect(asaas.cancelarAssinatura).toHaveBeenCalledWith('sub_asaas');
    expect(pagarme.cancelarAssinatura).not.toHaveBeenCalled();
    expect([...faturas.values()][0].status).toBe('cancelado');
  });

  it('Asaas: se a 1ª cobrança não vem, a assinatura criada é apagada (não cobra todo mês sem fatura)', async () => {
    const f = vi.fn(async (url: any, init: any) => {
      const u = String(url);
      if (u.endsWith('/subscriptions') && init.method === 'POST') {
        return json({ id: 'sub_9' });
      }
      if (u.includes('/subscriptions/sub_9/payments')) {
        return json({ data: [] });
      }
      if (u.endsWith('/subscriptions/sub_9') && init.method === 'DELETE') {
        return json({ deleted: true });
      }
      return json({}, 404);
    });
    const a = criarAdaptadorAsaas(cfg, f as any);
    await expect(
      a.criarCobranca(
        { id: 't1', documento: '12345678909', gateway_ids: { asaas: { customerId: 'cus_9' } } },
        {
          modo: 'assinatura',
          forma: 'pix',
          valor: 1,
          descricao: 'x',
          vencimento: '2026-12-12',
          diaCobranca: 1,
          faturaId: 'f',
        }
      )
    ).rejects.toThrow('primeira cobrança');
    expect(
      f.mock.calls.some(
        (c) => String(c[0]).endsWith('/subscriptions/sub_9') && (c[1] as any).method === 'DELETE'
      )
    ).toBe(true);
  });

  it('chave x ambiente: sandbox só com chave de teste, produção só com chave live (falha fechada)', () => {
    expect(chaveCombinaComAmbiente('pagarme', 'test', 'sk_test_abc')).toBe(true);
    expect(chaveCombinaComAmbiente('pagarme', 'test', 'sk_abc')).toBe(false);
    expect(chaveCombinaComAmbiente('pagarme', 'production', 'sk_abc')).toBe(true);
    expect(chaveCombinaComAmbiente('pagarme', 'production', 'sk_test_abc')).toBe(false);
    expect(chaveCombinaComAmbiente('asaas', 'test', '$aact_hmlg_000abc')).toBe(true);
    expect(chaveCombinaComAmbiente('asaas', 'test', '$aact_prod_000abc')).toBe(false);
    expect(chaveCombinaComAmbiente('asaas', 'production', '$aact_prod_000abc')).toBe(true);
    expect(chaveCombinaComAmbiente('asaas', 'production', '$aact_hmlg_000abc')).toBe(false);
    expect(chaveCombinaComAmbiente('asaas', undefined, '$aact_hmlg_000abc')).toBe(false);
    expect(chaveCombinaComAmbiente('pagarme', 'test', '')).toBe(false);
  });

  it('Asaas: a URL base aceita host legado, host de API e URL já com /v3 (achado na validação ao vivo)', () => {
    expect(baseApiAsaas('https://sandbox.asaas.com')).toBe('https://sandbox.asaas.com/api/v3');
    expect(baseApiAsaas('https://www.asaas.com/')).toBe('https://www.asaas.com/api/v3');
    expect(baseApiAsaas('https://api-sandbox.asaas.com')).toBe('https://api-sandbox.asaas.com/v3');
    expect(baseApiAsaas('https://api.asaas.com/v3')).toBe('https://api.asaas.com/v3');
    expect(baseApiAsaas('https://api-sandbox.asaas.com/v3/')).toBe(
      'https://api-sandbox.asaas.com/v3'
    );
  });

  it('Asaas/Pagar.me: lê o CPF/CNPJ da coluna real `document` de tenants (achado na validação ao vivo)', async () => {
    const pedido = {
      modo: 'avulsa' as const,
      forma: 'pix' as const,
      valor: 10,
      descricao: 'x',
      vencimento: '2026-12-12',
      diaCobranca: 1,
      faturaId: 'f',
    };
    const corpos: any[] = [];
    const f = vi.fn(async (url: any, init: any) => {
      const u = String(url);
      if (u.endsWith('/customers') && init.method === 'POST') {
        corpos.push(JSON.parse(init.body));
        return json({ id: 'cus_1' });
      }
      if (u.endsWith('/payments') && init.method === 'POST') {
        return json({ id: 'pay_1' });
      }
      if (u.includes('/pixQrCode')) {
        return json({ payload: 'pix', encodedImage: 'img' });
      }
      return json({ id: 'pay_1' });
    });
    const a = criarAdaptadorAsaas(cfg, f as any);
    await a.criarCobranca({ id: 't1', nome: 'QA', document: '529.982.247-25' } as any, pedido);
    expect(corpos[0].cpfCnpj).toBe('52998224725');

    const g = vi.fn(async () =>
      json({ id: 'or_1', status: 'processing', charges: [{ id: 'ch_1' }] })
    );
    const p = criarAdaptadorPagarme(cfg, g as any);
    await p.cobrarCartao!({ id: 't1', nome: 'QA', document: '529.982.247-25' } as any, {
      ...pedido,
      forma: 'cartao',
      cardToken: 'token_abc123XYZ',
      telefone: '11999998888',
      endereco: ENDERECO_TESTE,
    });
    const enviado = JSON.stringify((g.mock.calls as any[])[0]?.[1]?.body ?? '');
    expect(enviado).toContain('52998224725');
  });

  it('fatura antiga (gateway smart_routing) com ids: não sobrescreve; devolve o link existente ou recusa', async () => {
    const criar = vi.fn();
    const { deps } = ambienteFalso({ asaas: adaptadorFalso('asaas', criar) });
    const antiga = {
      id: 'f1',
      tenant_id: 't1',
      amount: 397,
      status: 'pendente',
      due_date: '2026-12-12',
      gateway: 'smart_routing',
      forma: null,
      kind: 'troca_plano',
      plan_name: 'x',
      gateway_payment_ids: { asaas_pix: 'pay_x' },
      payment_link: null,
      boleto_url: null,
    };
    await expect(
      pagarFatura(deps, { id: 't1' }, antiga as any, 'pix', new Date())
    ).rejects.toMatchObject({ status: 409 });
    const r = await pagarFatura(
      deps,
      { id: 't1' },
      { ...antiga, payment_link: 'https://x/y' } as any,
      null,
      new Date()
    );
    expect(r.dados.checkoutUrl).toBe('https://x/y');
    expect(criar).not.toHaveBeenCalled();
  });
});

describe('pagarFatura — "Pagar agora" sem criar outra fatura (SAAS-07)', () => {
  const fatura = (extra: Record<string, unknown> = {}) => ({
    id: 'f1',
    tenant_id: 't1',
    amount: 397,
    status: 'pendente',
    due_date: '2026-12-12',
    gateway: 'asaas',
    forma: 'pix',
    kind: 'troca_plano',
    plan_name: 'Plano Recria',
    gateway_payment_ids: { asaas_payment: 'pay_1' },
    ...extra,
  });
  const tenant = { id: 't1', documento: '12345678909' };
  const hoje = new Date(Date.UTC(2026, 11, 9));

  it('fatura com cobrança no gateway: busca o mesmo Pix de novo, duas vezes igual, sem criar linha nem cobrança', async () => {
    const criar = vi.fn();
    const asaas = adaptadorFalso('asaas', criar);
    const { deps, faturas } = ambienteFalso({ asaas });
    const a = await pagarFatura(deps, tenant, fatura() as any, null, hoje);
    const b = await pagarFatura(deps, tenant, fatura() as any, null, hoje);
    expect(a.dados.pixCode).toBe('MESMO-QR');
    expect(b.dados).toEqual(a.dados);
    expect(criar).not.toHaveBeenCalled();
    expect(faturas.size).toBe(0);
  });

  it('fatura manual (sem ids): cria cobrança avulsa e grava na MESMA fatura', async () => {
    const criar = vi.fn(async () => resultado('asaas'));
    const asaas = adaptadorFalso('asaas', criar);
    const { deps, faturas } = ambienteFalso({ asaas });
    faturas.set('f1', { id: 'f1', status: 'pendente' });
    const r = await pagarFatura(
      deps,
      tenant,
      fatura({ gateway: 'manual', forma: null, kind: 'manual', gateway_payment_ids: null }) as any,
      'pix',
      hoje
    );
    expect(r.gateway).toBe('asaas');
    expect(criar).toHaveBeenCalledWith(
      tenant,
      expect.objectContaining({ modo: 'avulsa', faturaId: 'f1', forma: 'pix' })
    );
    expect(faturas.get('f1')).toMatchObject({ payment_id: 'pay_asaas', gateway: 'asaas' });
    expect(faturas.size).toBe(1);
  });

  it('fatura paga ou cancelada não abre pagamento', async () => {
    const { deps } = ambienteFalso({
      asaas: adaptadorFalso('asaas', async () => resultado('asaas')),
    });
    await expect(
      pagarFatura(deps, tenant, fatura({ status: 'pago' }) as any, null, hoje)
    ).rejects.toMatchObject({ status: 409 });
    await expect(
      pagarFatura(deps, tenant, fatura({ status: 'cancelado' }) as any, null, hoje)
    ).rejects.toMatchObject({ status: 409 });
  });
});

// ─── Adaptadores com fetch falso ────────────────────────────────────────────────

const cfg = {
  asaasKey: 'chave-falsa',
  asaasUrl: 'https://sandbox.asaas.com',
  pagarmeKey: 'chave-falsa',
  pagarmeUrl: 'https://api.pagar.me/core/v5',
};
const json = (obj: unknown, status = 200) => new Response(JSON.stringify(obj), { status });

describe('adaptador Asaas', () => {
  it('assinatura Pix: cria cliente, assinatura mensal e devolve QR da 1ª cobrança', async () => {
    const f = vi.fn(async (url: any, init: any) => {
      const u = String(url);
      if (u.endsWith('/customers')) {
        return json({ id: 'cus_1' });
      }
      if (u.endsWith('/subscriptions')) {
        return json({ id: 'sub_1' });
      }
      if (u.endsWith('/subscriptions/sub_1/payments')) {
        return json({ data: [{ id: 'pay_1' }] });
      }
      if (u.endsWith('/payments/pay_1/pixQrCode')) {
        return json({ payload: 'PIX-COPIA', encodedImage: 'QUJD' });
      }
      return json({ errors: [{ description: `inesperado ${init?.method} ${u}` }] }, 400);
    });
    const a = criarAdaptadorAsaas(cfg, f as any);
    const r = await a.criarCobranca(
      { id: 't1', nome: 'ZZ01', documento: '123.456.789-09', email: 'a@b.com' },
      {
        modo: 'assinatura',
        forma: 'pix',
        valor: 197,
        descricao: 'x',
        vencimento: '2026-12-12',
        diaCobranca: 9,
        faturaId: 'f1',
      }
    );
    expect(r.paymentIds).toEqual({ asaas_subscription: 'sub_1', asaas_payment: 'pay_1' });
    expect(r.dados).toMatchObject({
      pixCode: 'PIX-COPIA',
      qrCodeBase64: 'data:image/png;base64,QUJD',
    });
    const corpoSub = JSON.parse(
      (f.mock.calls.find((c) => String(c[0]).endsWith('/subscriptions'))![1] as any).body
    );
    expect(corpoSub).toMatchObject({ billingType: 'PIX', cycle: 'MONTHLY', value: 197 });
    // CPF vai só com dígitos
    const corpoCli = JSON.parse(
      (f.mock.calls.find((c) => String(c[0]).endsWith('/customers'))![1] as any).body
    );
    expect(corpoCli.cpfCnpj).toBe('12345678909');
  });

  it('cartão não é do Asaas: recusa sem chamar o gateway (nada de fatura hospedada)', async () => {
    const f = vi.fn();
    const a = criarAdaptadorAsaas(cfg, f as any);
    await expect(
      a.criarCobranca(
        { id: 't1', documento: '12345678909' },
        {
          modo: 'assinatura',
          forma: 'cartao',
          valor: 197,
          descricao: 'x',
          vencimento: '2026-12-12',
          diaCobranca: 9,
          faturaId: 'f1',
        }
      )
    ).rejects.toMatchObject({ status: 422 });
    expect(f).not.toHaveBeenCalled();
  });

  it('sem CPF/CNPJ → pede para cadastrar (422), sem chamar o gateway', async () => {
    const f = vi.fn();
    const a = criarAdaptadorAsaas(cfg, f as any);
    await expect(
      a.criarCobranca(
        { id: 't1', documento: '' },
        {
          modo: 'assinatura',
          forma: 'pix',
          valor: 1,
          descricao: 'x',
          vencimento: '2026-12-12',
          diaCobranca: 1,
          faturaId: 'f',
        }
      )
    ).rejects.toMatchObject({ status: 422 });
    expect(f).not.toHaveBeenCalled();
  });

  it('erro do gateway vira mensagem legível', async () => {
    const f = vi.fn(async () => json({ errors: [{ description: 'CPF inválido' }] }, 400));
    const a = criarAdaptadorAsaas(cfg, f as any);
    await expect(
      a.criarCobranca(
        { id: 't1', documento: '12345678909' },
        {
          modo: 'avulsa',
          forma: 'pix',
          valor: 1,
          descricao: 'x',
          vencimento: '2026-12-12',
          diaCobranca: 1,
          faturaId: 'f',
        }
      )
    ).rejects.toThrow('CPF inválido');
  });
});

describe('adaptador Pagar.me (cartão dentro do sistema)', () => {
  const tenant = { id: 't1', nome: 'ZZ01', documento: '12345678909' };
  const base = {
    modo: 'avulsa' as const,
    forma: 'cartao' as const,
    valor: 197,
    descricao: 'x',
    vencimento: '2026-12-12',
    diaCobranca: 30,
    faturaId: 'f1',
    cardToken: 'token_abc123XYZ',
    telefone: '(11) 99999-8888',
    endereco: ENDERECO_TESTE,
  };

  it('pedido avulso: só o card_token vai ao Pagar.me; nenhum dado de cartão; ids e situação voltam', async () => {
    const f = vi.fn(async () =>
      json({ id: 'or_1', status: 'paid', customer: { id: 'cus_1' }, charges: [{ id: 'ch_1' }] })
    );
    const a = criarAdaptadorPagarme(cfg, f as any);
    const r = await a.cobrarCartao!(tenant, base);
    const [url, init] = f.mock.calls[0] as any;
    expect(String(url)).toBe('https://api.pagar.me/core/v5/orders');
    expect(init.headers.Authorization).toBe(`Basic ${btoa('chave-falsa:')}`);
    expect(init.body).not.toMatch(/card_number|cvv|holder_name|exp_month/i);
    const corpo = JSON.parse(init.body);
    expect(corpo.payments[0].credit_card.card_token).toBe('token_abc123XYZ');
    expect(corpo.payments[0].credit_card.card.billing_address).toEqual({
      line_1: '1000, Avenida Paulista, Bela Vista',
      zip_code: '01310100',
      city: 'São Paulo',
      state: 'SP',
      country: 'BR',
    });
    expect(corpo.items[0].amount).toBe(19700);
    expect(corpo.metadata.invoice_id).toBe('f1');
    expect(r.paymentIds).toEqual({ pagarme_order: 'or_1', pagarme_charge: 'ch_1' });
    expect(r.customerId).toBe('cus_1');
    expect(r.dados).toMatchObject({ type: 'cartao', situacao: 'pago' });
    expect(r.dados.checkoutUrl).toBeUndefined();
  });

  it('cartão recusado: o adaptador devolve o motivo técnico; pagarFatura traduz para o cliente e guarda o original nas observações', async () => {
    const f = vi.fn(async () =>
      json({
        id: 'or_2',
        status: 'failed',
        charges: [
          {
            id: 'ch_2',
            status: 'failed',
            last_transaction: { acquirer_message: 'Saldo insuficiente' },
          },
        ],
      })
    );
    const a = criarAdaptadorPagarme(cfg, f as any);
    await expect(a.cobrarCartao!(tenant, base)).rejects.toThrow('Saldo insuficiente');

    const { deps, faturas } = ambienteFalso({ pagarme: a }, ambos, 'pk_test_abc');
    faturas.set('fat-r', { id: 'fat-r', status: 'pendente' });
    await expect(
      pagarFatura(
        deps,
        { ...tenant, gateway_ids: { pagarme: { customerId: 'cus_1' } } },
        {
          id: 'fat-r',
          tenant_id: 't1',
          amount: 10,
          status: 'pendente',
          due_date: '2026-12-12',
          gateway: 'pagarme',
          forma: 'cartao',
          kind: 'manual',
          plan_name: 'x',
          gateway_payment_ids: {},
        } as any,
        null,
        new Date(Date.UTC(2026, 11, 9)),
        'token_abc123XYZ',
        '11999998888',
        ENDERECO_TESTE
      )
    ).rejects.toMatchObject({
      status: 402,
      message: expect.stringContaining('sem limite disponível'),
    });
    expect(faturas.get('fat-r')!.notes).toContain('Saldo insuficiente');
  });

  it('assinatura: usa o cliente já guardado, billing_day ≤ 28 e cancela se o cartão falhar', async () => {
    const f = vi.fn(async (url: any, init: any) => {
      const u = String(url);
      if (u.endsWith('/subscriptions') && init.method === 'POST') {
        return json({ id: 'sub_1' });
      }
      if (init.method === 'DELETE') {
        return json({ id: 'sub_1' });
      }
      return json({ id: 'sub_1', status: 'failed' });
    });
    const a = criarAdaptadorPagarme(cfg, f as any);
    await expect(
      a.cobrarCartao!(
        { ...tenant, gateway_ids: { pagarme: { customerId: 'cus_77' } } },
        { ...base, modo: 'assinatura' }
      )
    ).rejects.toMatchObject({ status: 402 });
    const criada = JSON.parse((f.mock.calls[0] as any)[1].body);
    expect(criada.customer_id).toBe('cus_77');
    expect(criada.customer).toBeUndefined();
    expect(criada.billing_day).toBe(28);
    expect(f.mock.calls.some((c: any) => c[1].method === 'DELETE')).toBe(true);
  });

  it('sem token ou sem CPF/CNPJ não chama o gateway', async () => {
    const f = vi.fn();
    const a = criarAdaptadorPagarme(cfg, f as any);
    await expect(a.cobrarCartao!(tenant, { ...base, cardToken: undefined })).rejects.toMatchObject({
      status: 400,
    });
    await expect(a.cobrarCartao!({ id: 't1', documento: '' }, base)).rejects.toMatchObject({
      status: 422,
    });
    expect(f).not.toHaveBeenCalled();
  });

  it('Pix/boleto não são do Pagar.me (levariam para fora do site)', async () => {
    const a = criarAdaptadorPagarme(cfg, vi.fn() as any);
    await expect(a.criarCobranca(tenant, { ...base, forma: 'pix' })).rejects.toMatchObject({
      status: 422,
    });
  });
});

describe('pagarFatura com cartão — token do navegador', () => {
  const fatura = {
    id: 'fat-9',
    tenant_id: 't1',
    amount: 197,
    status: 'pendente',
    due_date: '2026-12-12',
    gateway: 'pagarme',
    forma: 'cartao',
    kind: 'troca_plano',
    plan_name: 'Plano Recria',
    gateway_payment_ids: {},
  };
  const tenant = { id: 't1', nome: 'ZZ01', documento: '12345678909' };
  const hoje = new Date(Date.UTC(2026, 0, 31));

  it('sem token devolve o formulário (chave pública); com token cobra, grava na MESMA fatura e não cria outra', async () => {
    const cobrarCartao = vi.fn(async (_t: any, p: any) => ({
      gateway: 'pagarme' as const,
      forma: 'cartao' as const,
      paymentIds: { pagarme_subscription: 'sub_1' },
      customerId: 'cus_1',
      subscriptionId: 'sub_1',
      dados: {
        type: 'cartao' as const,
        gateway: 'pagarme' as const,
        situacao: 'processando' as const,
      },
      _dia: p.diaCobranca,
    }));
    const pagarme = { ...adaptadorFalso('pagarme', vi.fn() as any), cobrarCartao } as Adaptador;
    const { deps, faturas, chamadas } = ambienteFalso({ pagarme }, ambos, 'pk_test_abc');
    faturas.set('fat-9', { ...fatura });

    const form = await pagarFatura(deps, tenant, fatura as any, null, hoje);
    expect(form.dados).toMatchObject({ requerCartao: true, chavePublica: 'pk_test_abc' });
    expect(cobrarCartao).not.toHaveBeenCalled();

    const r = await pagarFatura(deps, tenant, fatura as any, null, hoje, 'token_abc123XYZ');
    expect(r.dados.situacao).toBe('processando');
    expect(cobrarCartao).toHaveBeenCalledTimes(1);
    expect((cobrarCartao.mock.calls[0] as any)[1]).toMatchObject({
      modo: 'assinatura',
      diaCobranca: 28,
      cardToken: 'token_abc123XYZ',
    });
    expect(faturas.size).toBe(1);
    expect(faturas.get('fat-9')).toMatchObject({
      gateway_payment_ids: { pagarme_subscription: 'sub_1' },
      forma: 'cartao',
    });
    expect(chamadas.clientes).toEqual([['t1', 'pagarme', 'cus_1']]);
  });

  it('tentativa anterior ainda em andamento: não cobra de novo (409)', async () => {
    const cobrarCartao = vi.fn();
    const pagarme = {
      ...adaptadorFalso('pagarme', vi.fn() as any),
      cobrarCartao,
      situacaoCartao: vi.fn(async () => 'em_andamento' as const),
    } as Adaptador;
    const { deps } = ambienteFalso({ pagarme }, ambos, 'pk_test_abc');
    await expect(
      pagarFatura(
        deps,
        tenant,
        { ...fatura, gateway_payment_ids: { pagarme_order: 'or_1' } } as any,
        null,
        hoje,
        'token_abc123XYZ',
        '11999998888',
        ENDERECO_TESTE
      )
    ).rejects.toMatchObject({ status: 409 });
    expect(cobrarCartao).not.toHaveBeenCalled();
  });

  it('sem chave pública → 503 (cartão indisponível), nunca um link externo', async () => {
    const pagarme = {
      ...adaptadorFalso('pagarme', vi.fn() as any),
      cobrarCartao: vi.fn(),
    } as Adaptador;
    const { deps } = ambienteFalso({ pagarme }, ambos, undefined);
    await expect(pagarFatura(deps, tenant, fatura as any, null, hoje)).rejects.toMatchObject({
      status: 503,
    });
  });
});

describe('mensagens de erro do cartão para o cliente (sem texto cru do gateway)', () => {
  it.each([
    ['At least one customer phone is required.', /celular com DDD/],
    ['Insufficient funds', /sem limite/],
    ['Card expired', /vencido/],
    ['Invalid CVV', /segurança/],
    ['invalid card number', /Número do cartão/],
    ['Transaction declined: do not honor', /não autorizou/],
    ['Pagar.me respondeu 503', /instável/],
    ['algo totalmente desconhecido', /Não foi possível processar o cartão/],
  ])('"%s" vira frase em português', (bruto, esperado) => {
    const msg = mensagemDeRecusa(bruto);
    expect(msg).toMatch(esperado);
    expect(msg).not.toMatch(/[A-Za-z]{4,} is |required|declined|Insufficient/);
  });

  it('cliente novo sem celular → 422 pedindo o celular, sem chamar o gateway', async () => {
    const f = vi.fn();
    const a = criarAdaptadorPagarme(cfg, f as any);
    await expect(
      a.cobrarCartao!(
        { id: 't1', nome: 'ZZ01', documento: '12345678909' },
        {
          modo: 'avulsa',
          forma: 'cartao',
          valor: 10,
          descricao: 'x',
          vencimento: '2026-12-12',
          diaCobranca: 1,
          faturaId: 'f1',
          cardToken: 'token_abc123XYZ',
        }
      )
    ).rejects.toMatchObject({ status: 422, message: expect.stringContaining('celular com DDD') });
    expect(f).not.toHaveBeenCalled();
  });

  it('erro técnico do gateway nunca chega ao cliente em inglês', async () => {
    const f = vi.fn(async () => json({ message: 'At least one customer phone is required.' }, 422));
    const a = criarAdaptadorPagarme(cfg, f as any);
    const { deps } = ambienteFalso({ pagarme: a }, ambos, 'pk_test_abc');
    const fatura = {
      id: 'fat-1',
      tenant_id: 't1',
      amount: 10,
      status: 'pendente',
      due_date: '2026-12-12',
      gateway: 'pagarme',
      forma: 'cartao',
      kind: 'manual',
      plan_name: 'x',
      gateway_payment_ids: {},
    };
    await expect(
      pagarFatura(
        deps,
        { id: 't1', documento: '12345678909', gateway_ids: { pagarme: { customerId: 'cus_1' } } },
        fatura as any,
        null,
        new Date(Date.UTC(2026, 11, 9)),
        'token_abc123XYZ',
        '11999998888',
        ENDERECO_TESTE
      )
    ).rejects.toMatchObject({ status: 402, message: expect.stringContaining('celular com DDD') });
  });
});

describe('endereço de cobrança do cartão (exigido pelo Pagar.me com card_token)', () => {
  it('pedido avulso sem endereço → 422 pedindo CEP e número, sem chamar o gateway', async () => {
    const f = vi.fn();
    const a = criarAdaptadorPagarme(cfg, f as any);
    await expect(
      a.cobrarCartao!(
        { id: 't1', documento: '12345678909', gateway_ids: { pagarme: { customerId: 'cus_1' } } },
        {
          modo: 'avulsa',
          forma: 'cartao',
          valor: 10,
          descricao: 'x',
          vencimento: '2026-12-12',
          diaCobranca: 1,
          faturaId: 'f1',
          cardToken: 'token_abc123XYZ',
        }
      )
    ).rejects.toMatchObject({
      status: 422,
      message: expect.stringContaining('endereço de cobrança'),
    });
    expect(f).not.toHaveBeenCalled();
  });

  it('normalizarEndereco aceita o completo e recusa CEP curto, UF inválida ou campo vazio', () => {
    expect(normalizarEndereco({ ...ENDERECO_TESTE, cep: '01310-100', uf: 'sp' })).toEqual(
      ENDERECO_TESTE
    );
    expect(normalizarEndereco({ ...ENDERECO_TESTE, cep: '0131' })).toBeNull();
    expect(normalizarEndereco({ ...ENDERECO_TESTE, uf: 'S' })).toBeNull();
    expect(normalizarEndereco({ ...ENDERECO_TESTE, numero: '' })).toBeNull();
    expect(normalizarEndereco(undefined)).toBeNull();
  });

  it('o erro "billing" do Pagar.me vira pedido de endereço, não texto técnico', () => {
    expect(mensagemDeRecusa('validation_error | billing | "value" is required')).toMatch(
      /endereço de cobrança/
    );
  });
});

describe('webhook do Pagar.me sem assinatura: confirmado na API, nunca pelo corpo', () => {
  const real = {
    id: 'or_REAL1',
    status: 'paid',
    code: 'fat-real',
    amount: 1000,
    metadata: { invoice_id: 'fat-real' },
    customer: { id: 'cus_1', document: '12345678909' },
    charges: [{ id: 'ch_REAL1', amount: 1000 }],
  };

  it('order.paid: consulta o pedido e monta o evento SÓ com dados da API (metadata forjada no corpo é ignorada)', async () => {
    const consultar = vi.fn(async () => real);
    const r = await confirmarEventoPagarmeNaApi(
      {
        id: 'hook_FORJADO',
        type: 'order.paid',
        data: {
          id: 'or_REAL1',
          status: 'paid',
          metadata: { invoice_id: 'fatura-de-outro-cliente' },
        },
      },
      consultar
    );
    expect(consultar).toHaveBeenCalledWith('orders', 'or_REAL1');
    expect(r.ok).toBe(true);
    if (!r.ok) {
      return;
    }
    expect(r.evento).toMatchObject({
      gateway: 'pagarme',
      tipo: 'pago',
      referencia: 'fat-real',
      eventId: 'order.paid:or_REAL1', // determinístico: não depende do id do corpo
      valor: 10,
    });
    expect(r.evento!.paymentIds).toContain('or_REAL1');
  });

  it('status real diferente do anunciado → recusa (corpo diz "paid", API diz "pending")', async () => {
    const r = await confirmarEventoPagarmeNaApi(
      { type: 'order.paid', data: { id: 'or_REAL1' } },
      async () => ({ ...real, status: 'pending' })
    );
    expect(r).toEqual({ ok: false, motivo: 'status_diferente' });
  });

  it('id que não existe ou API fora do ar → recusa; id de formato estranho nem consulta', async () => {
    const consultar = vi.fn(async () => {
      throw new Error('404');
    });
    expect(
      await confirmarEventoPagarmeNaApi(
        { type: 'order.paid', data: { id: 'or_NAOEXISTE' } },
        consultar
      )
    ).toEqual({ ok: false, motivo: 'consulta_falhou' });
    consultar.mockClear();
    expect(
      await confirmarEventoPagarmeNaApi({ type: 'order.paid', data: { id: '../../x' } }, consultar)
    ).toEqual({ ok: false, motivo: 'id_invalido' });
    expect(consultar).not.toHaveBeenCalled();
    expect(
      await confirmarEventoPagarmeNaApi(
        { type: 'order.paid', data: { id: 'or_REAL1' } },
        async () => ({ ...real, id: 'or_OUTRO' })
      )
    ).toEqual({ ok: false, motivo: 'consulta_falhou' });
  });

  it('tipo que o sistema não trata é ignorado sem consultar; corpo sem type/id não é do Pagar.me', async () => {
    const consultar = vi.fn();
    expect(
      await confirmarEventoPagarmeNaApi(
        { type: 'customer.created', data: { id: 'cus_1' } },
        consultar
      )
    ).toEqual({ ok: false, motivo: 'tipo_nao_tratado' });
    expect(await confirmarEventoPagarmeNaApi({ foo: 1 }, consultar)).toEqual({
      ok: false,
      motivo: 'nao_pagarme',
    });
    expect(consultar).not.toHaveBeenCalled();
  });

  it('charge.paid casa pela cobrança (ch_…) e pelo code; o mesmo objeto gera sempre o mesmo evento', async () => {
    const charge = {
      id: 'ch_REAL1',
      status: 'paid',
      code: 'fat-real',
      amount: 1000,
      customer: { id: 'cus_1' },
    };
    const corpo = { id: 'qualquer', type: 'charge.paid', data: { id: 'ch_REAL1' } };
    const a = await confirmarEventoPagarmeNaApi(corpo, async () => charge);
    const b = await confirmarEventoPagarmeNaApi({ ...corpo, id: 'outro-id' }, async () => charge);
    expect(a.ok && b.ok).toBe(true);
    if (a.ok && b.ok) {
      expect(a.evento!.eventId).toBe(b.evento!.eventId);
      expect(a.evento!.paymentIds).toContain('ch_REAL1');
      expect(a.evento!.referencia).toBe('fat-real');
    }
  });

  it('o adaptador consulta GET /<rota>/<id> com a chave secreta', async () => {
    const f = vi.fn(async () => json({ id: 'or_1', status: 'paid' }));
    const a = criarAdaptadorPagarme(cfg, f as any);
    await a.consultarObjeto!('orders', 'or_1');
    const [url, init] = f.mock.calls[0] as any;
    expect(String(url)).toBe('https://api.pagar.me/core/v5/orders/or_1');
    expect(init.method).toBe('GET');
    expect(init.headers.Authorization).toBe(`Basic ${btoa('chave-falsa:')}`);
  });
});

describe('Pagar.me: invoice.paid e charge.paid do mesmo pagamento compartilham ids', () => {
  it('a fatura traz o id da cobrança (data.charge) e a cobrança traz o da fatura (data.invoice)', () => {
    const fat = normalizarEventoPagarme({
      id: 'e1',
      type: 'invoice.paid',
      data: { id: 'in_1', charge: { id: 'ch_1' }, subscription: { id: 'sub_1' } },
    });
    const cob = normalizarEventoPagarme({
      id: 'e2',
      type: 'charge.paid',
      data: { id: 'ch_1', invoice: { id: 'in_1' }, subscription: { id: 'sub_1' } },
    });
    expect(fat!.paymentIds).toEqual(expect.arrayContaining(['in_1', 'ch_1']));
    expect(cob!.paymentIds).toEqual(expect.arrayContaining(['in_1', 'ch_1']));
    expect(fat!.subscriptionId).toBe('sub_1');
  });
});

describe('celular de cobrança no Asaas (sem ele o Asaas recusa o estorno)', () => {
  const pedido = {
    modo: 'avulsa' as const,
    forma: 'pix' as const,
    valor: 10,
    descricao: 'x',
    vencimento: '2026-12-12',
    diaCobranca: 1,
    faturaId: 'f',
  };
  const fakeAsaas = () => {
    const chamadas: { m: string; u: string; corpo?: any }[] = [];
    const f = vi.fn(async (url: any, init: any) => {
      const u = String(url);
      chamadas.push({ m: init.method, u, corpo: init.body ? JSON.parse(init.body) : undefined });
      if (u.includes('/pixQrCode')) {
        return json({ payload: 'pix', encodedImage: 'img' });
      }
      return json({ id: u.endsWith('/customers') ? 'cus_1' : 'pay_1' });
    });
    return { f, chamadas };
  };
  const tenant = (extra: any = {}) => ({
    id: 't1',
    nome: 'QA',
    document: '52998224725',
    settings: { cobranca: { celular: '(62) 99999-8888' } },
    ...extra,
  });

  it('cliente novo nasce com o celular só com dígitos', async () => {
    const { f, chamadas } = fakeAsaas();
    await criarAdaptadorAsaas(cfg, f as any).criarCobranca(tenant() as any, pedido);
    expect(chamadas.find((c) => c.u.endsWith('/customers'))!.corpo.mobilePhone).toBe('62999998888');
  });

  it('cliente que já existe recebe o celular por PUT e a cobrança segue', async () => {
    const { f, chamadas } = fakeAsaas();
    await criarAdaptadorAsaas(cfg, f as any).criarCobranca(
      tenant({ gateway_ids: { asaas: { customerId: 'cus_9' } } }) as any,
      pedido
    );
    const put = chamadas.find((c) => c.m === 'PUT');
    expect(put!.u).toContain('/customers/cus_9');
    expect(put!.corpo).toEqual({ mobilePhone: '62999998888' });
    expect(chamadas.some((c) => c.u.endsWith('/payments'))).toBe(true);
  });

  it('falha ao completar o cadastro não barra a cobrança', async () => {
    const f = vi.fn(async (url: any, init: any) => {
      const u = String(url);
      if (init.method === 'PUT') {
        return json({ errors: [{ description: 'celular inválido' }] }, 400);
      }
      if (u.includes('/pixQrCode')) {
        return json({ payload: 'pix', encodedImage: 'img' });
      }
      return json({ id: 'pay_1' });
    });
    const r = await criarAdaptadorAsaas(cfg, f as any).criarCobranca(
      tenant({ gateway_ids: { asaas: { customerId: 'cus_9' } } }) as any,
      pedido
    );
    expect(r.paymentIds).toMatchObject({ asaas_payment: 'pay_1' });
  });

  it('sem celular de cobrança usa o WhatsApp da matriz; o de cobrança tem prioridade', async () => {
    const { f, chamadas } = fakeAsaas();
    await criarAdaptadorAsaas(cfg, f as any).criarCobranca(
      tenant({ settings: {}, celular_padrao: '(62) 98888-7777' }) as any,
      pedido
    );
    expect(chamadas.find((c) => c.u.endsWith('/customers'))!.corpo.mobilePhone).toBe('62988887777');
    const outra = fakeAsaas();
    await criarAdaptadorAsaas(cfg, outra.f as any).criarCobranca(
      tenant({ celular_padrao: '(62) 98888-7777' }) as any,
      pedido
    );
    expect(outra.chamadas.find((c) => c.u.endsWith('/customers'))!.corpo.mobilePhone).toBe(
      '62999998888'
    );
  });

  it('sem celular ou com celular inválido não manda mobilePhone', async () => {
    for (const settings of [{}, { cobranca: { celular: '123' } }]) {
      const { f, chamadas } = fakeAsaas();
      await criarAdaptadorAsaas(cfg, f as any).criarCobranca(tenant({ settings }) as any, pedido);
      expect(chamadas.find((c) => c.u.endsWith('/customers'))!.corpo.mobilePhone).toBeUndefined();
    }
  });
});

describe('atualizarClienteAsaas (celular em cliente que já existe)', () => {
  const comCelular = {
    id: 't1',
    gateway_ids: { asaas: { customerId: 'cus_9' } },
    settings: { cobranca: { celular: '(62) 99999-8888' } },
  } as any;
  it('manda PUT com o celular só em dígitos', async () => {
    const f = vi.fn(async () => json({ id: 'cus_9' }));
    expect(await atualizarClienteAsaas(cfg, comCelular, f as any)).toBe(true);
    const [url, init] = f.mock.calls[0] as any;
    expect(String(url)).toContain('/customers/cus_9');
    expect(init.method).toBe('PUT');
    expect(JSON.parse(init.body)).toEqual({ mobilePhone: '62999998888' });
  });
  it('usa o WhatsApp da matriz quando não há celular de cobrança', async () => {
    const f = vi.fn(async () => json({ id: 'cus_9' }));
    const t = { ...comCelular, settings: {}, celular_padrao: '62988887777' };
    expect(await atualizarClienteAsaas(cfg, t, f as any)).toBe(true);
    expect(JSON.parse((f.mock.calls[0] as any)[1].body)).toEqual({ mobilePhone: '62988887777' });
  });
  it('sem cliente no Asaas ou sem celular válido não chama o gateway', async () => {
    const f = vi.fn();
    expect(await atualizarClienteAsaas(cfg, { ...comCelular, gateway_ids: {} }, f as any)).toBe(
      false
    );
    expect(await atualizarClienteAsaas(cfg, { ...comCelular, settings: {} }, f as any)).toBe(false);
    expect(f).not.toHaveBeenCalled();
  });
  it('gateway recusando vira erro (a Edge devolve 502 sem derrubar o salvar)', async () => {
    const f = vi.fn(async () => json({ errors: [{ description: 'x' }] }, 400));
    await expect(atualizarClienteAsaas(cfg, comCelular, f as any)).rejects.toThrow();
  });
});
