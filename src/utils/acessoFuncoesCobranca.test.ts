import { beforeEach, describe, expect, it, vi } from 'vitest';

// SEG-01 e SAAS-03 no código que roda nas Edge Functions: só o cliente do banco é simulado.
const banco = vi.hoisted(() => ({
  rpc: {} as Record<string, unknown>,
  tabela: {} as Record<string, unknown>,
  gravou: [] as string[],
}));

vi.mock('https://esm.sh/@supabase/supabase-js@2', () => ({
  createClient: () => ({
    auth: { getUser: async () => ({ data: { user: { id: 'u1' } }, error: null }) },
    rpc: async (nome: string) => ({ data: banco.rpc[nome] ?? null, error: null }),
    from: (tabela: string) => {
      const q: any = {};
      for (const m of ['select', 'eq', 'is', 'in', 'limit', 'order', 'neq', 'ilike', 'not']) {
        q[m] = () => q;
      }
      for (const m of ['insert', 'update', 'upsert', 'delete']) {
        q[m] = () => {
          banco.gravou.push(`${m} ${tabela}`);
          return q;
        };
      }
      const um = async () => ({ data: banco.tabela[tabela] ?? null, error: null });
      q.maybeSingle = um;
      q.single = um;
      q.then = (ok: (v: unknown) => unknown) => um().then(ok);
      return q;
    },
  }),
}));

vi.stubGlobal('Deno', { env: { get: () => 'x' } });

const T = 'cliente-1';
const pedido = (corpo: unknown = {}) =>
  new Request('https://x', {
    method: 'POST',
    headers: { Authorization: 'Bearer t', 'Content-Type': 'application/json' },
    body: JSON.stringify(corpo),
  });
const acesso = async () => {
  const { exigirAdminDoTenant } =
    await import('../../supabase/functions/_shared/exigir-admin-tenant.ts');
  const r = await exigirAdminDoTenant(pedido(), {}, T);
  return r && { status: r.status, erro: (await r.json()).error as string };
};

beforeEach(() => {
  banco.rpc = { fn_pode_modulo: true };
  banco.tabela = {};
  banco.gravou = [];
});

describe('acesso às funções de assinatura e exportação (SEG-01)', () => {
  it('super admin sem acesso de suporte aberto é recusado', async () => {
    banco.tabela.profiles = { tenant_id: 'dono', role: 'SAAS_ADMIN' };
    banco.rpc.fn_suporte_sessao_vigente = false;
    expect(await acesso()).toEqual({
      status: 403,
      erro: 'Abra o acesso de suporte a este cliente antes de continuar.',
    });
  });
  it('super admin com acesso de suporte aberto passa', async () => {
    banco.tabela.profiles = { tenant_id: 'dono', role: 'SAAS_ADMIN' };
    banco.rpc.fn_suporte_sessao_vigente = true;
    expect(await acesso()).toBeNull();
  });
  it('super admin sem o segundo fator é recusado, mesmo com suporte aberto', async () => {
    banco.tabela.profiles = { tenant_id: 'dono', role: 'SAAS_ADMIN' };
    banco.rpc = { fn_pode_modulo: false, fn_suporte_sessao_vigente: true };
    expect((await acesso())?.status).toBe(403);
  });
  it('administrador do próprio cliente passa; o de outra empresa não', async () => {
    banco.tabela.profiles = { tenant_id: T, role: 'ADMIN' };
    expect(await acesso()).toBeNull();
    banco.tabela.profiles = { tenant_id: 'outra', role: 'ADMIN' };
    banco.rpc.fn_suporte_sessao_vigente = true;
    expect((await acesso())?.status).toBe(403);
  });
});

describe('contratar com mensalidade vencida (SAAS-03)', () => {
  it('recusa com 409 e não grava nada', async () => {
    const { iniciarCobrancaDePlano } =
      await import('../../supabase/functions/_shared/cobranca-edge.ts');
    banco.tabela = {
      profiles: { tenant_id: T, role: 'ADMIN' },
      tenants: { id: T, nome: 'ZZ', document: '11222333000181', settings: {}, gateway_ids: {} },
      saas_plans: { id: 'p1', name: 'Plano Cria', price: 197, is_public: true },
    };
    banco.rpc.fn_tenant_dias_em_atraso = 8;
    const r = await iniciarCobrancaDePlano(
      pedido({ tenant_id: T, plan_id: 'p1', forma: 'pix' }),
      'assinatura',
      'plan_id'
    );
    expect(r.status).toBe(409);
    expect((await r.json()).error).toMatch(/mensalidade em atraso/);
    expect(banco.gravou).toEqual([]);
  });
});
