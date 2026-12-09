import { describe, expect, it, vi } from 'vitest';
import { ROTEAMENTO_PADRAO, type GatewayId } from '../../supabase/functions/_shared/cobranca.ts';
import {
  atualizarValorDaAssinatura,
  cancelarCobrancaAvulsa,
  cancelarTrocasEmAberto,
  criarAdaptadorAsaas,
  criarAdaptadorPagarme,
  iniciarCobranca,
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
          items: [{ id: 'item_1', description: 'Assinatura', quantity: 1 }],
        });
      }
      return json({ id: 'item_1' });
    });
    await criarAdaptadorPagarme(cfg, f as any).atualizarValorAssinatura!('sub_9', 197.5);
    const put = f.mock.calls.find((c) => (c[1] as any).method === 'PUT')!;
    expect(String(put[0])).toMatch(/\/subscriptions\/sub_9\/items\/item_1$/);
    expect(JSON.parse((put[1] as any).body)).toMatchObject({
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
