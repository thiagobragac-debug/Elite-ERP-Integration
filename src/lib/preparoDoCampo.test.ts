import { beforeEach, describe, expect, it, vi } from 'vitest';

const m = vi.hoisted(() => ({
  salvos: new Map<string, { savedAt: string; data: any }>(),
  geracao: 0,
  semSinal: false,
  sessao: {} as object | null,
  preparar: vi.fn(),
}));
vi.mock('./offlineCache', () => ({
  cacheGet: async (k: string) => m.salvos.get(k) ?? null,
  cacheSet: async (k: string, data: unknown) => {
    m.salvos.set(k, { savedAt: new Date().toISOString(), data });
  },
  geracaoDoCache: () => m.geracao,
}));
vi.mock('./conexao', () => ({ semSinalAgora: () => m.semSinal }));
vi.mock('./supabase', () => ({
  supabase: { auth: { getSession: async () => ({ data: { session: m.sessao } }) } },
}));
vi.mock('./modoCampo', () => ({ prepararParaCampo: m.preparar }));

const ctx = { tenantId: 't1', farmId: 'f1', isGlobalMode: false, applyFarmFilter: (q: any) => q };
const item = (lista: string, ok = true) => ({ tarefa: 'Pesagem', lista, ok, quantidade: 1 });

/** Cada teste com o módulo novo: a espera entre tentativas fica guardada nele. */
const carregar = () => {
  vi.resetModules();
  return import('./preparoDoCampo');
};

describe('preparo do campo sozinho', () => {
  beforeEach(() => {
    vi.useFakeTimers({ toFake: ['Date'] });
    vi.setSystemTime(new Date('2026-12-24T15:00:00Z'));
    m.salvos.clear();
    m.geracao = 0;
    m.semSinal = false;
    m.sessao = {};
    m.preparar.mockReset().mockResolvedValue([item('Lotes')]);
  });

  it('renova o que falta, o que passou de 4 horas e o que é de outro dia', async () => {
    const p = await carregar();
    expect(await p.precisaPreparar('t1', 'f1')).toBe(true);
    await p.prepararAgora(ctx);
    expect(await p.precisaPreparar('t1', 'f1')).toBe(false);
    // outra fazenda tem a sua própria cópia
    expect(await p.precisaPreparar('t1', 'f2')).toBe(true);
    vi.setSystemTime(new Date('2026-12-24T19:01:00Z'));
    expect(await p.precisaPreparar('t1', 'f1')).toBe(true);
    // 23:30 e 00:10 em Brasília: menos de 4 horas, mas o quadro do cocho é de outro dia
    vi.setSystemTime(new Date('2026-12-25T02:30:00Z'));
    await p.prepararAgora(ctx);
    vi.setSystemTime(new Date('2026-12-25T03:10:00Z'));
    expect(await p.precisaPreparar('t1', 'f1')).toBe(true);
  });

  it('lista que faltou fica anotada e só é tentada de novo depois da espera', async () => {
    const p = await carregar();
    m.preparar.mockResolvedValue([item('Lotes'), item('Animais', false)]);
    await p.prepararAgora(ctx);
    expect((await p.lerPreparo('t1', 'f1'))?.data).toEqual({
      total: 2,
      falhas: ['Pesagem · Animais'],
    });
    expect(await p.precisaPreparar('t1', 'f1')).toBe(false);
    vi.setSystemTime(new Date('2026-12-24T15:16:00Z'));
    expect(await p.precisaPreparar('t1', 'f1')).toBe(true);
  });

  it('sair da conta no meio não deixa a cópia marcada como pronta', async () => {
    const p = await carregar();
    m.preparar.mockImplementation(async (c: any) => {
      expect(c.continuar()).toBe(true);
      m.geracao += 1;
      expect(c.continuar()).toBe(false);
      return [item('Lotes')];
    });
    await p.prepararAgora(ctx);
    expect(m.salvos.size).toBe(0);
  });

  it('sinal que cai no meio: não marca como pronto e tenta assim que voltar', async () => {
    const p = await carregar();
    m.preparar.mockImplementation(async () => {
      m.semSinal = true;
      return [item('Lotes', false)];
    });
    await p.prepararAgora(ctx);
    expect(m.salvos.size).toBe(0);
    expect(await p.precisaPreparar('t1', 'f1')).toBe(true);
  });

  it('sessão vencida não baixa: o servidor devolveria listas vazias por cima da cópia boa', async () => {
    const p = await carregar();
    m.sessao = null;
    await p.prepararAgora(ctx);
    expect(m.preparar).not.toHaveBeenCalled();
  });

  it('um preparo por vez', async () => {
    const p = await carregar();
    await Promise.all([p.prepararAgora(ctx), p.prepararAgora(ctx)]);
    expect(m.preparar).toHaveBeenCalledTimes(1);
  });
});
