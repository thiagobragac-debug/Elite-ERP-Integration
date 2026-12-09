import { describe, it, expect, vi, beforeEach } from 'vitest';

const rpc = vi.fn();
vi.mock('./supabase', () => ({ supabase: { rpc: (...a: unknown[]) => rpc(...a) } }));

import { acessoSuporteVigenteNoServidor } from './suporteAcesso';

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
