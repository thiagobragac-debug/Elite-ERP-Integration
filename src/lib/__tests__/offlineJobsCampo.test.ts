import { describe, it, expect, vi, beforeEach } from 'vitest';

type Resp = { data?: unknown; error: { message?: string; code?: string } | null; status?: number };

const state = {
  rpcResponses: [] as Resp[],
  rpcCalls: [] as { name: string; args: Record<string, unknown> }[],
  insertResponses: [] as Resp[],
  inserted: [] as unknown[],
};

vi.mock('../supabase', () => ({
  supabase: {
    from: () => ({
      insert: (row: unknown) => {
        state.inserted.push(row);
        return Promise.resolve(state.insertResponses.shift() ?? { error: null });
      },
    }),
    rpc: (name: string, args: Record<string, unknown>) => {
      state.rpcCalls.push({ name, args });
      return Promise.resolve(state.rpcResponses.shift() ?? { error: null });
    },
    auth: { getSession: async () => ({ data: { session: { user: { id: 'u1' } } } }) },
  },
}));

import {
  executarAssociarLote,
  executarBaixaAnimais,
  executarCadastroAnimal,
  executarCastracao,
  executarDesmama,
  executarLeituraCocho,
  executarSobraTrato,
  executarMoverPastoAnimais,
  executarMoverPastoLote,
  jobHandlers,
  novaChave,
} from '../offlineJobHandlers';
import {
  buildJob,
  createMemoryStore,
  enqueueJob,
  processQueue,
  submitOrQueue,
  type JobKind,
} from '../offlineJobs';

const job = (kind: JobKind, payload: unknown, dedupeKey?: string) =>
  buildJob(kind, { userId: 'u1', tenantId: 't1', label: 'x', payload, dedupeKey });

beforeEach(() => {
  state.rpcResponses = [];
  state.rpcCalls = [];
  state.insertResponses = [];
  state.inserted = [];
});

describe('fila: mesma chave guarda uma vez só', () => {
  it('submitOrQueue sem sinal duas vezes com a mesma chave = um trabalho na fila', async () => {
    const store = createMemoryStore();
    const deps = { store, handlers: jobHandlers, isOnline: () => false };
    const r1 = await submitOrQueue(job('baixar_animais', {}, 'chave-1'), deps);
    const r2 = await submitOrQueue(job('baixar_animais', {}, 'chave-1'), deps);
    expect(r1).toBe('queued');
    expect(r2).toBe('queued');
    expect(await store.list()).toHaveLength(1);
  });

  it('chaves diferentes ficam as duas; mesma chave de outro usuário também', async () => {
    const store = createMemoryStore();
    const deps = { store, handlers: jobHandlers, isOnline: () => false };
    await submitOrQueue(job('baixar_animais', {}, 'a'), deps);
    await submitOrQueue(job('baixar_animais', {}, 'b'), deps);
    await submitOrQueue(
      buildJob('baixar_animais', {
        userId: 'u2',
        tenantId: 't1',
        label: 'x',
        payload: {},
        dedupeKey: 'a',
      }),
      deps
    );
    expect(await store.list()).toHaveLength(3);
  });

  it('enqueueJob (tela que já tentou e falhou) também não duplica', async () => {
    const store = createMemoryStore();
    await enqueueJob(job('mover_pasto_animais', {}, 'k'), {
      sentOnce: true,
      reason: 'rede',
      store,
    });
    await enqueueJob(job('mover_pasto_animais', {}, 'k'), {
      sentOnce: true,
      reason: 'rede',
      store,
    });
    expect(await store.list()).toHaveLength(1);
  });

  it('sem chave (dedupeKey ausente) nada muda: cada trabalho é guardado', async () => {
    const store = createMemoryStore();
    await enqueueJob(job('remanejar_animais', {}), { sentOnce: false, reason: 'x', store });
    await enqueueJob(job('remanejar_animais', {}), { sentOnce: false, reason: 'x', store });
    expect(await store.list()).toHaveLength(2);
  });

  it('religou: o trabalho guardado sobe uma vez e sai da fila', async () => {
    const store = createMemoryStore();
    await enqueueJob(
      job(
        'baixar_animais',
        {
          chave: 'c1',
          tenantId: 't1',
          animalIds: ['a1'],
          tipo: 'MORTE',
          data: '2026-12-15',
          motivo: null,
          causa: 'timpanismo',
          pesoKg: null,
          valor: null,
          documento: null,
        },
        'c1'
      ),
      { sentOnce: false, reason: 'Sem conexão', store }
    );
    state.rpcResponses = [{ data: { baixados: 1, status: 'MORTO' }, error: null }];
    const r = await processQueue('u1', { store, handlers: jobHandlers });
    expect(r.done).toBe(1);
    expect(await store.list()).toHaveLength(0);
    expect(state.rpcCalls).toHaveLength(1);
    expect(state.rpcCalls[0].args.p_chave).toBe('c1');
  });
});

describe('executarBaixaAnimais', () => {
  const payload = {
    chave: 'b1',
    tenantId: 't1',
    animalIds: ['a1', 'a2'],
    tipo: 'MORTE',
    data: '2026-12-15',
    motivo: 'obs',
    causa: 'raio',
    pesoKg: null,
    valor: null,
    documento: null,
  };

  it('envia pela função com chave e conclui', async () => {
    state.rpcResponses = [{ data: { baixados: 2 }, error: null }];
    expect(await executarBaixaAnimais(job('baixar_animais', payload))).toEqual({ type: 'done' });
    expect(state.rpcCalls[0].name).toBe('rpc_baixar_animal_idem');
    expect(state.rpcCalls[0].args).toMatchObject({
      p_chave: 'b1',
      p_tipo: 'MORTE',
      p_causa: 'raio',
    });
  });

  it('migration ainda não aplicada: cai para a função original (sem p_chave)', async () => {
    state.rpcResponses = [
      { error: { code: 'PGRST202', message: 'Could not find the function' }, status: 404 },
      { data: { baixados: 2 }, error: null },
    ];
    expect(await executarBaixaAnimais(job('baixar_animais', payload))).toEqual({ type: 'done' });
    expect(state.rpcCalls.map((c) => c.name)).toEqual([
      'rpc_baixar_animal_idem',
      'rpc_baixar_animal',
    ]);
    expect(state.rpcCalls[1].args).not.toHaveProperty('p_chave');
  });

  it('recusa do servidor (regra) = recusado; rede = pendente', async () => {
    state.rpcResponses = [
      { error: { code: 'P0001', message: 'Informe a causa da morte' }, status: 400 },
    ];
    expect(await executarBaixaAnimais(job('baixar_animais', payload))).toMatchObject({
      type: 'rejected',
      message: 'Informe a causa da morte',
    });
    state.rpcResponses = [{ error: { message: 'Failed to fetch' }, status: 0 }];
    expect(await executarBaixaAnimais(job('baixar_animais', payload))).toMatchObject({
      type: 'retry',
      sent: true,
    });
  });
});

describe('troca de pasto, associação a lote', () => {
  it('mover animais de pasto: usa a chave e trata success=false como recusado', async () => {
    const p = {
      chave: 'm1',
      tenantId: 't1',
      animalIds: ['a1'],
      pastoOrigem: 'p1',
      pastoDestino: 'p2',
      data: '2026-12-15',
      motivo: 'rodízio',
    };
    state.rpcResponses = [{ data: { success: true, movidos: 1 }, error: null }];
    expect(await executarMoverPastoAnimais(job('mover_pasto_animais', p))).toEqual({
      type: 'done',
    });
    expect(state.rpcCalls[0].name).toBe('mover_animais_de_pasto');
    expect(state.rpcCalls[0].args).toMatchObject({ p_chave: 'm1', p_pasto_destino: 'p2' });
    state.rpcResponses = [{ data: { success: false, error: 'Pasto em reforma.' }, error: null }];
    expect(await executarMoverPastoAnimais(job('mover_pasto_animais', p))).toMatchObject({
      type: 'rejected',
      message: 'Pasto em reforma.',
    });
  });

  it('mover lote de pasto: função com chave; success=false recusa', async () => {
    const p = { chave: 'l1', loteId: 'lt', pastoDestino: 'p2', data: '2026-12-15', motivo: 'x' };
    state.rpcResponses = [{ data: { success: true, movidos: 3 }, error: null }];
    expect(await executarMoverPastoLote(job('mover_pasto_lote', p))).toEqual({ type: 'done' });
    expect(state.rpcCalls[0].name).toBe('mover_lote_de_pasto_idem');
    state.rpcResponses = [
      { data: { success: false, error: 'O lote já está nesse pasto.' }, error: null },
    ];
    expect(await executarMoverPastoLote(job('mover_pasto_lote', p))).toMatchObject({
      type: 'rejected',
    });
  });

  it('associar a lote: função com chave', async () => {
    const p = {
      chave: 'as1',
      animalIds: ['a1'],
      loteDestinoId: 'lt',
      data: '2026-12-15',
      motivo: 'x',
      tenantId: 't1',
      userId: 'u1',
    };
    state.rpcResponses = [{ data: { success: true, assigned: 1 }, error: null }];
    expect(await executarAssociarLote(job('associar_lote', p))).toEqual({ type: 'done' });
    expect(state.rpcCalls[0].name).toBe('assign_animals_idem');
    expect(state.rpcCalls[0].args).toMatchObject({ p_chave: 'as1', p_target_lot_id: 'lt' });
  });
});

describe('cadastro de animal pelo id gerado no aparelho', () => {
  const row = { id: 'uuid-1', tenant_id: 't1', brinco: '123' };

  it('grava com o id do aparelho', async () => {
    expect(await executarCadastroAnimal(job('cadastrar_animal', { row }))).toEqual({
      type: 'done',
    });
    expect(state.inserted[0]).toMatchObject({ id: 'uuid-1' });
  });

  it('id repetido (chave primária) = já foi gravado: conta como feito', async () => {
    state.insertResponses = [
      {
        error: {
          code: '23505',
          message: 'duplicate key value violates unique constraint "animais_pkey"',
        },
      },
    ];
    expect(await executarCadastroAnimal(job('cadastrar_animal', { row }))).toEqual({
      type: 'done',
    });
  });

  it('brinco repetido de OUTRO animal = recusado com motivo', async () => {
    state.insertResponses = [
      {
        error: {
          code: '23505',
          message: 'duplicate key value violates unique constraint "ux_animais_brinco"',
        },
      },
    ];
    expect(await executarCadastroAnimal(job('cadastrar_animal', { row }))).toMatchObject({
      type: 'rejected',
    });
  });

  it('sem rede: continua pendente', async () => {
    state.insertResponses = [{ error: { message: 'Failed to fetch' }, status: 0 }];
    expect(await executarCadastroAnimal(job('cadastrar_animal', { row }))).toMatchObject({
      type: 'retry',
    });
  });
});

describe('novaChave', () => {
  it('gera chaves diferentes', () => {
    expect(novaChave()).not.toBe(novaChave());
  });
});

describe('REB-45: castração e desmama na fila', () => {
  it('castração envia pela função com chave e cai para a original se ela não existir', async () => {
    const payload = {
      chave: 'c1',
      tenantId: 't1',
      animalIds: ['a1'],
      data: '2026-12-15',
      metodo: 'CIRURGICA',
      observacao: null,
    };
    state.rpcResponses = [
      { error: { code: 'PGRST202', message: 'Could not find the function' }, status: 404 },
      { data: { castrados: 1 }, error: null },
    ];
    expect(await executarCastracao(job('castrar_animais', payload))).toEqual({ type: 'done' });
    expect(state.rpcCalls.map((c) => c.name)).toEqual([
      'rpc_registrar_castracao_idem',
      'rpc_registrar_castracao',
    ]);
    expect(state.rpcCalls[0].args).toMatchObject({ p_chave: 'c1', p_metodo: 'CIRURGICA' });
    expect(state.rpcCalls[1].args).not.toHaveProperty('p_chave');
  });

  it('desmama: pedido de confirmação do servidor vira recusa com o motivo', async () => {
    const payload = {
      chave: 'd1',
      tenantId: 't1',
      fazendaId: 'f1',
      data: '2026-12-15',
      itens: [{ animal_id: 'a1', peso: '190' }],
      loteDestinoId: null,
      forcar: false,
    };
    state.rpcResponses = [
      {
        error: { code: 'P0001', message: 'DESMAMA_CONFIRMAR: ZZ-1: 40 dias de idade' },
        status: 400,
      },
    ];
    expect(await executarDesmama(job('desmamar_bezerros', payload))).toMatchObject({
      type: 'rejected',
      message: expect.stringContaining('DESMAMA_CONFIRMAR'),
    });
    expect(state.rpcCalls[0].name).toBe('registrar_desmama_idem');
  });
});

describe('nutrição sem sinal (NUT-09)', () => {
  const nota = {
    chave: 'leitura:lt:2026-12-16:2026-12-16T06:00:00.000Z',
    tenantId: 't1',
    loteId: 'lt',
    data: '2026-12-16',
    nota: 2,
    ajustePct: -5,
    observacao: null,
    registradaEm: '2026-12-16T06:00:00.000Z',
  };

  it('leitura de cocho envia a hora em que a nota foi dada, não a do envio', async () => {
    expect(await executarLeituraCocho(job('leitura_cocho', nota))).toEqual({ type: 'done' });
    expect(state.rpcCalls[0].name).toBe('registrar_leitura_cocho');
    expect(state.rpcCalls[0].args).toMatchObject({
      p_lote_id: 'lt',
      p_nota: 2,
      p_registrada_em: '2026-12-16T06:00:00.000Z',
    });
  });

  it('servidor sem o parâmetro da hora: reenvia a mesma nota sem ele', async () => {
    state.rpcResponses = [
      { data: null, error: { code: 'PGRST202', message: 'Could not find the function' } },
      { data: 'id', error: null },
    ];
    expect(await executarLeituraCocho(job('leitura_cocho', nota))).toEqual({ type: 'done' });
    expect(state.rpcCalls).toHaveLength(2);
    expect(state.rpcCalls[1].args).not.toHaveProperty('p_registrada_em');
  });

  it('sem sinal a leitura fica para depois; recusa do servidor não repete', async () => {
    state.rpcResponses = [{ data: null, error: { message: 'Failed to fetch' }, status: 0 }];
    expect(await executarLeituraCocho(job('leitura_cocho', nota))).toMatchObject({ type: 'retry' });
    state.rpcResponses = [
      { data: null, error: { message: 'Lote não encontrado.', code: 'P0001' }, status: 400 },
    ];
    expect(await executarLeituraCocho(job('leitura_cocho', nota))).toMatchObject({
      type: 'rejected',
      message: 'Lote não encontrado.',
    });
  });

  it('sobra do trato: grava por cima; null limpa', async () => {
    const p = { chave: 's1', tenantId: 't1', tratoId: 'tr', sobraKg: 12.5 };
    expect(await executarSobraTrato(job('sobra_trato', p))).toEqual({ type: 'done' });
    expect(state.rpcCalls[0]).toMatchObject({
      name: 'registrar_sobra_trato',
      args: { p_trato_id: 'tr', p_sobra_kg: 12.5 },
    });
    expect(jobHandlers.sobra_trato).toBe(executarSobraTrato);
    expect(jobHandlers.leitura_cocho).toBe(executarLeituraCocho);
  });

  it('controle da égua: vai com a mesma chave, espera o sinal e não repete a recusa', async () => {
    const dados = { animal_id: 'e1', data: '2026-12-25', foliculo_mm: 38 };
    const nota = job('haras_controle', { chave: 'c1', dados });
    state.rpcResponses = [{ data: null, error: { message: 'Failed to fetch' }, status: 0 }];
    expect(await jobHandlers.haras_controle(nota)).toMatchObject({ type: 'retry' });
    state.rpcResponses = [
      { data: null, error: { message: 'Égua não encontrada.', code: 'P0001' }, status: 400 },
    ];
    expect(await jobHandlers.haras_controle(nota)).toMatchObject({
      type: 'rejected',
      message: 'Égua não encontrada.',
    });
    expect(state.rpcCalls[1]).toMatchObject({
      name: 'haras_controle_salvar',
      args: { p_chave: 'c1', p_dados: dados },
    });
  });
});
