import { describe, expect, it, vi } from 'vitest';
import { ROTEAMENTO_PADRAO, type GatewayId } from '../../supabase/functions/_shared/cobranca.ts';
import {
  atualizarValorDaAssinatura,
  cancelarCobrancaAvulsa,
  cancelarTrocasEmAberto,
  criarAdaptadorAsaas,
  criarAdaptadorPagarme,
  ehDividaVencida,
  iniciarCobranca,
  pagarFatura,
  type Adaptador,
  type DepsCobranca,
  type PortaCobranca,
} from '../../supabase/functions/_shared/gateways.ts';

// PCT-02 · SAAS-09: upgrade vira cobrança AVULSA da diferença (sem assinatura nova, sem mexer nas outras faturas
// em aberto), downgrade cancela só cobranças de troca, e a recorrência do gateway muda de valor.

const json = (corpo: unknown, status = 200) =>
  new Response(JSON.stringify(corpo), { status, headers: { 'Content-Type': 'application/json' } });

const cfg = {
  asaasKey: 'chave-asaas',
  asaasUrl: 'https://sandbox.asaas.com',
  pagarmeKey: 'sk_test_x',
  pagarmeUrl: 'https://api.pagar.me/core/v5',
};

const ambos = new Set<GatewayId>(['asaas', 'pagarme']);

function ambiente(adaptadores: Partial<Record<GatewayId, Adaptador>>, chavePublica?: string) {
  const faturas = new Map<string, Record<string, any>>();
  const planoPendente: Array<string | null> = [];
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
      planoPendente.push(plano);
    },
    async guardarCliente() {},
    async faturasAbertas(_t, kinds, exceto) {
      return [...faturas.values()].filter(
        (f) =>
          f.id !== exceto && ['pendente', 'atrasado'].includes(f.status) && kinds.includes(f.kind)
      ) as any;
    },
  };
  const deps: DepsCobranca = {
    porta,
    adaptadores,
    roteamento: ROTEAMENTO_PADRAO,
    disponiveis: ambos,
    chavePublicaPagarme: chavePublica,
  };
  return { deps, faturas, planoPendente, porta };
}

const adaptador = (id: GatewayId, extra: Partial<Adaptador> = {}): Adaptador => ({
  id,
  criarCobranca: vi.fn(async () => ({
    gateway: id,
    forma: 'pix' as const,
    paymentIds: { [`${id}_payment`]: 'pay_up' },
    customerId: `cus_${id}`,
    subscriptionId: null,
    dados: { type: 'pix' as const, gateway: id, pixCode: '000201' },
  })),
  consultarCobranca: vi.fn(async () => null),
  cancelarAssinatura: vi.fn(async () => {}),
  ...extra,
});

const pedido = (extra: Record<string, unknown> = {}) => ({
  tenant: { id: 't1', nome: 'ZZ02', documento: '12345678909', gateway_ids: {} },
  plano: { id: 'plano-recria', name: 'Plano Recria' },
  valor: 100,
  kind: 'upgrade' as const,
  forma: 'pix' as const,
  hoje: new Date(Date.UTC(2026, 11, 9)),
  vencimento: '2026-12-12',
  nota: 'teste',
  ...extra,
});

describe('upgrade (SAAS-09): cobrança avulsa da diferença', () => {
  it('Pix: o gateway recebe modo "avulsa" com o valor da diferença, e a fatura nasce como "upgrade"', async () => {
    const asaas = adaptador('asaas');
    const { deps, faturas, planoPendente } = ambiente({ asaas });
    const r = await iniciarCobranca(deps, pedido());
    const chamada = (asaas.criarCobranca as any).mock.calls[0];
    expect(chamada[1]).toMatchObject({ modo: 'avulsa', valor: 100, forma: 'pix' });
    expect(faturas.get(r.faturaId)).toMatchObject({
      kind: 'upgrade',
      amount: 100,
      target_plan_id: 'plano-recria',
      status: 'pendente',
    });
    // o plano novo só entra quando o pagamento for confirmado: fica como pendente até lá
    expect(planoPendente).toEqual(['Plano Recria']);
  });

  it('a troca de início de ciclo continua criando assinatura (modo "assinatura")', async () => {
    const asaas = adaptador('asaas');
    const { deps } = ambiente({ asaas });
    await iniciarCobranca(deps, pedido({ kind: 'troca_plano', valor: 397 }));
    expect((asaas.criarCobranca as any).mock.calls[0][1]).toMatchObject({
      modo: 'assinatura',
      valor: 397,
    });
  });

  it('upgrade cancela outra troca em aberto, mas NÃO a renovação (assinatura) do ciclo', async () => {
    const asaas = adaptador('asaas');
    const { deps, faturas } = ambiente({ asaas });
    faturas.set('velha-up', { id: 'velha-up', status: 'pendente', kind: 'upgrade' });
    faturas.set('velha-troca', { id: 'velha-troca', status: 'pendente', kind: 'troca_plano' });
    faturas.set('renovacao', { id: 'renovacao', status: 'pendente', kind: 'assinatura' });
    await iniciarCobranca(deps, pedido());
    expect(faturas.get('velha-up')!.status).toBe('cancelado');
    expect(faturas.get('velha-troca')!.status).toBe('cancelado');
    expect(faturas.get('renovacao')!.status).toBe('pendente');
  });

  it('upgrade substituído: o Pix/boleto antigo é cancelado no Asaas (senão poderia ser pago sem mudar o plano)', async () => {
    const cancelar = vi.fn(async () => {});
    const asaas = adaptador('asaas', { cancelarCobranca: cancelar });
    const { deps, faturas } = ambiente({ asaas });
    faturas.set('velha-up', {
      id: 'velha-up',
      status: 'pendente',
      kind: 'upgrade',
      gateway_payment_ids: { asaas_payment: 'pay_antigo' },
    });
    await iniciarCobranca(deps, pedido());
    expect(cancelar).toHaveBeenCalledWith('pay_antigo');
    expect(faturas.get('velha-up')!.status).toBe('cancelado');
  });

  it('falha ao cancelar a cobrança antiga não derruba o novo upgrade', async () => {
    const asaas = adaptador('asaas', {
      cancelarCobranca: vi.fn(async () => {
        throw new Error('Asaas fora do ar');
      }),
    });
    const { deps, faturas } = ambiente({ asaas });
    faturas.set('velha-up', {
      id: 'velha-up',
      status: 'pendente',
      kind: 'upgrade',
      gateway_payment_ids: { asaas_payment: 'pay_antigo' },
    });
    const r = await iniciarCobranca(deps, pedido());
    expect(faturas.get(r.faturaId)!.status).toBe('pendente');
  });

  it('uma troca de início de ciclo substitui também um upgrade em aberto', async () => {
    const asaas = adaptador('asaas');
    const { deps, faturas } = ambiente({ asaas });
    faturas.set('velha-up', { id: 'velha-up', status: 'pendente', kind: 'upgrade' });
    await iniciarCobranca(deps, pedido({ kind: 'troca_plano', valor: 397 }));
    expect(faturas.get('velha-up')!.status).toBe('cancelado');
  });

  it('cartão: a fatura de upgrade nasce pendente e o formulário é devolvido, sem cobrar', async () => {
    const pagarme = adaptador('pagarme', { cobrarCartao: vi.fn() as any });
    const { deps, faturas, planoPendente } = ambiente({ pagarme }, 'pk_test_x');
    const r = await iniciarCobranca(deps, pedido({ forma: 'cartao' }));
    expect(r.dados).toMatchObject({ requerCartao: true, chavePublica: 'pk_test_x' });
    expect(faturas.get(r.faturaId)).toMatchObject({
      kind: 'upgrade',
      forma: 'cartao',
      amount: 100,
    });
    expect(planoPendente).toEqual(['Plano Recria']);
    expect(pagarme.cobrarCartao).not.toHaveBeenCalled();
  });
});

describe('cancelarTrocasEmAberto (downgrade agendado)', () => {
  it('cancela cobrança de troca e de upgrade em aberto; a renovação segue valendo', async () => {
    const { deps, faturas } = ambiente({ asaas: adaptador('asaas') });
    faturas.set('a', { id: 'a', status: 'pendente', kind: 'troca_plano' });
    faturas.set('b', { id: 'b', status: 'atrasado', kind: 'upgrade' });
    faturas.set('c', { id: 'c', status: 'pendente', kind: 'assinatura' });
    faturas.set('d', { id: 'd', status: 'pago', kind: 'upgrade' });
    await cancelarTrocasEmAberto(deps, { id: 't1', nome: 'ZZ02', documento: '12345678909' });
    expect(faturas.get('a')!.status).toBe('cancelado');
    expect(faturas.get('b')!.status).toBe('cancelado');
    expect(faturas.get('c')!.status).toBe('pendente');
    expect(faturas.get('d')!.status).toBe('pago');
  });
});

describe('atualizarValorDaAssinatura', () => {
  it('chama o gateway da assinatura vigente com o valor novo', async () => {
    const atualizar = vi.fn(async () => {});
    const asaas = adaptador('asaas', { atualizarValorAssinatura: atualizar });
    await atualizarValorDaAssinatura({ adaptadores: { asaas } }, 'asaas', 'sub_1', 397);
    expect(atualizar).toHaveBeenCalledWith('sub_1', 397);
  });

  it('gateway indisponível ou sem suporte: falha em vez de fingir que atualizou', async () => {
    await expect(
      atualizarValorDaAssinatura({ adaptadores: {} }, 'pagarme', 'sub_1', 397)
    ).rejects.toThrow(/não está disponível/);
    await expect(
      atualizarValorDaAssinatura({ adaptadores: { asaas: adaptador('asaas') } }, 'stripe', 's', 1)
    ).rejects.toThrow(/não está disponível/);
  });

  it('o erro do gateway sobe (o downgrade não pode ficar agendado com a recorrência no valor antigo)', async () => {
    const asaas = adaptador('asaas', {
      atualizarValorAssinatura: vi.fn(async () => {
        throw new Error('Asaas fora do ar');
      }),
    });
    await expect(
      atualizarValorDaAssinatura({ adaptadores: { asaas } }, 'asaas', 'sub_1', 197)
    ).rejects.toThrow('Asaas fora do ar');
  });
});

describe('adaptadores: atualizar o valor da recorrência', () => {
  it('Asaas: PUT na assinatura com o valor novo e a próxima cobrança já gerada também', async () => {
    const f = vi.fn(async () => json({ id: 'sub_1' }));
    await criarAdaptadorAsaas(cfg, f as any).atualizarValorAssinatura!('sub_1', 397);
    const [url, init] = f.mock.calls[0] as any;
    expect(String(url)).toMatch(/\/subscriptions\/sub_1$/);
    expect(init.method).toBe('PUT');
    expect(JSON.parse(init.body)).toEqual({ value: 397, updatePendingPayments: true });
  });

  it('Asaas: cancela a cobrança avulsa pelo id do pagamento', async () => {
    const f = vi.fn(async () => json({ deleted: true }));
    await criarAdaptadorAsaas(cfg, f as any).cancelarCobranca!('pay_1');
    const [url, init] = f.mock.calls[0] as any;
    expect(String(url)).toMatch(/\/payments\/pay_1$/);
    expect(init.method).toBe('DELETE');
  });

  it('Pagar.me: lê o item da assinatura e edita o preço em centavos', async () => {
    const f = vi.fn(async (url: any, init: any) => {
      if (init.method === 'GET') {
        return json({
          id: 'sub_9',
          items: [{ id: 'item_1', description: 'Assinatura', quantity: 1, status: 'active' }],
        });
      }
      return json({ id: 'item_1' });
    });
    await criarAdaptadorPagarme(cfg, f as any).atualizarValorAssinatura!('sub_9', 197.5);
    const put = f.mock.calls.find((c) => (c[1] as any).method === 'PUT')!;
    expect(String(put[0])).toMatch(/\/subscriptions\/sub_9\/items\/item_1$/);
    // O Pagar.me recusa o PUT do item sem `status` (422), então ele sempre vai no corpo.
    expect(JSON.parse((put[1] as any).body)).toMatchObject({
      status: 'active',
      pricing_scheme: { scheme_type: 'unit', price: 19750 },
    });
  });

  it('Pagar.me: assinatura sem item devolve erro claro', async () => {
    const f = vi.fn(async () => json({ id: 'sub_9', items: [] }));
    await expect(
      criarAdaptadorPagarme(cfg, f as any).atualizarValorAssinatura!('sub_9', 100)
    ).rejects.toThrow(/item da assinatura/);
  });
});

describe('add-on (SAAS-08): cobrança avulsa do módulo extra', () => {
  const pedidoAddon = (extra: Record<string, unknown> = {}) =>
    pedido({
      plano: { id: null, name: 'Pacote +500 Animais' },
      valor: 33.3,
      kind: 'addon',
      targetAddonId: 'ta-1',
      ...extra,
    });

  it('Pix: cobrança avulsa; a fatura nasce como "addon", ligada à contratação e sem plano alvo', async () => {
    const asaas = adaptador('asaas');
    const { deps, faturas, planoPendente } = ambiente({ asaas });
    const r = await iniciarCobranca(deps, pedidoAddon());
    const chamada = (asaas.criarCobranca as any).mock.calls[0];
    expect(chamada[1]).toMatchObject({ modo: 'avulsa', valor: 33.3, forma: 'pix' });
    expect(chamada[1].descricao).toContain('módulo extra Pacote +500 Animais');
    expect(faturas.get(r.faturaId)).toMatchObject({
      kind: 'addon',
      amount: 33.3,
      plan_name: 'Pacote +500 Animais',
      target_plan_id: null,
      target_addon_id: 'ta-1',
      status: 'pendente',
    });
    // add-on não mexe no plano do cliente
    expect(planoPendente).toEqual([]);
  });

  it('não cancela nenhuma outra fatura em aberto (cada módulo tem a sua; renovação e upgrade seguem valendo)', async () => {
    const asaas = adaptador('asaas');
    const { deps, faturas } = ambiente({ asaas });
    faturas.set('outro-addon', { id: 'outro-addon', status: 'pendente', kind: 'addon' });
    faturas.set('upgrade', { id: 'upgrade', status: 'pendente', kind: 'upgrade' });
    faturas.set('renovacao', { id: 'renovacao', status: 'pendente', kind: 'assinatura' });
    await iniciarCobranca(deps, pedidoAddon());
    expect(faturas.get('outro-addon')!.status).toBe('pendente');
    expect(faturas.get('upgrade')!.status).toBe('pendente');
    expect(faturas.get('renovacao')!.status).toBe('pendente');
  });

  it('cartão: a fatura de add-on nasce pendente, ligada à contratação, e o formulário é devolvido sem cobrar', async () => {
    const pagarme = adaptador('pagarme', { cobrarCartao: vi.fn() as any });
    const { deps, faturas } = ambiente({ pagarme }, 'pk_test_x');
    const r = await iniciarCobranca(deps, pedidoAddon({ forma: 'cartao' }));
    expect(r.dados).toMatchObject({ type: 'cartao', requerCartao: true });
    expect(faturas.get(r.faturaId)).toMatchObject({
      kind: 'addon',
      target_addon_id: 'ta-1',
      target_plan_id: null,
    });
    expect(pagarme.cobrarCartao).not.toHaveBeenCalled();
  });

  it('todos os gateways falham: a fatura do add-on não fica órfã', async () => {
    const asaas = adaptador('asaas', {
      criarCobranca: vi.fn(async () => {
        throw new Error('fora do ar');
      }),
    });
    const { deps, faturas } = ambiente({ asaas });
    await expect(iniciarCobranca(deps, pedidoAddon())).rejects.toMatchObject({ status: 502 });
    expect([...faturas.values()][0].status).toBe('cancelado');
  });
});

describe('cancelarCobrancaAvulsa (add-on cancelado antes de pagar)', () => {
  it('derruba o Pix/boleto avulso no Asaas', async () => {
    const asaas = adaptador('asaas', { cancelarCobranca: vi.fn(async () => {}) });
    await cancelarCobrancaAvulsa({ adaptadores: { asaas } }, { asaas_payment: 'pay_1' });
    expect(asaas.cancelarCobranca).toHaveBeenCalledWith('pay_1');
  });

  it('sem cobrança no gateway (ex.: cartão ainda sem token) não chama nada', async () => {
    const asaas = adaptador('asaas', { cancelarCobranca: vi.fn(async () => {}) });
    await cancelarCobrancaAvulsa({ adaptadores: { asaas } }, {});
    await cancelarCobrancaAvulsa({ adaptadores: { asaas } }, null);
    expect(asaas.cancelarCobranca).not.toHaveBeenCalled();
  });

  it('falha do gateway não estoura (a fatura já foi cancelada no banco)', async () => {
    const asaas = adaptador('asaas', {
      cancelarCobranca: vi.fn(async () => {
        throw new Error('429');
      }),
    });
    await expect(
      cancelarCobrancaAvulsa({ adaptadores: { asaas } }, { asaas_payment: 'pay_1' })
    ).resolves.toBeUndefined();
  });
});

// PCT-02 · SAAS-17: campanha de desconto. A 1ª cobrança sai com desconto e a recorrência volta ao preço cheio.
describe('campanha de desconto (SAAS-17)', () => {
  const comAssinatura = (extra: Partial<Adaptador> = {}) =>
    adaptador('asaas', {
      criarCobranca: vi.fn(async () => ({
        gateway: 'asaas' as const,
        forma: 'pix' as const,
        paymentIds: { asaas_payment: 'pay_1', asaas_subscription: 'sub_1' },
        customerId: 'cus_1',
        subscriptionId: 'sub_1',
        dados: { type: 'pix' as const, gateway: 'asaas' as const, pixCode: '000201' },
      })),
      atualizarValorAssinatura: vi.fn(async () => {}),
      ...extra,
    });
  const camp = { campanhaId: 'camp-1', desconto: 80, valor: 320, valorRecorrencia: 400 };

  it('cobra o valor com desconto, grava a campanha na fatura e põe a recorrência no preço cheio', async () => {
    const asaas = comAssinatura();
    const { deps, faturas } = ambiente({ asaas });
    const r = await iniciarCobranca(deps, pedido({ kind: 'troca_plano', ...camp }));
    expect((asaas.criarCobranca as any).mock.calls[0][1]).toMatchObject({
      modo: 'assinatura',
      valor: 320,
    });
    expect(faturas.get(r.faturaId)).toMatchObject({
      amount: 320,
      campaign_id: 'camp-1',
      discount_amount: 80,
      valor_recorrencia: 400,
    });
    // só os ciclos seguintes mudam: a cobrança já gerada (a de 320) não pode ir para 400
    expect(asaas.atualizarValorAssinatura).toHaveBeenCalledWith('sub_1', 400, {
      cobrancasPendentes: false,
    });
  });

  it('sem diferença (campanha de vários ciclos) não mexe na recorrência', async () => {
    const asaas = comAssinatura();
    const { deps } = ambiente({ asaas });
    await iniciarCobranca(deps, pedido({ kind: 'troca_plano', ...camp, valorRecorrencia: 320 }));
    expect(asaas.atualizarValorAssinatura).not.toHaveBeenCalled();
  });

  it('sem campanha a fatura não leva campanha nem desconto e nada é ajustado', async () => {
    const asaas = comAssinatura();
    const { deps, faturas } = ambiente({ asaas });
    const r = await iniciarCobranca(deps, pedido({ kind: 'troca_plano', valor: 400 }));
    expect(faturas.get(r.faturaId)).not.toHaveProperty('campaign_id');
    expect(faturas.get(r.faturaId)).not.toHaveProperty('discount_amount');
    expect(asaas.atualizarValorAssinatura).not.toHaveBeenCalled();
  });

  it('se o gateway recusar voltar ao preço cheio, a assinatura é cancelada e a fatura também (nunca fica com desconto para sempre)', async () => {
    const asaas = comAssinatura({
      atualizarValorAssinatura: vi.fn(async () => {
        throw new Error('400');
      }),
    });
    const { deps, faturas } = ambiente({ asaas });
    await expect(iniciarCobranca(deps, pedido({ kind: 'troca_plano', ...camp }))).rejects.toThrow();
    expect(asaas.cancelarAssinatura).toHaveBeenCalledWith('sub_1');
    expect([...faturas.values()][0].status).toBe('cancelado');
  });

  it('Asaas: updatePendingPayments vai falso quando a campanha pede (e continua verdadeiro por padrão)', async () => {
    const f = vi.fn(async () => json({ id: 'sub_1' }));
    const a = criarAdaptadorAsaas(cfg, f as any);
    await a.atualizarValorAssinatura!('sub_1', 400, { cobrancasPendentes: false });
    expect(JSON.parse((f.mock.calls[0] as any)[1].body)).toEqual({
      value: 400,
      updatePendingPayments: false,
    });
  });

  it('cartão: a fatura leva a campanha e a recorrência prevista', async () => {
    const pagarme = adaptador('pagarme', { cobrarCartao: vi.fn() });
    const { deps, faturas } = ambiente({ pagarme }, 'pk_test_x');
    const r = await iniciarCobranca(
      deps,
      pedido({ kind: 'troca_plano', forma: 'cartao', ...camp })
    );
    expect(faturas.get(r.faturaId)).toMatchObject({
      amount: 320,
      campaign_id: 'camp-1',
      discount_amount: 80,
      valor_recorrencia: 400,
    });
  });

  describe('cartão: pagar a fatura da campanha', () => {
    const fatura = (extra: Record<string, unknown> = {}) =>
      ({
        id: 'fat-1',
        tenant_id: 't1',
        amount: 320,
        status: 'pendente',
        due_date: '2026-12-12',
        gateway: 'pagarme',
        forma: 'cartao',
        kind: 'troca_plano',
        plan_name: 'Plano 400',
        gateway_payment_ids: {},
        valor_recorrencia: 400,
        ...extra,
      }) as any;
    const cartao = (extra: Partial<Adaptador> = {}) =>
      adaptador('pagarme', {
        cobrarCartao: vi.fn(async () => ({
          gateway: 'pagarme' as const,
          forma: 'cartao' as const,
          paymentIds: { pagarme_subscription: 'sub_pm' },
          customerId: 'cus_pm',
          subscriptionId: 'sub_pm',
          dados: {
            type: 'cartao' as const,
            gateway: 'pagarme' as const,
            situacao: 'processando' as const,
          },
        })),
        atualizarValorAssinatura: vi.fn(async () => {}),
        ...extra,
      });
    const tenant = { id: 't1', nome: 'ZZ02', documento: '12345678909', gateway_ids: {} } as any;

    it('cobra o valor com desconto e depois põe a recorrência no preço cheio', async () => {
      const pagarme = cartao();
      const { deps, faturas } = ambiente({ pagarme }, 'pk_test_x');
      faturas.set('fat-1', { id: 'fat-1' });
      await pagarFatura(
        deps,
        tenant,
        fatura(),
        'cartao',
        new Date(),
        'tok_1',
        '11999999999',
        {} as any
      );
      expect((pagarme.cobrarCartao as any).mock.calls[0][1]).toMatchObject({ valor: 320 });
      expect(pagarme.atualizarValorAssinatura).toHaveBeenCalledWith('sub_pm', 400);
    });

    it('se o gateway recusar o ajuste, o pagamento vale e o aviso fica na fatura', async () => {
      const pagarme = cartao({
        atualizarValorAssinatura: vi.fn(async () => {
          throw new Error('422');
        }),
      });
      const { deps, faturas } = ambiente({ pagarme }, 'pk_test_x');
      faturas.set('fat-1', { id: 'fat-1' });
      await expect(
        pagarFatura(deps, tenant, fatura(), 'cartao', new Date(), 'tok_1', '11999999999', {} as any)
      ).resolves.toMatchObject({ gateway: 'pagarme' });
      expect(String(faturas.get('fat-1')!.notes)).toMatch(/ATENÇÃO.*sub_pm.*400/);
    });

    it('sem valor de recorrência diferente não chama o gateway', async () => {
      const pagarme = cartao();
      const { deps, faturas } = ambiente({ pagarme }, 'pk_test_x');
      faturas.set('fat-1', { id: 'fat-1' });
      await pagarFatura(
        deps,
        tenant,
        fatura({ valor_recorrencia: null }),
        'cartao',
        new Date(),
        'tok_1',
        '11999999999',
        {} as any
      );
      expect(pagarme.atualizarValorAssinatura).not.toHaveBeenCalled();
    });
  });
});

describe('SAAS-03: cobrança nova não apaga dívida', () => {
  it('troca de plano mantém a mensalidade vencida e substitui só o que ainda não venceu', async () => {
    const { deps, faturas } = ambiente({ asaas: adaptador('asaas') });
    faturas.set('vencida', { id: 'vencida', status: 'atrasado', kind: 'assinatura' });
    faturas.set('venceu-hoje-cedo', {
      id: 'venceu-hoje-cedo',
      status: 'pendente',
      kind: 'assinatura',
      due_date: '2020-01-01',
    });
    faturas.set('a-vencer', {
      id: 'a-vencer',
      status: 'pendente',
      kind: 'assinatura',
      due_date: '2999-01-01',
    });
    await iniciarCobranca(deps, pedido({ kind: 'assinatura', valor: 397 }));
    expect(faturas.get('vencida')!.status).toBe('atrasado');
    expect(faturas.get('venceu-hoje-cedo')!.status).toBe('pendente');
    expect(faturas.get('a-vencer')!.status).toBe('cancelado');
  });

  it('checkout abandonado (tem plano de destino) não é dívida', () => {
    const base = { id: 'x', gateway: null, gateway_payment_ids: null, status: 'atrasado' };
    expect(ehDividaVencida({ ...base, kind: 'assinatura', target_plan_id: 'p1' })).toBe(false);
    expect(ehDividaVencida({ ...base, kind: 'troca_plano' })).toBe(false);
    expect(ehDividaVencida({ ...base, kind: 'manual' })).toBe(true);
  });
});
