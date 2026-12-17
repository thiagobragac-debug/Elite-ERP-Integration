import { describe, it, expect, vi, beforeEach } from 'vitest';

const rpc = vi.fn();
const invoke = vi.fn();
vi.mock('./supabase', () => ({
  supabase: {
    rpc: (...a: unknown[]) => rpc(...a),
    functions: { invoke: (...a: unknown[]) => invoke(...a) },
  },
}));

import { acessoSuporteVigenteNoServidor, convidarAdminDaDemo } from './suporteAcesso';

describe('acessoSuporteVigenteNoServidor', () => {
  beforeEach(() => {
    rpc.mockReset();
  });

  it('pergunta ao servidor pelo cliente do acesso', async () => {
    rpc.mockResolvedValue({ data: true, error: null });
    expect(await acessoSuporteVigenteNoServidor('t1')).toBe(true);
    expect(rpc).toHaveBeenCalledWith('fn_suporte_sessao_vigente', { p_tenant_id: 't1' });
  });

  it('derruba o acesso só quando o servidor diz false', async () => {
    rpc.mockResolvedValue({ data: false, error: null });
    expect(await acessoSuporteVigenteNoServidor('t1')).toBe(false);
  });

  it('erro de rede não derruba o acesso (o RLS segue negando o que não vale)', async () => {
    rpc.mockResolvedValue({ data: null, error: { message: 'rede' } });
    expect(await acessoSuporteVigenteNoServidor('t1')).toBe(true);
    rpc.mockImplementation(() => {
      throw new Error('offline');
    });
    expect(await acessoSuporteVigenteNoServidor('t1')).toBe(true);
  });
});

describe('convidarAdminDaDemo', () => {
  beforeEach(() => {
    rpc.mockReset();
    invoke.mockReset();
    localStorage.clear();
  });

  it('abre o acesso de suporte, convida como administrador e fecha o acesso', async () => {
    rpc.mockResolvedValue({ data: { inicio: 'a', expira_em: 'b' }, error: null });
    invoke.mockResolvedValue({ data: { ok: true }, error: null });
    const r = await convidarAdminDaDemo('t1', ' Maria@Fazenda.com ', 'Fazenda Demo');
    expect(r).toEqual({ ok: true });
    expect(rpc).toHaveBeenNthCalledWith(1, 'fn_suporte_iniciar_acesso', {
      p_tenant_id: 't1',
      p_motivo: expect.stringContaining('demonstração'),
    });
    expect(invoke).toHaveBeenCalledWith('admin-invite-user', {
      body: expect.objectContaining({
        email: 'maria@fazenda.com',
        tenant_id: 't1',
        role: 'ADMIN',
      }),
    });
    expect(rpc).toHaveBeenLastCalledWith('fn_suporte_encerrar_acesso', {
      p_tenant_id: 't1',
      p_origem: 'manual',
    });
  });

  it('devolve a mensagem do servidor e ainda fecha o acesso', async () => {
    rpc.mockResolvedValue({ data: {}, error: null });
    invoke.mockResolvedValue({ data: { error: 'E-mail inválido.' }, error: null });
    const r = await convidarAdminDaDemo('t1', 'x', 'Demo');
    expect(r).toEqual({ ok: false, mensagem: 'E-mail inválido.' });
    expect(rpc).toHaveBeenLastCalledWith('fn_suporte_encerrar_acesso', expect.anything());
  });

  it('não convida se o acesso de suporte não abrir, e não lança', async () => {
    rpc.mockResolvedValue({ data: null, error: { message: 'negado', code: '42501' } });
    const r = await convidarAdminDaDemo('t1', 'a@b.com', 'Demo');
    expect(r.ok).toBe(false);
    expect(invoke).not.toHaveBeenCalled();
    expect(rpc).toHaveBeenCalledTimes(1);
  });
});
