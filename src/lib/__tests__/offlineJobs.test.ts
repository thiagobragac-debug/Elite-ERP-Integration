import { describe, it, expect, vi } from 'vitest';
import {
  buildJob,
  classifyError,
  createMemoryStore,
  JobRejectedError,
  processQueue,
  submitOrQueue,
  withTimeout,
  reopenJob,
  discardJob,
  type JobHandlers,
  type JobOutcome,
} from '../offlineJobs';

const base = (label = 'x', userId = 'u1') => ({ userId, tenantId: 't1', label, payload: { n: 1 } });

describe('classifyError', () => {
  it('trata falha de rede como "network"', () => {
    expect(classifyError(new TypeError('Failed to fetch'))).toBe('network');
    expect(classifyError(new Error('timeout: sem resposta do servidor'))).toBe('network');
    expect(classifyError({ name: 'AbortError' })).toBe('network');
  });
  it('trata 5xx/408/429/0 como "network"', () => {
    expect(classifyError({ message: 'x' }, 503)).toBe('network');
    expect(classifyError({ message: 'x' }, 408)).toBe('network');
    expect(classifyError({ message: 'x' }, 429)).toBe('network');
    expect(classifyError({ message: 'x' }, 0)).toBe('network');
  });
  it('trata sessão expirada como "auth"', () => {
    expect(classifyError({ message: 'JWT expired', code: 'PGRST301' }, 401)).toBe('auth');
    expect(classifyError({ message: 'invalid JWT' })).toBe('auth');
  });
  it('trata erro do Postgres/validação como "rejected", mesmo com texto parecido com rede', () => {
    expect(classifyError({ code: '23505', message: 'duplicate key' }, 409)).toBe('rejected');
    expect(classifyError({ code: 'P0001', message: 'Peso inválido' }, 400)).toBe('rejected');
    expect(classifyError({ code: '42501', message: 'timeout na permissão' }, 403)).toBe('rejected');
  });
});

describe('withTimeout', () => {
  it('rejeita quando a promessa não responde a tempo', async () => {
    vi.useFakeTimers();
    const p = withTimeout(new Promise(() => {}), 100);
    const assertion = expect(p).rejects.toThrow(/timeout/);
    await vi.advanceTimersByTimeAsync(150);
    await assertion;
    vi.useRealTimers();
  });
  it('devolve o valor quando responde', async () => {
    await expect(withTimeout(Promise.resolve(7), 1000)).resolves.toBe(7);
  });
});

describe('submitOrQueue', () => {
  it('online + sucesso: grava direto, nada na fila', async () => {
    const store = createMemoryStore();
    const handlers: JobHandlers = { pesagens_insert: async () => ({ type: 'done' }) };
    const r = await submitOrQueue(buildJob('pesagens_insert', base()), {
      store,
      handlers,
      isOnline: () => true,
    });
    expect(r).toBe('saved');
    expect(await store.list()).toHaveLength(0);
  });

  it('offline: guarda sem nem tentar enviar', async () => {
    const store = createMemoryStore();
    const handler = vi.fn(async (): Promise<JobOutcome> => ({ type: 'done' }));
    const r = await submitOrQueue(buildJob('pesagens_insert', base()), {
      store,
      handlers: { pesagens_insert: handler },
      isOnline: () => false,
    });
    expect(r).toBe('queued');
    expect(handler).not.toHaveBeenCalled();
    const [job] = await store.list();
    expect(job.sentOnce).toBe(false);
    expect(job.state).toBe('pending');
  });

  it('"online" mas a rede falha: guarda e marca que o envio pode ter saído', async () => {
    const store = createMemoryStore();
    const handlers: JobHandlers = {
      health_event: async () => ({ type: 'retry', reason: 'Sem conexão', sent: true }),
    };
    const r = await submitOrQueue(buildJob('health_event', base()), {
      store,
      handlers,
      isOnline: () => true,
    });
    expect(r).toBe('queued');
    const [job] = await store.list();
    expect(job.sentOnce).toBe(true);
    expect(job.attempts).toBe(1);
  });

  it('recusa do servidor: lança erro com o motivo e NÃO guarda na fila', async () => {
    const store = createMemoryStore();
    const handlers: JobHandlers = {
      pesagens_insert: async () => ({ type: 'rejected', message: 'Peso inválido' }),
    };
    await expect(
      submitOrQueue(buildJob('pesagens_insert', base()), { store, handlers, isOnline: () => true })
    ).rejects.toThrow(JobRejectedError);
    expect(await store.list()).toHaveLength(0);
  });

  it('exceção inesperada do executor vira fila (nunca perde o dado)', async () => {
    const store = createMemoryStore();
    const handlers: JobHandlers = {
      pesagens_insert: async () => {
        throw new Error('boom');
      },
    };
    expect(
      await submitOrQueue(buildJob('pesagens_insert', base()), {
        store,
        handlers,
        isOnline: () => true,
      })
    ).toBe('queued');
    expect(await store.list()).toHaveLength(1);
  });
});

describe('processQueue', () => {
  const seed = async (store: ReturnType<typeof createMemoryStore>) => {
    const a = { ...buildJob('pesagens_insert', base('A')), createdAt: '2026-12-07T10:00:00.000Z' };
    const b = { ...buildJob('pesagens_insert', base('B')), createdAt: '2026-12-07T10:01:00.000Z' };
    const c = { ...buildJob('pesagens_insert', base('C')), createdAt: '2026-12-07T10:02:00.000Z' };
    await store.put(c);
    await store.put(a);
    await store.put(b);
    return { a, b, c };
  };

  it('envia em ordem de criação e esvazia a fila', async () => {
    const store = createMemoryStore();
    await seed(store);
    const ordem: string[] = [];
    const handlers: JobHandlers = {
      pesagens_insert: async (j) => {
        ordem.push(j.label);
        return { type: 'done' };
      },
    };
    const r = await processQueue('u1', { store, handlers });
    expect(ordem).toEqual(['A', 'B', 'C']);
    expect(r.done).toBe(3);
    expect(await store.list()).toHaveLength(0);
  });

  it('para na primeira falha de rede e mantém o restante pendente (sem descartar)', async () => {
    const store = createMemoryStore();
    await seed(store);
    const chamados: string[] = [];
    const handlers: JobHandlers = {
      pesagens_insert: async (j) => {
        chamados.push(j.label);
        return j.label === 'B'
          ? { type: 'retry', reason: 'Sem conexão', sent: true }
          : { type: 'done' };
      },
    };
    const r = await processQueue('u1', { store, handlers });
    expect(chamados).toEqual(['A', 'B']);
    expect(r).toMatchObject({ done: 1, stillPending: 2 });
    const restantes = (await store.list()).map((j) => j.label).sort();
    expect(restantes).toEqual(['B', 'C']);
    const b = (await store.list()).find((j) => j.label === 'B')!;
    expect(b.sentOnce).toBe(true);
    expect(b.attempts).toBe(1);
  });

  it('nunca descarta por excesso de tentativas', async () => {
    const store = createMemoryStore();
    await store.put({ ...buildJob('pesagens_insert', base('A')), attempts: 500 });
    const handlers: JobHandlers = {
      pesagens_insert: async () => ({ type: 'retry', reason: 'Sem conexão', sent: false }),
    };
    await processQueue('u1', { store, handlers });
    const [j] = await store.list();
    expect(j.attempts).toBe(501);
  });

  it('recusa do servidor deixa o item "recusado" e segue para os demais', async () => {
    const store = createMemoryStore();
    await seed(store);
    const handlers: JobHandlers = {
      pesagens_insert: async (j) =>
        j.label === 'A' ? { type: 'rejected', message: 'Animal não existe' } : { type: 'done' },
    };
    const r = await processQueue('u1', { store, handlers });
    expect(r).toMatchObject({ done: 2, rejected: 1 });
    const [rest] = await store.list();
    expect(rest.state).toBe('rejected');
    expect(rest.error).toBe('Animal não existe');

    // recusado não é reenviado sozinho
    const handler = vi.fn(async (): Promise<JobOutcome> => ({ type: 'done' }));
    await processQueue('u1', { store, handlers: { pesagens_insert: handler } });
    expect(handler).not.toHaveBeenCalled();

    // ...mas o usuário pode reabrir e então vai
    await reopenJob(rest.id, store);
    await processQueue('u1', { store, handlers: { pesagens_insert: handler } });
    expect(handler).toHaveBeenCalledTimes(1);
    expect(await store.list()).toHaveLength(0);
  });

  it('só envia trabalhos do usuário logado', async () => {
    const store = createMemoryStore();
    await store.put(buildJob('pesagens_insert', base('de-outro', 'u2')));
    const handler = vi.fn(async (): Promise<JobOutcome> => ({ type: 'done' }));
    const r = await processQueue('u1', { store, handlers: { pesagens_insert: handler } });
    expect(handler).not.toHaveBeenCalled();
    expect(r.skippedOtherUser).toBe(1);
    expect(await store.list()).toHaveLength(1);
  });

  it('sem usuário logado não faz nada', async () => {
    const store = createMemoryStore();
    await store.put(buildJob('pesagens_insert', base()));
    const handler = vi.fn(async (): Promise<JobOutcome> => ({ type: 'done' }));
    await processQueue(null, { store, handlers: { pesagens_insert: handler } });
    expect(handler).not.toHaveBeenCalled();
  });

  it('duas execuções simultâneas não enviam o mesmo trabalho duas vezes', async () => {
    const store = createMemoryStore();
    await store.put(buildJob('pesagens_insert', base('A')));
    let release: () => void = () => {};
    const gate = new Promise<void>((r) => {
      release = r;
    });
    const handler = vi.fn(async (): Promise<JobOutcome> => {
      await gate;
      return { type: 'done' };
    });
    const p1 = processQueue('u1', { store, handlers: { pesagens_insert: handler } });
    const p2 = processQueue('u1', { store, handlers: { pesagens_insert: handler } });
    await new Promise<void>((r) => {
      setTimeout(r, 10);
    });
    release();
    await Promise.all([p1, p2]);
    expect(handler).toHaveBeenCalledTimes(1);
  });

  it('descartar remove o item da fila', async () => {
    const store = createMemoryStore();
    const j = buildJob('pesagens_insert', base());
    await store.put(j);
    await discardJob(j.id, store);
    expect(await store.list()).toHaveLength(0);
  });
});
