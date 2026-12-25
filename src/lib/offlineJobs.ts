/**
 * Fila de trabalhos offline do curral (pesagem e manejo sanitário).
 *
 * Por que não uma fila genérica (upsert por tabela), como a que existia até o Lote 13?
 *  - o curral grava por INSERT/RPC com validação no servidor (peso, data, estoque), e um
 *    upsert cego passaria por cima disso;
 *  - ela descartava a operação em silêncio após 5 falhas — para dado de campo isso é perda.
 *
 * Regras desta fila:
 *  1. NUNCA descarta sozinha. Falha de rede (ou sessão expirada) = continua pendente;
 *     recusa do servidor (validação) = fica "recusada", visível, até o usuário decidir.
 *  2. Idempotência sem coluna nova: cada executor reconcilia com o banco antes de reenviar
 *     (índice único de pesagem; manejo procurado por animal+data+título+produto criado depois
 *     do trabalho), porque a resposta pode ter se perdido depois de o servidor gravar.
 *  3. Um trabalho só roda para o usuário que o criou.
 *  4. Execução em ordem de criação e sob trava (várias abas não processam ao mesmo tempo).
 */
import { get, set, del, keys, createStore } from 'idb-keyval';

export type JobKind =
  | 'pesagens_insert'
  | 'health_event'
  | 'nutricao_trato'
  | 'reproducao_evento'
  | 'remanejar_animais'
  | 'baixar_animais'
  | 'mover_pasto_animais'
  | 'mover_pasto_lote'
  | 'associar_lote'
  | 'cadastrar_animal'
  | 'castrar_animais'
  | 'desmamar_bezerros'
  | 'leitura_cocho'
  | 'sobra_trato'
  | 'haras_controle';

export interface OfflineJob<P = unknown> {
  id: string;
  kind: JobKind;
  userId: string;
  tenantId: string;
  /** Texto curto para a lista de pendências (ex.: "12 pesagens · 07/12/2026"). */
  label: string;
  /**
   * Chave de idempotência do lançamento (a mesma enviada ao servidor). Guardar duas vezes um trabalho
   * com a mesma chave (mesmo usuário) mantém só um: duplo clique / reenvio da tela não duplica na fila.
   */
  dedupeKey?: string;
  payload: P;
  createdAt: string;
  /** Tentativas de envio já feitas. */
  attempts: number;
  /** true se algum envio chegou a sair deste aparelho (a resposta pode ter se perdido). */
  sentOnce: boolean;
  state: 'pending' | 'rejected';
  /** Último motivo (rede, sessão ou mensagem do servidor). */
  error?: string;
  lastAttemptAt?: string;
}

export type JobOutcome =
  | { type: 'done' }
  /** Rede fora do ar / timeout / sessão expirada: tenta de novo mais tarde. */
  | { type: 'retry'; reason: string; sent: boolean }
  /** O servidor entendeu e recusou: reenviar igual não adianta. */
  | { type: 'rejected'; message: string };

export type JobHandler = (job: OfflineJob) => Promise<JobOutcome>;
export type JobHandlers = Partial<Record<JobKind, JobHandler>>;

// ─── Armazenamento ───────────────────────────────────────────────────────────

export interface JobStore {
  list(): Promise<OfflineJob[]>;
  put(job: OfflineJob): Promise<void>;
  remove(id: string): Promise<void>;
}

/** Armazenamento em memória (testes). */
export function createMemoryStore(): JobStore {
  const m = new Map<string, OfflineJob>();
  return {
    list: async () => [...m.values()].map((j) => structuredClone(j)),
    put: async (j) => {
      m.set(j.id, structuredClone(j));
    },
    remove: async (id) => {
      m.delete(id);
    },
  };
}

/** Armazenamento real: um registro por trabalho no IndexedDB (sobrevive a recarregar a página). */
export function createIdbStore(): JobStore {
  const store = createStore('offline-jobs-db', 'jobs');
  return {
    list: async () => {
      const ids = await keys(store);
      const jobs = await Promise.all(ids.map((k) => get<OfflineJob>(k, store)));
      return jobs.filter((j): j is OfflineJob => !!j);
    },
    put: (j) => set(j.id, j, store),
    remove: (id) => del(id, store),
  };
}

let defaultStore: JobStore | null = null;
export function getJobStore(): JobStore {
  defaultStore ??= createIdbStore();
  return defaultStore;
}

// ─── Eventos (a interface escuta para atualizar o contador) ──────────────────

const bus = new EventTarget();
export const JOBS_CHANGED = 'offline-jobs-changed';
export const notifyJobsChanged = () => bus.dispatchEvent(new Event(JOBS_CHANGED));
export function onJobsChanged(fn: () => void): () => void {
  bus.addEventListener(JOBS_CHANGED, fn);
  return () => bus.removeEventListener(JOBS_CHANGED, fn);
}

// ─── Classificação de erro ───────────────────────────────────────────────────

export type ErrorClass = 'network' | 'auth' | 'rejected';

const REDE =
  /failed to fetch|networkerror|network request failed|load failed|timeout|timed out|aborted|econn|enotfound|err_internet|offline/i;

/**
 * Distingue "não consegui falar com o servidor" (reenviar depois resolve) de "o servidor
 * recusou" (reenviar igual não resolve). `status` é o HTTP da resposta, quando houver.
 */
export function classifyError(err: unknown, status?: number): ErrorClass {
  const e = (err ?? {}) as { code?: string; message?: string; name?: string };
  const msg = String(e.message ?? err ?? '');
  const code = String(e.code ?? '');
  if (e.name === 'AbortError') {
    return 'network';
  }
  if (status === 401 || code === 'PGRST301' || /jwt expired|invalid jwt/i.test(msg)) {
    return 'auth';
  }
  if (status !== undefined && (status === 0 || status === 408 || status === 429 || status >= 500)) {
    return 'network';
  }
  // Cancelado pelo tempo do servidor: nada foi gravado, reenviar resolve. Descartar perderia o lançamento.
  if (code === '57014') {
    return 'network';
  }
  // Erro de rede do fetch não traz código do Postgres/PostgREST.
  if (!code && REDE.test(msg)) {
    return 'network';
  }
  return 'rejected';
}

/** Rejeita se a promessa não responder em `ms` (sinal ruim "trava" em vez de falhar). */
export function withTimeout<T>(p: PromiseLike<T>, ms: number): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const t = setTimeout(() => reject(new Error('timeout: sem resposta do servidor')), ms);
    Promise.resolve(p).then(
      (v) => {
        clearTimeout(t);
        resolve(v);
      },
      (e) => {
        clearTimeout(t);
        reject(e);
      }
    );
  });
}

// ─── Criação e execução ──────────────────────────────────────────────────────

const novoId = (): string =>
  typeof crypto !== 'undefined' && 'randomUUID' in crypto
    ? crypto.randomUUID()
    : `${Date.now()}-${Math.random().toString(36).slice(2, 10)}`;

export function buildJob<P>(
  kind: JobKind,
  base: { userId: string; tenantId: string; label: string; payload: P; dedupeKey?: string }
): OfflineJob<P> {
  return {
    id: novoId(),
    kind,
    userId: base.userId,
    tenantId: base.tenantId,
    label: base.label,
    dedupeKey: base.dedupeKey,
    payload: base.payload,
    createdAt: new Date().toISOString(),
    attempts: 0,
    sentOnce: false,
    state: 'pending',
  };
}

export class JobRejectedError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'JobRejectedError';
  }
}

/**
 * Guarda o trabalho na fila, a menos que já exista outro do mesmo usuário com a mesma chave de
 * idempotência (então mantém o que já está lá e não duplica).
 */
async function guardarUnico(store: JobStore, job: OfflineJob): Promise<void> {
  if (job.dedupeKey) {
    const ja = (await store.list()).find(
      (j) => j.dedupeKey === job.dedupeKey && j.userId === job.userId && j.id !== job.id
    );
    if (ja) {
      return;
    }
  }
  await store.put(job);
}

export interface SubmitDeps {
  store?: JobStore;
  handlers: JobHandlers;
  /** Padrão: navigator.onLine (injetável para teste). */
  isOnline?: () => boolean;
}

/**
 * Tenta enviar agora; se não houver rede (ou o envio travar), guarda na fila.
 * - 'saved'  → gravado no servidor.
 * - 'queued' → guardado neste aparelho; será enviado quando houver conexão.
 * - lança JobRejectedError se o servidor recusou (a tela mostra o motivo e o usuário corrige).
 *
 * `navigator.onLine` mente em curral (Wi-Fi sem internet): por isso mesmo "online" tenta o envio
 * de verdade e só então decide.
 */
export async function submitOrQueue(
  job: OfflineJob,
  deps: SubmitDeps
): Promise<'saved' | 'queued'> {
  const store = deps.store ?? getJobStore();
  const online = (
    deps.isOnline ?? (() => (typeof navigator === 'undefined' ? true : navigator.onLine))
  )();
  const handler = deps.handlers[job.kind];
  if (!handler) {
    throw new Error(`Sem executor para o trabalho "${job.kind}".`);
  }

  if (online) {
    const outcome = await handler({ ...job, attempts: 1 }).catch(
      (e): JobOutcome => ({ type: 'retry', reason: String((e as Error)?.message ?? e), sent: true })
    );
    if (outcome.type === 'done') {
      return 'saved';
    }
    if (outcome.type === 'rejected') {
      throw new JobRejectedError(outcome.message);
    }
    await guardarUnico(store, {
      ...job,
      attempts: 1,
      sentOnce: outcome.sent,
      error: outcome.reason,
      lastAttemptAt: new Date().toISOString(),
    });
    notifyJobsChanged();
    return 'queued';
  }

  await guardarUnico(store, { ...job, error: 'Sem conexão' });
  notifyJobsChanged();
  return 'queued';
}

/**
 * Guarda um trabalho sem tentar enviar (o chamador já tentou e falhou por rede/sessão, ou o
 * aparelho está sem conexão). `sentOnce` = true quando a tentativa anterior pode ter chegado ao servidor.
 */
export async function enqueueJob(
  job: OfflineJob,
  opts: { sentOnce: boolean; reason: string; store?: JobStore }
): Promise<void> {
  const store = opts.store ?? getJobStore();
  await guardarUnico(store, {
    ...job,
    attempts: opts.sentOnce ? 1 : 0,
    sentOnce: opts.sentOnce,
    error: opts.reason,
    lastAttemptAt: opts.sentOnce ? new Date().toISOString() : undefined,
  });
  notifyJobsChanged();
}

export interface ProcessResult {
  done: number;
  rejected: number;
  stillPending: number;
  skippedOtherUser: number;
}

/** Trava de processamento (uma execução por vez nesta aba). */
const lock = { busy: false };
const liberarTrava = () => {
  lock.busy = false;
};

/**
 * Envia os trabalhos pendentes do usuário, em ordem. Para na primeira falha de rede (não adianta
 * martelar o servidor); recusas do servidor marcam o trabalho como "recusado" e seguem adiante.
 */
export async function processQueue(
  currentUserId: string | null,
  deps: { store?: JobStore; handlers: JobHandlers }
): Promise<ProcessResult> {
  const result: ProcessResult = { done: 0, rejected: 0, stillPending: 0, skippedOtherUser: 0 };
  if (!currentUserId || lock.busy) {
    return result;
  }
  lock.busy = true;
  try {
    const store = deps.store ?? getJobStore();
    const jobs = (await store.list()).sort((a, b) => a.createdAt.localeCompare(b.createdAt));
    let redeCaiu = false;
    for (const job of jobs) {
      if (job.userId !== currentUserId) {
        result.skippedOtherUser++;
        continue;
      }
      if (job.state === 'rejected') {
        continue; // espera decisão do usuário (tentar de novo ou descartar)
      }
      if (redeCaiu) {
        result.stillPending++;
        continue;
      }
      const handler = deps.handlers[job.kind];
      if (!handler) {
        result.stillPending++;
        continue;
      }
      const tentativa: OfflineJob = {
        ...job,
        attempts: job.attempts + 1,
        lastAttemptAt: new Date().toISOString(),
      };
      // eslint-disable-next-line no-await-in-loop
      const outcome = await handler(tentativa).catch(
        (e): JobOutcome => ({
          type: 'retry',
          reason: String((e as Error)?.message ?? e),
          sent: true,
        })
      );
      if (outcome.type === 'done') {
        // eslint-disable-next-line no-await-in-loop
        await store.remove(job.id);
        result.done++;
      } else if (outcome.type === 'rejected') {
        // eslint-disable-next-line no-await-in-loop
        await store.put({ ...tentativa, state: 'rejected', error: outcome.message });
        result.rejected++;
      } else {
        // eslint-disable-next-line no-await-in-loop
        await store.put({
          ...tentativa,
          sentOnce: job.sentOnce || outcome.sent,
          error: outcome.reason,
        });
        result.stillPending++;
        redeCaiu = true;
      }
    }
  } finally {
    liberarTrava();
    notifyJobsChanged();
  }
  return result;
}

// ─── Ações do usuário sobre a lista ──────────────────────────────────────────

export async function discardJob(id: string, store: JobStore = getJobStore()): Promise<void> {
  await store.remove(id);
  notifyJobsChanged();
}

/** Recusado → pendente de novo (o usuário corrigiu a causa, ex.: cadastro do animal). */
export async function reopenJob(id: string, store: JobStore = getJobStore()): Promise<void> {
  const job = (await store.list()).find((j) => j.id === id);
  if (job) {
    await store.put({ ...job, state: 'pending', error: undefined });
    notifyJobsChanged();
  }
}
