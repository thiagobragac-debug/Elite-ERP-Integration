import { describe, it, expect, vi, beforeEach } from 'vitest';

type Resp = { data?: unknown; error: { message?: string; code?: string } | null; status?: number };

const state = {
  insertResponses: [] as Resp[],
  inserted: [] as unknown[][],
  selectResponses: [] as Resp[],
  rpcResponses: [] as Resp[],
  rpcCalls: [] as unknown[],
};

vi.mock('../supabase', () => {
  const chain = (table: string) => {
    const q: Record<string, unknown> = {};
    const self = () => q;
    ['select', 'eq', 'is', 'gte', 'in'].forEach((m) => {
      q[m] = self;
    });
    q.insert = (rows: unknown[]) => {
      state.inserted.push(rows);
      return Promise.resolve(state.insertResponses.shift() ?? { error: null });
    };
    q.then = (res: (v: Resp) => unknown) =>
      Promise.resolve(state.selectResponses.shift() ?? { data: [], error: null }).then(res);
    void table;
    return q;
  };
  return {
    supabase: {
      from: (t: string) => chain(t),
      rpc: (name: string, args: unknown) => {
        state.rpcCalls.push({ name, args });
        return Promise.resolve(state.rpcResponses.shift() ?? { error: null });
      },
      auth: { getSession: async () => ({ data: { session: { user: { id: 'u1' } } } }) },
    },
  };
});

import {
  executarPesagens,
  executarManejoSanitario,
  executarTratoNutricao,
  executarReproducaoEvento,
  executarRemanejamento,
  salvarPesagens,
} from '../offlineJobHandlers';
import { buildJob } from '../offlineJobs';

const row = (animal: string, peso: number, data = '2026-12-07') => ({
  tenant_id: 't1',
  fazenda_id: 'f1',
  animal_id: animal,
  peso,
  data_pesagem: data,
});

const jobPesagens = (rows: ReturnType<typeof row>[]) =>
  buildJob('pesagens_insert', {
    userId: 'u1',
    tenantId: 't1',
    label: 'p',
    payload: { rows, brincos: { a1: '101' } },
  });

beforeEach(() => {
  state.insertResponses = [];
  state.inserted = [];
  state.selectResponses = [];
  state.rpcResponses = [];
  state.rpcCalls = [];
});

describe('executarPesagens', () => {
  it('insere e conclui', async () => {
    const out = await executarPesagens(jobPesagens([row('a1', 400)]));
    expect(out).toEqual({ type: 'done' });
    expect(state.inserted).toHaveLength(1);
  });

  it('erro de rede: tenta de novo mais tarde, marcando que pode ter saído', async () => {
    state.insertResponses = [{ error: { message: 'Failed to fetch' }, status: 0 }];
    const out = await executarPesagens(jobPesagens([row('a1', 400)]));
    expect(out).toMatchObject({ type: 'retry', sent: true });
  });

  it('recusa de validação não é reenviada', async () => {
    state.insertResponses = [
      { error: { code: '23514', message: 'peso fora da faixa' }, status: 400 },
    ];
    const out = await executarPesagens(jobPesagens([row('a1', 400)]));
    expect(out).toMatchObject({ type: 'rejected', message: 'peso fora da faixa' });
  });

  it('duplicidade com o MESMO peso = envio anterior chegou ao servidor: conclui sem reinserir', async () => {
    state.insertResponses = [{ error: { code: '23505', message: 'duplicate key' }, status: 409 }];
    state.selectResponses = [{ data: [{ animal_id: 'a1', peso: 400 }], error: null }];
    const out = await executarPesagens(jobPesagens([row('a1', 400)]));
    expect(out).toEqual({ type: 'done' });
    expect(state.inserted).toHaveLength(1); // só a tentativa original
  });

  it('duplicidade com peso DIFERENTE: recusa explicando, sem sobrescrever', async () => {
    state.insertResponses = [{ error: { code: '23505', message: 'duplicate key' }, status: 409 }];
    state.selectResponses = [{ data: [{ animal_id: 'a1', peso: 380 }], error: null }];
    const out = await executarPesagens(jobPesagens([row('a1', 400)]));
    expect(out.type).toBe('rejected');
    expect((out as { message: string }).message).toMatch(/#101.*380.*400/);
    expect(state.inserted).toHaveLength(1);
  });

  it('lote parcialmente gravado: reenvia só o que falta', async () => {
    state.insertResponses = [
      { error: { code: '23505', message: 'duplicate key' }, status: 409 },
      { error: null },
    ];
    state.selectResponses = [{ data: [{ animal_id: 'a1', peso: 400 }], error: null }];
    const out = await executarPesagens(jobPesagens([row('a1', 400), row('a2', 410)]));
    expect(out).toEqual({ type: 'done' });
    expect(state.inserted).toHaveLength(2);
    expect((state.inserted[1] as { animal_id: string }[]).map((r) => r.animal_id)).toEqual(['a2']);
  });

  it('falha de rede ao reconciliar: continua pendente', async () => {
    state.insertResponses = [{ error: { code: '23505', message: 'duplicate key' }, status: 409 }];
    state.selectResponses = [{ data: null, error: { message: 'Failed to fetch' }, status: 0 }];
    const out = await executarPesagens(jobPesagens([row('a1', 400)]));
    expect(out.type).toBe('retry');
  });
});

describe('executarManejoSanitario', () => {
  const item = { animal_id: 'a1', titulo: 'Vacina', data_manejo: '2026-12-07', produto_id: 'p1' };
  const jobSan = (over: Partial<ReturnType<typeof buildJob>> = {}) => ({
    ...buildJob('health_event', {
      userId: 'u1',
      tenantId: 't1',
      label: 's',
      payload: { itens: [item, { ...item, animal_id: 'a2' }], tenantId: 't1', fazendaId: 'f1' },
    }),
    ...over,
  });

  it('primeiro envio: chama a RPC uma vez, sem consultar o banco', async () => {
    const out = await executarManejoSanitario(jobSan());
    expect(out).toEqual({ type: 'done' });
    expect(state.rpcCalls).toHaveLength(1);
  });

  it('reenvio após possível sucesso: já gravado → não chama a RPC de novo (estoque não baixa 2x)', async () => {
    state.selectResponses = [
      {
        data: [
          { animal_id: 'a1', titulo: 'Vacina', data_manejo: '2026-12-07', produto_id: 'p1' },
          { animal_id: 'a2', titulo: 'Vacina', data_manejo: '2026-12-07', produto_id: 'p1' },
        ],
        error: null,
      },
    ];
    const out = await executarManejoSanitario(jobSan({ sentOnce: true }));
    expect(out).toEqual({ type: 'done' });
    expect(state.rpcCalls).toHaveLength(0);
  });

  it('reenvio com gravação parcial: manda só os animais que faltam', async () => {
    state.selectResponses = [
      {
        data: [{ animal_id: 'a1', titulo: 'Vacina', data_manejo: '2026-12-07', produto_id: 'p1' }],
        error: null,
      },
    ];
    const out = await executarManejoSanitario(jobSan({ sentOnce: true }));
    expect(out).toEqual({ type: 'done' });
    expect(state.rpcCalls).toHaveLength(1);
    const { args } = state.rpcCalls[0] as { args: { p_payload: { animal_id: string }[] } };
    expect(args.p_payload.map((i) => i.animal_id)).toEqual(['a2']);
  });

  it('SAN-03: segundo lote do dia com o mesmo produto não é descartado no reenvio', async () => {
    // já existe no servidor o manejo do 1º lote: mesmo título, data e produto
    state.selectResponses = [
      { data: [{ titulo: 'Vacina', data_manejo: '2026-12-07', produto_id: 'p1' }], error: null },
    ];
    const lote2 = {
      titulo: 'Vacina',
      data_manejo: '2026-12-07',
      produto_id: 'p1',
      animal_ids: ['b1', 'b2'],
      client_uuid: '11111111-1111-4111-8111-111111111111',
    };
    const out = await executarManejoSanitario(
      jobSan({
        sentOnce: true,
        payload: { itens: [lote2], tenantId: 't1', fazendaId: 'f1' },
      })
    );
    expect(out).toEqual({ type: 'done' });
    // vai ao servidor, que reconhece o client_uuid e decide se já gravou
    expect(state.rpcCalls).toHaveLength(1);
  });

  it('RPC recusada (ex.: estoque insuficiente) vira "rejected"', async () => {
    state.rpcResponses = [
      { error: { code: 'P0001', message: 'Estoque insuficiente' }, status: 400 },
    ];
    const out = await executarManejoSanitario(jobSan());
    expect(out).toMatchObject({ type: 'rejected', message: 'Estoque insuficiente' });
  });

  it('falha de rede na RPC: pendente, marcando que pode ter saído', async () => {
    state.rpcResponses = [{ error: { message: 'Failed to fetch' }, status: 0 }];
    const out = await executarManejoSanitario(jobSan());
    expect(out).toMatchObject({ type: 'retry', sent: true });
  });
});

describe('salvarPesagens', () => {
  it('online e ok: grava direto sem usar a fila', async () => {
    const r = await salvarPesagens([row('a1', 400)]);
    expect(r).toBe('saved');
    expect(state.inserted).toHaveLength(1);
  });
});

describe('executarTratoNutricao', () => {
  const jobTrato = () =>
    buildJob('nutricao_trato', {
      userId: 'u1',
      tenantId: 't1',
      label: 't',
      payload: {
        payloads: [{ lote_id: 'l1' }],
        tenantId: 't1',
        fazendaId: 'f1',
        chave: 'chave-abc',
      },
    });

  it('reenvia com a MESMA chave de idempotência do primeiro envio', async () => {
    const out = await executarTratoNutricao(jobTrato());
    expect(out).toEqual({ type: 'done' });
    const call = state.rpcCalls[0] as { name: string; args: { p_idempotency_key: string } };
    expect(call.name).toBe('apply_nutrition_feed');
    expect(call.args.p_idempotency_key).toBe('chave-abc');
  });

  it('rede fora: continua pendente', async () => {
    state.rpcResponses = [{ error: { message: 'Failed to fetch' }, status: 0 }];
    expect(await executarTratoNutricao(jobTrato())).toMatchObject({ type: 'retry', sent: true });
  });

  it('recusa do servidor (ex.: estoque insuficiente) vira "rejected"', async () => {
    state.rpcResponses = [
      { error: { code: 'P0001', message: 'Estoque insuficiente' }, status: 400 },
    ];
    expect(await executarTratoNutricao(jobTrato())).toMatchObject({
      type: 'rejected',
      message: 'Estoque insuficiente',
    });
  });
});

describe('executarReproducaoEvento', () => {
  const job = () =>
    buildJob('reproducao_evento', {
      userId: 'u1',
      tenantId: 't1',
      label: 'r',
      payload: {
        reproPayload: { tipo_evento: 'IATF', data_evento: '2026-12-07' },
        animalId: 'a1',
        resultado: '',
        produtos: [],
        insertPayload: { tenant_id: 't1' },
        chave: 'repro:abc',
      },
    });

  it('reenvia com a MESMA chave e conclui', async () => {
    expect(await executarReproducaoEvento(job())).toEqual({ type: 'done' });
    const call = state.rpcCalls[0] as {
      name: string;
      args: { p_chave: string; p_animal_id: string };
    };
    expect(call.name).toBe('register_reproduction_event_idem');
    expect(call.args.p_chave).toBe('repro:abc');
    expect(call.args.p_animal_id).toBe('a1');
  });

  it('rede fora: continua pendente', async () => {
    state.rpcResponses = [{ error: { message: 'Failed to fetch' }, status: 0 }];
    expect(await executarReproducaoEvento(job())).toMatchObject({ type: 'retry', sent: true });
  });

  it('regra do servidor (matriz inapta) vira "rejected"', async () => {
    state.rpcResponses = [
      { error: { code: 'P0001', message: 'Não é possível lançar a inseminação' }, status: 400 },
    ];
    expect(await executarReproducaoEvento(job())).toMatchObject({ type: 'rejected' });
  });
});

describe('executarRemanejamento', () => {
  const job = () =>
    buildJob('remanejar_animais', {
      userId: 'u1',
      tenantId: 't1',
      label: 'm',
      payload: {
        animalIds: ['a1'],
        sourceLotId: 'l1',
        targetLotId: 'l2',
        date: '2026-12-07',
        motivo: 'Manejo',
        tenantId: 't1',
        userId: 'u1',
        gtaConfirmada: false,
        chave: 'remanejar:abc',
      },
    });

  it('reenvia com a MESMA chave e conclui', async () => {
    state.rpcResponses = [{ data: { success: true, transferred: 1 }, error: null }];
    expect(await executarRemanejamento(job())).toEqual({ type: 'done' });
    const call = state.rpcCalls[0] as {
      name: string;
      args: { p_chave: string; p_target_lot_id: string };
    };
    expect(call.name).toBe('relocate_animals_idem');
    expect(call.args.p_chave).toBe('remanejar:abc');
    expect(call.args.p_target_lot_id).toBe('l2');
  });

  it('success=false sem exceção (ex.: GTA) vira "rejected" com a mensagem', async () => {
    state.rpcResponses = [{ data: { success: false, error: 'Confirme a GTA.' }, error: null }];
    expect(await executarRemanejamento(job())).toMatchObject({
      type: 'rejected',
      message: 'Confirme a GTA.',
    });
  });

  it('rede fora: continua pendente', async () => {
    state.rpcResponses = [{ error: { message: 'Failed to fetch' }, status: 0 }];
    expect(await executarRemanejamento(job())).toMatchObject({ type: 'retry', sent: true });
  });
});
