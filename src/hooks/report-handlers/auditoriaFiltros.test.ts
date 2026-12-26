import { beforeEach, describe, expect, it, vi } from 'vitest';

const chamadas: { tabela: string; metodo: string; args: unknown[] }[] = [];
vi.mock('../../lib/supabase', () => ({
  supabase: {
    from: (tabela: string) => {
      const q: Record<string, unknown> = {};
      const eu: unknown = new Proxy(q, {
        get: (_, metodo: string) =>
          metodo === 'then'
            ? (ok: (v: unknown) => unknown) =>
                Promise.resolve({
                  data: tabela === 'profiles' ? [{ id: 'u1' }] : [],
                  count: 0,
                  error: null,
                }).then(ok)
            : (...args: unknown[]) => {
                chamadas.push({ tabela, metodo, args });
                return eu;
              },
      });
      return eu;
    },
  },
}));

import { auditLogs } from './governanca';
import modal from '../../pages/Admin/components/AuditLog/AuditFilterModal.tsx?raw';

const comFiltro = (f: Record<string, string>) =>
  auditLogs('t1', undefined as never, 1, 25, {
    action: 'ALL',
    module: 'ALL',
    user: '',
    dateStart: '',
    dateEnd: '',
    ...f,
  } as never);

describe('filtros da auditoria', () => {
  beforeEach(() => {
    chamadas.length = 0;
  });

  it('o usuário escolhido filtra por nome, e-mail do perfil e e-mail guardado no registro', async () => {
    await comFiltro({ user: 'maria (campo)' });
    const doLog = chamadas.find((c) => c.tabela === 'audit_logs' && c.metodo === 'or');
    expect(doLog?.args[0]).toBe('user_email.ilike.%maria  campo%,user_id.in.(u1)');
  });

  it('todo filtro da janela muda a consulta', async () => {
    const daJanela = new Set([...modal.matchAll(/\.\.\.filters, (\w+):/g)].map((m) => m[1]));
    expect(daJanela.size).toBeGreaterThan(3);
    await comFiltro({});
    const semFiltro = JSON.stringify(chamadas);
    for (const campo of daJanela) {
      chamadas.length = 0;
      await comFiltro({ [campo]: campo.startsWith('date') ? '2026-12-01' : 'X' });
      expect(JSON.stringify(chamadas), campo).not.toBe(semFiltro);
    }
  });
});
