/**
 * Executores da fila offline (ver `offlineJobs.ts`) e os pontos de entrada usados pelas telas.
 *
 * Cada executor é IDEMPOTENTE por reconciliação: antes de reenviar um trabalho que pode ter
 * saído do aparelho, confere no banco o que já está lá.
 */
import { concordar } from './concordar';
import { supabase } from './supabase';
import { esquecer } from './umaVezPorDia';
import { chunk } from '../utils/supabasePaging';
import { formatDateBR } from '../utils/date';
import {
  buildJob,
  classifyError,
  enqueueJob,
  JobRejectedError,
  submitOrQueue,
  withTimeout,
  type JobHandler,
  type JobHandlers,
  type JobKind,
  type JobOutcome,
  type OfflineJob,
} from './offlineJobs';

const TIMEOUT_ENVIO_MS = 20_000;
const TIMEOUT_LEITURA_MS = 10_000;
/** Folga de relógio entre o aparelho e o servidor ao procurar o que "este trabalho" gravou. */
const FOLGA_RELOGIO_MS = 10 * 60_000;

const kg = (n: number): string => `${n.toLocaleString('pt-BR')} kg`;

type ResultadoSupabase = { error: { message?: string; code?: string } | null; status?: number };

/** Converte o retorno de uma chamada Supabase em resultado de fila quando NÃO deu certo. */
function falhaDe(res: ResultadoSupabase, sentMesmoSemResposta = true): JobOutcome | null {
  if (!res.error) {
    return null;
  }
  const cls = classifyError(res.error, res.status);
  if (cls === 'network') {
    return { type: 'retry', reason: 'Sem conexão com o servidor', sent: sentMesmoSemResposta };
  }
  if (cls === 'auth') {
    return { type: 'retry', reason: 'Sessão expirada: entre novamente para enviar', sent: false };
  }
  return { type: 'rejected', message: res.error.message || 'O servidor recusou o registro.' };
}

const msgErro = (e: unknown) => String((e as Error)?.message ?? e);

// ─── Pesagens ────────────────────────────────────────────────────────────────

export interface PesagemRow {
  tenant_id: string;
  fazenda_id: string | null;
  animal_id: string;
  peso: number;
  data_pesagem: string;
  observacao?: string | null;
  [k: string]: unknown;
}

export interface PesagensPayload {
  rows: PesagemRow[];
  /** animal_id → brinco, só para mensagens legíveis. */
  brincos?: Record<string, string>;
}

const inserirPesagens = async (rows: PesagemRow[]): Promise<ResultadoSupabase> =>
  (await withTimeout(
    supabase.from('pesagens').insert(rows) as unknown as PromiseLike<ResultadoSupabase>,
    TIMEOUT_ENVIO_MS
  )) as ResultadoSupabase;

/**
 * Insere as pesagens. Se o índice único (animal+data) recusar, confere o que já existe:
 * mesmo peso = a tentativa anterior chegou ao servidor (conta como feito); peso diferente =
 * outra pesagem real naquele dia (NUNCA sobrescreve nem finge que gravou: recusa com o motivo).
 */
export const executarPesagens: JobHandler = async (job) => {
  const { rows, brincos = {} } = job.payload as PesagensPayload;
  let res: ResultadoSupabase;
  try {
    res = await inserirPesagens(rows);
  } catch (e) {
    return { type: 'retry', reason: msgErro(e), sent: true };
  }
  if (!res.error) {
    return { type: 'done' };
  }
  if (res.error.code !== '23505' && !/duplicate key|ux_pesagens/i.test(res.error.message || '')) {
    return falhaDe(res) as JobOutcome;
  }

  // Duplicidade: reconciliar por data.
  try {
    const porData = new Map<string, PesagemRow[]>();
    rows.forEach((r) => porData.set(r.data_pesagem, [...(porData.get(r.data_pesagem) ?? []), r]));
    const faltam: PesagemRow[] = [];
    const conflitos: string[] = [];
    for (const [data, grupo] of porData) {
      const existentes = new Map<string, number>();
      for (const ids of chunk(
        grupo.map((r) => r.animal_id),
        200
      )) {
        // eslint-disable-next-line no-await-in-loop
        const { data: ex, error } = await withTimeout(
          supabase
            .from('pesagens')
            .select('animal_id, peso')
            .eq('tenant_id', grupo[0].tenant_id)
            .eq('data_pesagem', data)
            .is('deleted_at', null)
            .in('animal_id', ids) as unknown as PromiseLike<{
            data: { animal_id: string; peso: number }[] | null;
            error: { message?: string; code?: string } | null;
          }>,
          TIMEOUT_LEITURA_MS
        );
        if (error) {
          return (
            falhaDe({ error }) ?? { type: 'retry', reason: error.message ?? 'erro', sent: true }
          );
        }
        (ex ?? []).forEach((x) => existentes.set(x.animal_id, Number(x.peso)));
      }
      for (const r of grupo) {
        const ja = existentes.get(r.animal_id);
        if (ja === undefined) {
          faltam.push(r);
        } else if (Math.abs(ja - r.peso) > 0.01) {
          const nome = brincos[r.animal_id] ? `#${brincos[r.animal_id]}` : r.animal_id.slice(0, 8);
          conflitos.push(
            `${nome} (já havia ${kg(ja)} em ${formatDateBR(data)}; guardado: ${kg(r.peso)})`
          );
        }
      }
    }
    if (faltam.length > 0) {
      const r2 = await inserirPesagens(faltam);
      const f = falhaDe(r2);
      if (f) {
        return f;
      }
    }
    if (conflitos.length > 0) {
      return {
        type: 'rejected',
        message: `Já existe outra pesagem na mesma data: ${conflitos.slice(0, 5).join('; ')}${conflitos.length > 5 ? '…' : ''}.${rows.length > conflitos.length ? ' As demais foram gravadas.' : ''}`,
      };
    }
    return { type: 'done' };
  } catch (e) {
    return { type: 'retry', reason: msgErro(e), sent: true };
  }
};

// ─── Manejo sanitário ────────────────────────────────────────────────────────

export interface HealthItem {
  animal_id?: string;
  /** SAN-13: seleção de animais = uma linha em sanidade (no lugar de animal_id). */
  animal_ids?: string[];
  titulo: string;
  data_manejo: string;
  produto_id?: string | null;
  [k: string]: unknown;
}

export interface HealthPayload {
  itens: HealthItem[];
  tenantId: string;
  fazendaId: string;
}

/**
 * Registra o manejo pela mesma RPC da tela de Sanidade (baixa estoque, custo, carência).
 * A RPC NÃO é idempotente: se o envio anterior pode ter chegado ao servidor (`sentOnce`),
 * primeiro procura o que "este trabalho" já gravou (mesmo animal+data+título+produto, criado
 * depois do trabalho) e reenvia só o que falta — assim o estoque não é baixado duas vezes.
 */
export const executarManejoSanitario: JobHandler = async (job) => {
  const payload = job.payload as HealthPayload;
  let { itens } = payload;

  try {
    // SAN-03: com client_uuid o próprio servidor pula o que já gravou. Comparar por título e data só serve para o
    // manejo guardado por versão antiga: dois lotes vacinados no mesmo dia com o mesmo produto pareciam repetidos.
    if (job.sentOnce && !itens.every((i) => i.client_uuid)) {
      const desde = new Date(new Date(job.createdAt).getTime() - FOLGA_RELOGIO_MS).toISOString();
      const gravados = new Set<string>();
      for (const ids of chunk(
        itens.filter((i) => i.animal_id).map((i) => i.animal_id as string),
        200
      )) {
        // eslint-disable-next-line no-await-in-loop
        const { data, error } = await withTimeout(
          supabase
            .from('sanidade')
            .select('animal_id, titulo, data_manejo, produto_id')
            .eq('tenant_id', payload.tenantId)
            .is('deleted_at', null)
            .gte('created_at', desde)
            .in('animal_id', ids) as unknown as PromiseLike<{
            data:
              | {
                  animal_id: string;
                  titulo: string;
                  data_manejo: string;
                  produto_id: string | null;
                }[]
              | null;
            error: { message?: string; code?: string } | null;
          }>,
          TIMEOUT_LEITURA_MS
        );
        if (error) {
          return (
            falhaDe({ error }) ?? { type: 'retry', reason: error.message ?? 'erro', sent: true }
          );
        }
        (data ?? []).forEach((s) =>
          gravados.add(
            `${s.animal_id}|${s.titulo}|${String(s.data_manejo).slice(0, 10)}|${s.produto_id ?? ''}`
          )
        );
      }
      if (itens.some((i) => i.animal_ids?.length)) {
        const { data: sels, error: errSel } = await withTimeout(
          supabase
            .from('sanidade')
            .select('titulo, data_manejo, produto_id')
            .eq('tenant_id', payload.tenantId)
            .eq('alvo_tipo', 'SELECAO')
            .is('deleted_at', null)
            .gte('created_at', desde) as unknown as PromiseLike<{
            data: { titulo: string; data_manejo: string; produto_id: string | null }[] | null;
            error: { message?: string; code?: string } | null;
          }>,
          TIMEOUT_LEITURA_MS
        );
        if (errSel) {
          return (
            falhaDe({ error: errSel }) ?? {
              type: 'retry',
              reason: errSel.message ?? 'erro',
              sent: true,
            }
          );
        }
        (sels ?? []).forEach((s) =>
          gravados.add(
            `SEL|${s.titulo}|${String(s.data_manejo).slice(0, 10)}|${s.produto_id ?? ''}`
          )
        );
      }
      itens = itens.filter(
        (i) =>
          !gravados.has(
            i.animal_ids?.length
              ? `SEL|${i.titulo}|${String(i.data_manejo).slice(0, 10)}|${i.produto_id ?? ''}`
              : `${i.animal_id}|${i.titulo}|${String(i.data_manejo).slice(0, 10)}|${i.produto_id ?? ''}`
          )
      );
      if (itens.length === 0) {
        return { type: 'done' };
      }
    }

    const res = (await withTimeout(
      supabase.rpc('register_health_event', {
        p_payload: itens,
        p_tenant_id: payload.tenantId,
        p_fazenda_id: payload.fazendaId,
      }) as unknown as PromiseLike<ResultadoSupabase>,
      TIMEOUT_ENVIO_MS
    )) as ResultadoSupabase;
    esquecer('quarentena');
    return falhaDe(res) ?? { type: 'done' };
  } catch (e) {
    return { type: 'retry', reason: msgErro(e), sent: true };
  }
};

// ─── Trato de nutrição ───────────────────────────────────────────────────────

export interface TratoPayload {
  payloads: unknown[];
  tenantId: string;
  fazendaId: string | null;
  /** Chave de idempotência do servidor (nutricao_idempotencia): reenviar com a mesma chave é seguro. */
  chave: string;
}

/**
 * O servidor já é idempotente para o trato (mesma chave = aplica uma vez só, na mesma transação),
 * então aqui basta reenviar com a chave original: não precisa reconciliar antes.
 */
export const executarTratoNutricao: JobHandler = async (job) => {
  const p = job.payload as TratoPayload;
  try {
    const res = (await withTimeout(
      supabase.rpc('apply_nutrition_feed', {
        // lançado sem sinal: não há quem confirmar depois; grava e o desvio fica registrado
        p_payload: p.payloads.map((item) => ({
          motivo_repeticao: 'lançado sem sinal',
          ...(item as object),
          confirmar_desvio: true,
          confirmar_ms: true,
        })),
        p_tenant_id: p.tenantId,
        p_fazenda_id: p.fazendaId,
        p_idempotency_key: p.chave,
      } as never) as unknown as PromiseLike<ResultadoSupabase>,
      TIMEOUT_ENVIO_MS
    )) as ResultadoSupabase;
    return falhaDe(res) ?? { type: 'done' };
  } catch (e) {
    return { type: 'retry', reason: msgErro(e), sent: true };
  }
};

// ─── Evento reprodutivo (novo) ───────────────────────────────────────────────

export interface ReproEventoPayload {
  reproPayload: Record<string, unknown>;
  animalId: string;
  resultado: string;
  produtos: unknown[];
  insertPayload: Record<string, unknown>;
  /** Chave de idempotência (operacao_idempotencia): reenviar com a mesma chave não duplica o evento. */
  chave: string;
}

/** Só para evento NOVO: a edição de evento existente segue direto pelo servidor (precisa de rede). */
export const executarReproducaoEvento: JobHandler = async (job) => {
  const p = job.payload as ReproEventoPayload;
  try {
    const res = (await withTimeout(
      supabase.rpc('register_reproduction_event_idem', {
        p_chave: p.chave,
        p_repro_payload: p.reproPayload,
        p_animal_id: p.animalId,
        p_resultado: p.resultado,
        p_produtos: p.produtos,
        p_insert_payload: p.insertPayload,
      } as never) as unknown as PromiseLike<ResultadoSupabase>,
      TIMEOUT_ENVIO_MS
    )) as ResultadoSupabase;
    return falhaDe(res) ?? { type: 'done' };
  } catch (e) {
    return { type: 'retry', reason: msgErro(e), sent: true };
  }
};

// ─── Remanejamento de animais entre lotes ────────────────────────────────────

export interface RemanejamentoPayload {
  animalIds: string[];
  sourceLotId: string;
  targetLotId: string;
  date: string;
  motivo: string;
  tenantId: string;
  userId: string;
  gtaConfirmada: boolean;
  /** PCT-19: true = os animais ficam no pasto em que estão (não acompanham o pasto do lote de destino). */
  manterPasto?: boolean;
  chave: string;
}

/** A função do servidor devolve success=false (sem exceção) quando uma regra recusa: vira "recusada". */
export const executarRemanejamento: JobHandler = async (job) => {
  const p = job.payload as RemanejamentoPayload;
  try {
    const res = (await withTimeout(
      supabase.rpc('relocate_animals_idem', {
        p_chave: p.chave,
        p_animal_ids: p.animalIds,
        p_source_lot_id: p.sourceLotId,
        p_target_lot_id: p.targetLotId,
        p_date: p.date,
        p_motivo: p.motivo,
        p_tenant_id: p.tenantId,
        p_user_id: p.userId,
        p_gta_confirmada: p.gtaConfirmada,
        p_manter_pasto: p.manterPasto ?? false,
      } as never) as unknown as PromiseLike<
        ResultadoSupabase & { data?: { success?: boolean; error?: string } | null }
      >,
      TIMEOUT_ENVIO_MS
    )) as ResultadoSupabase & { data?: { success?: boolean; error?: string } | null };
    const falha = falhaDe(res);
    if (falha) {
      return falha;
    }
    if (res.data && res.data.success === false) {
      return { type: 'rejected', message: res.data.error || 'O servidor recusou o remanejamento.' };
    }
    return { type: 'done' };
  } catch (e) {
    return { type: 'retry', reason: msgErro(e), sent: true };
  }
};

// ─── Lançamentos de campo (REB-45): baixa, troca de pasto, associação a lote, cadastro de animal ──
//
// Todos com chave de idempotência (mesma chave = o servidor faz uma vez só). A chave nasce no aparelho
// (`novaChave()`) e viaja junto com o trabalho guardado.

export const novaChave = (): string =>
  typeof crypto !== 'undefined' && 'randomUUID' in crypto
    ? crypto.randomUUID()
    : `${Date.now()}-${Math.random().toString(36).slice(2, 12)}`;

type RespostaRpc = ResultadoSupabase & {
  data?: { success?: boolean; error?: string; duplicado?: boolean } | null;
};

/** A função *_idem ainda não existe no banco (migration não aplicada): usa a original, que já recusa repetição. */
const funcaoAusente = (res: RespostaRpc) =>
  !!res.error &&
  (res.error.code === 'PGRST202' || /could not find the function/i.test(res.error.message ?? ''));

async function chamarRpc(nome: string, params: Record<string, unknown>): Promise<RespostaRpc> {
  return (await withTimeout(
    supabase.rpc(nome as never, params as never) as unknown as PromiseLike<RespostaRpc>,
    TIMEOUT_ENVIO_MS
  )) as RespostaRpc;
}

/** Executa uma RPC idempotente e traduz o resultado para a fila. `recusaSuccessFalse`: o servidor devolve success=false sem exceção. */
async function executarRpcIdem(
  nome: string,
  params: Record<string, unknown>,
  opts: {
    original?: { nome: string; params: Record<string, unknown> };
    recusaSuccessFalse: boolean;
    msgRecusa: string;
  }
): Promise<JobOutcome> {
  try {
    let res = await chamarRpc(nome, params);
    if (opts.original && funcaoAusente(res)) {
      res = await chamarRpc(opts.original.nome, opts.original.params);
    }
    const falha = falhaDe(res);
    if (falha) {
      return falha;
    }
    if (opts.recusaSuccessFalse && res.data && res.data.success === false) {
      return { type: 'rejected', message: res.data.error || opts.msgRecusa };
    }
    return { type: 'done' };
  } catch (e) {
    return { type: 'retry', reason: msgErro(e), sent: true };
  }
}

export interface BaixaPayload {
  chave: string;
  tenantId: string;
  animalIds: string[];
  tipo: string;
  data: string;
  motivo: string | null;
  causa: string | null;
  pesoKg: number | null;
  valor: number | null;
  documento: string | null;
}

export const executarBaixaAnimais: JobHandler = (job) => {
  const p = job.payload as BaixaPayload;
  const base = {
    p_tenant_id: p.tenantId,
    p_animal_ids: p.animalIds,
    p_tipo: p.tipo,
    p_data: p.data,
    p_motivo: p.motivo,
    p_causa: p.causa,
    p_peso_kg: p.pesoKg,
    p_valor: p.valor,
    p_documento: p.documento,
  };
  return executarRpcIdem(
    'rpc_baixar_animal_idem',
    { p_chave: p.chave, ...base },
    {
      original: { nome: 'rpc_baixar_animal', params: base },
      recusaSuccessFalse: false,
      msgRecusa: 'O servidor recusou a baixa.',
    }
  );
};

export interface MoverPastoAnimaisPayload {
  chave: string;
  tenantId: string;
  animalIds: string[];
  pastoOrigem: string | null;
  pastoDestino: string;
  data: string;
  motivo: string;
  alturaSaidaCm?: number | null;
  alturaEntradaCm?: number | null;
  origemDescanso?: boolean;
  somenteSemPasto?: boolean;
}

/** `mover_animais_de_pasto` já nasceu com chave (REB-13): aqui só o executor da fila. */
export const executarMoverPastoAnimais: JobHandler = (job) => {
  const p = job.payload as MoverPastoAnimaisPayload;
  return executarRpcIdem(
    'mover_animais_de_pasto',
    {
      p_chave: p.chave,
      p_tenant_id: p.tenantId,
      p_animal_ids: p.animalIds,
      p_pasto_origem: p.pastoOrigem,
      p_pasto_destino: p.pastoDestino,
      p_data: p.data,
      p_motivo: p.motivo,
      p_altura_saida_cm: p.alturaSaidaCm ?? null,
      p_altura_entrada_cm: p.alturaEntradaCm ?? null,
      p_origem_descanso: p.origemDescanso ?? false,
      p_somente_sem_pasto: p.somenteSemPasto ?? false,
    },
    { recusaSuccessFalse: true, msgRecusa: 'O servidor recusou a troca de pasto.' }
  );
};

export interface MoverPastoLotePayload {
  chave: string;
  loteId: string;
  pastoDestino: string;
  data: string;
  motivo: string;
  alturaSaidaCm?: number | null;
  alturaEntradaCm?: number | null;
  origemDescanso?: boolean;
}

export const executarMoverPastoLote: JobHandler = (job) => {
  const p = job.payload as MoverPastoLotePayload;
  const base = {
    p_lote_id: p.loteId,
    p_pasto_destino: p.pastoDestino,
    p_data: p.data,
    p_motivo: p.motivo,
    p_altura_saida_cm: p.alturaSaidaCm ?? null,
    p_altura_entrada_cm: p.alturaEntradaCm ?? null,
    p_origem_descanso: p.origemDescanso ?? false,
  };
  return executarRpcIdem(
    'mover_lote_de_pasto_idem',
    { p_chave: p.chave, ...base },
    {
      original: { nome: 'mover_lote_de_pasto', params: base },
      recusaSuccessFalse: true,
      msgRecusa: 'O servidor recusou a troca de pasto do lote.',
    }
  );
};

export interface AssociarLotePayload {
  chave: string;
  animalIds: string[];
  loteDestinoId: string;
  data: string;
  motivo: string;
  tenantId: string;
  userId: string;
  manterPasto?: boolean;
}

export const executarAssociarLote: JobHandler = (job) => {
  const p = job.payload as AssociarLotePayload;
  const base = {
    p_animal_ids: p.animalIds,
    p_target_lot_id: p.loteDestinoId,
    p_date: p.data,
    p_motivo: p.motivo,
    p_tenant_id: p.tenantId,
    p_user_id: p.userId,
    p_manter_pasto: p.manterPasto ?? false,
  };
  return executarRpcIdem(
    'assign_animals_idem',
    { p_chave: p.chave, ...base },
    {
      original: { nome: 'assign_animals', params: base },
      recusaSuccessFalse: true,
      msgRecusa: 'O servidor recusou a associação ao lote.',
    }
  );
};

export interface CastracaoPayload {
  chave: string;
  tenantId: string;
  animalIds: string[];
  data: string;
  metodo: string;
  observacao: string | null;
}

export const executarCastracao: JobHandler = (job) => {
  const p = job.payload as CastracaoPayload;
  const base = {
    p_tenant_id: p.tenantId,
    p_animal_ids: p.animalIds,
    p_data: p.data,
    p_metodo: p.metodo,
    p_observacao: p.observacao,
  };
  return executarRpcIdem(
    'rpc_registrar_castracao_idem',
    { p_chave: p.chave, ...base },
    {
      original: { nome: 'rpc_registrar_castracao', params: base },
      recusaSuccessFalse: false,
      msgRecusa: 'O servidor recusou a castração.',
    }
  );
};

export interface DesmamaPayload {
  chave: string;
  tenantId: string;
  fazendaId: string;
  data: string;
  itens: { animal_id: string; peso: string | number | null }[];
  loteDestinoId: string | null;
  forcar: boolean;
}

/** Desmama offline: se o servidor pedir confirmação (idade fora do usual), o trabalho fica recusado com o motivo e o usuário refaz na tela. */
export const executarDesmama: JobHandler = (job) => {
  const p = job.payload as DesmamaPayload;
  const base = {
    p_tenant_id: p.tenantId,
    p_fazenda_id: p.fazendaId,
    p_data: p.data,
    p_itens: p.itens,
    p_lote_destino_id: p.loteDestinoId,
    p_forcar: p.forcar,
  };
  return executarRpcIdem(
    'registrar_desmama_idem',
    { p_chave: p.chave, ...base },
    {
      original: { nome: 'registrar_desmama', params: base },
      recusaSuccessFalse: false,
      msgRecusa: 'O servidor recusou a desmama.',
    }
  );
};

export interface CadastroAnimalPayload {
  /** Linha completa do animal. `id` é o uuid gerado no aparelho: é a chave de idempotência (chave primária). */
  row: { id: string; tenant_id: string; [k: string]: unknown };
}

/** Cadastro por INSERT com o `id` gerado no aparelho: repetir bate na chave primária (23505) e conta como feito. */
export const executarCadastroAnimal: JobHandler = async (job) => {
  const { row } = job.payload as CadastroAnimalPayload;
  try {
    const res = (await withTimeout(
      supabase.from('animais').insert(row as never) as unknown as PromiseLike<ResultadoSupabase>,
      TIMEOUT_ENVIO_MS
    )) as ResultadoSupabase;
    if (
      res.error &&
      (res.error.code === '23505' || /duplicate key/i.test(res.error.message ?? ''))
    ) {
      // Chave primária repetida = esta mesma tentativa já chegou ao servidor. Brinco repetido é outra
      // coisa (outro animal já tem o brinco): recusa com o motivo.
      if (/brinco/i.test(res.error.message ?? '')) {
        return { type: 'rejected', message: 'Já existe um animal com este brinco.' };
      }
      return { type: 'done' };
    }
    return falhaDe(res) ?? { type: 'done' };
  } catch (e) {
    return { type: 'retry', reason: msgErro(e), sent: true };
  }
};

// ─── Leitura de cocho e sobra do trato (NUT-09) ──────────────────────────────

export interface LeituraCochoPayload {
  chave: string;
  tenantId: string;
  loteId: string;
  data: string;
  nota: number;
  ajustePct: number;
  observacao: string | null;
  /** Hora em que a nota foi DADA (no aparelho), não a do envio: a nota mais recente vence no servidor. */
  registradaEm: string;
}

export const executarLeituraCocho: JobHandler = (job) => {
  const p = job.payload as LeituraCochoPayload;
  const base = {
    p_tenant_id: p.tenantId,
    p_lote_id: p.loteId,
    p_data: p.data,
    p_nota: p.nota,
    p_ajuste_pct: p.ajustePct,
    p_observacao: p.observacao,
  };
  // Servidor ainda sem o parâmetro da hora (migration não aplicada): envia sem ele, como antes.
  return executarRpcIdem(
    'registrar_leitura_cocho',
    { ...base, p_registrada_em: p.registradaEm },
    {
      original: { nome: 'registrar_leitura_cocho', params: base },
      recusaSuccessFalse: false,
      msgRecusa: 'O servidor recusou a nota do cocho.',
    }
  );
};

export interface SobraTratoPayload {
  chave: string;
  tenantId: string;
  tratoId: string;
  /** null limpa a sobra. */
  sobraKg: number | null;
}

/** A sobra é um valor que se grava por cima: reenviar é seguro. */
export const executarSobraTrato: JobHandler = (job) => {
  const p = job.payload as SobraTratoPayload;
  return executarRpcIdem(
    'registrar_sobra_trato',
    { p_tenant_id: p.tenantId, p_trato_id: p.tratoId, p_sobra_kg: p.sobraKg },
    { recusaSuccessFalse: false, msgRecusa: 'O servidor recusou a sobra.' }
  );
};

export interface ControleDaEguaPayload {
  chave: string;
  dados: {
    animal_id: string;
    data: string;
    foliculo_mm: number | null;
    edema: string | null;
    ovulou: boolean;
    feito: string;
    garanhao_id: string | null;
    garanhao_nome: string | null;
    observacao: string | null;
    semen_produto_id?: string | null;
    semen_deposito_id?: string | null;
    semen_doses?: number | null;
  };
}

/** Haras: controle da égua no cio. A cobertura, quando houve, é lançada pelo servidor na mesma gravação. */
export const executarControleDaEgua: JobHandler = (job) => {
  const p = job.payload as ControleDaEguaPayload;
  return executarRpcIdem(
    'haras_controle_salvar',
    { p_chave: p.chave, p_dados: p.dados },
    { recusaSuccessFalse: false, msgRecusa: 'O servidor recusou o controle.' }
  );
};

export const jobHandlers: JobHandlers = {
  pesagens_insert: executarPesagens,
  health_event: executarManejoSanitario,
  nutricao_trato: executarTratoNutricao,
  reproducao_evento: executarReproducaoEvento,
  remanejar_animais: executarRemanejamento,
  baixar_animais: executarBaixaAnimais,
  mover_pasto_animais: executarMoverPastoAnimais,
  mover_pasto_lote: executarMoverPastoLote,
  associar_lote: executarAssociarLote,
  cadastrar_animal: executarCadastroAnimal,
  castrar_animais: executarCastracao,
  desmamar_bezerros: executarDesmama,
  leitura_cocho: executarLeituraCocho,
  sobra_trato: executarSobraTrato,
  haras_controle: executarControleDaEgua,
};

// ─── Pontos de entrada para as telas ─────────────────────────────────────────

/** Id do usuário logado, mesmo sem rede (a sessão fica no armazenamento local). */
export async function usuarioAtualId(): Promise<string | null> {
  try {
    const { data } = await withTimeout(supabase.auth.getSession(), 4000);
    if (data.session?.user?.id) {
      return data.session.user.id;
    }
  } catch {
    /* sem rede para renovar o token: cai no armazenamento local */
  }
  try {
    const chave = Object.keys(localStorage).find((k) => /^sb-.*-auth-token$/.test(k));
    const bruto = chave ? JSON.parse(localStorage.getItem(chave) || 'null') : null;
    return bruto?.user?.id ?? null;
  } catch {
    return null;
  }
}

async function enviar(job: OfflineJob, isOnline?: () => boolean): Promise<'saved' | 'queued'> {
  return submitOrQueue(job, { handlers: jobHandlers, isOnline });
}

/**
 * Grava pesagens (ou guarda no aparelho se não der). Lança `JobRejectedError` com a mensagem
 * do servidor quando ele recusa (a tela mostra e o usuário corrige).
 */
export async function salvarPesagens(
  rows: PesagemRow[],
  opts: { brincos?: Record<string, string>; label?: string; temSinal?: () => boolean } = {}
): Promise<'saved' | 'queued'> {
  const userId = await usuarioAtualId();
  if (!userId) {
    throw new JobRejectedError('Sessão expirada. Entre novamente para registrar as pesagens.');
  }
  const datas = [...new Set(rows.map((r) => r.data_pesagem))];
  const job = buildJob<PesagensPayload>('pesagens_insert', {
    userId,
    tenantId: rows[0].tenant_id,
    label:
      opts.label ??
      concordar(
        `${rows.length} pesagem(ns) · ${datas.map((d) => d.split('-').reverse().join('/')).join(', ')}`
      ),
    payload: { rows, brincos: opts.brincos },
  });
  return enviar(job, opts.temSinal);
}

/** Registra manejo sanitário (uma chamada por fazenda), ou guarda no aparelho. */
export async function salvarManejoSanitario(
  itens: HealthItem[],
  ctx: { tenantId: string; fazendaId: string; label?: string }
): Promise<'saved' | 'queued'> {
  const userId = await usuarioAtualId();
  if (!userId) {
    throw new JobRejectedError('Sessão expirada. Entre novamente para registrar o manejo.');
  }
  // PCT-30: cada item nasce com um client_uuid no aparelho; o servidor (migration 20270315100000) grava
  // uma vez só por client_uuid. A conferência por animal+data+título em `executarManejoSanitario` continua
  // valendo enquanto a migration não estiver aplicada e para trabalhos guardados antes dela.
  const itensComChave = itens.map((i) => ({
    ...i,
    client_uuid: i.client_uuid ?? crypto.randomUUID(),
  }));
  const job = buildJob<HealthPayload>('health_event', {
    userId,
    tenantId: ctx.tenantId,
    label:
      ctx.label ??
      concordar(`Manejo sanitário · ${itens[0]?.titulo ?? ''} · ${itens.length} animal(is)`),
    payload: { itens: itensComChave, tenantId: ctx.tenantId, fazendaId: ctx.fazendaId },
  });
  return enviar(job);
}

/**
 * Guarda um trato de nutrição no aparelho (a tela já tentou enviar e a rede/sessão falhou, ou não há
 * sinal). O envio acontece depois, com a mesma chave de idempotência.
 */
export async function guardarTratoNutricao(
  payloads: unknown[],
  ctx: {
    tenantId: string;
    fazendaId: string | null;
    chave: string;
    sentOnce: boolean;
    motivo: string;
  }
): Promise<void> {
  const userId = await usuarioAtualId();
  if (!userId) {
    throw new JobRejectedError('Sessão expirada. Entre novamente para registrar o trato.');
  }
  const job = buildJob<TratoPayload>('nutricao_trato', {
    userId,
    tenantId: ctx.tenantId,
    label: concordar(`Trato de nutrição · ${payloads.length} lançamento(s)`),
    payload: { payloads, tenantId: ctx.tenantId, fazendaId: ctx.fazendaId, chave: ctx.chave },
  });
  await enqueueJob(job, { sentOnce: ctx.sentOnce, reason: ctx.motivo });
}

/** Guarda um evento reprodutivo NOVO no aparelho (a tela já tentou enviar e a rede falhou, ou não há sinal). */
export async function guardarEventoReprodutivo(
  p: Omit<ReproEventoPayload, 'chave'> & { chave: string },
  ctx: { tenantId: string; label: string; sentOnce: boolean; motivo: string }
): Promise<void> {
  const userId = await usuarioAtualId();
  if (!userId) {
    throw new JobRejectedError('Sessão expirada. Entre novamente para registrar o evento.');
  }
  const job = buildJob<ReproEventoPayload>('reproducao_evento', {
    userId,
    tenantId: ctx.tenantId,
    label: ctx.label,
    payload: p,
  });
  await enqueueJob(job, { sentOnce: ctx.sentOnce, reason: ctx.motivo });
}

/** Guarda um remanejamento no aparelho; o envio acontece depois com a mesma chave. */
export async function guardarRemanejamento(
  p: Omit<RemanejamentoPayload, 'userId'>,
  ctx: { label: string; sentOnce: boolean; motivo: string }
): Promise<void> {
  const userId = await usuarioAtualId();
  if (!userId) {
    throw new JobRejectedError('Sessão expirada. Entre novamente para remanejar os animais.');
  }
  const job = buildJob<RemanejamentoPayload>('remanejar_animais', {
    userId,
    tenantId: p.tenantId,
    label: ctx.label,
    payload: { ...p, userId },
  });
  await enqueueJob(job, { sentOnce: ctx.sentOnce, reason: ctx.motivo });
}

// ─── Entradas genéricas para as telas de campo (REB-45) ──────────────────────

export interface EnfileirarCtx<P> {
  tenantId: string;
  label: string;
  payload: P;
  /** Chave de idempotência do lançamento (a mesma que vai ao servidor). */
  chave: string;
}

/**
 * Entrada genérica: tenta enviar agora; sem sinal (ou envio que travou) guarda no aparelho e envia
 * depois com a MESMA chave. Devolve 'saved' (gravado no servidor) ou 'queued' (guardado no aparelho);
 * lança `JobRejectedError` com o motivo quando o servidor recusa.
 *
 * Para ligar uma tela nova: gerar `chave = novaChave()` ao abrir o formulário (uma por lançamento),
 * montar o payload do tipo e chamar isto no lugar da chamada direta ao Supabase. Ex.: cadastro de
 * animal nascido: `enfileirarOuExecutar('cadastrar_animal', { tenantId, chave: id, label, payload: { row: { id, ...campos } } })`.
 */
export async function enfileirarOuExecutar<P>(
  kind: JobKind,
  ctx: EnfileirarCtx<P>
): Promise<'saved' | 'queued'> {
  const userId = await usuarioAtualId();
  if (!userId) {
    throw new JobRejectedError('Sessão expirada. Entre novamente para registrar.');
  }
  const job = buildJob<P>(kind, {
    userId,
    tenantId: ctx.tenantId,
    label: ctx.label,
    payload: ctx.payload,
    dedupeKey: ctx.chave,
  });
  return enviar(job);
}

/** Guarda direto (a tela já tentou enviar e a rede caiu). Mesma chave duas vezes = um só na fila. */
export async function guardarNoAparelho<P>(
  kind: JobKind,
  ctx: EnfileirarCtx<P> & { sentOnce: boolean; motivo: string }
): Promise<void> {
  const userId = await usuarioAtualId();
  if (!userId) {
    throw new JobRejectedError('Sessão expirada. Entre novamente para registrar.');
  }
  const job = buildJob<P>(kind, {
    userId,
    tenantId: ctx.tenantId,
    label: ctx.label,
    payload: ctx.payload,
    dedupeKey: ctx.chave,
  });
  await enqueueJob(job, { sentOnce: ctx.sentOnce, reason: ctx.motivo });
}

/**
 * Chama uma RPC idempotente (`nome`, com `p_chave`) e devolve a resposta inteira, para telas que mostram o
 * resultado (ex.: contagem). Sem sinal, guarda no aparelho com a MESMA chave (`sentOnce`) e devolve `queued`.
 * Função `*_idem` ainda não aplicada no banco: cai na original.
 */
export async function chamarRpcOuGuardar<P>(opts: {
  kind: JobKind;
  nome: string;
  original: string;
  params: Record<string, unknown>;
  ctx: EnfileirarCtx<P>;
}): Promise<
  | { queued: true }
  | { queued: false; data: Record<string, unknown> | null; error: { message?: string } | null }
> {
  let res: RespostaRpc;
  try {
    res = await chamarRpc(opts.nome, { p_chave: opts.ctx.chave, ...opts.params });
    if (funcaoAusente(res)) {
      res = await chamarRpc(opts.original, opts.params);
    }
  } catch (e) {
    res = { error: { message: msgErro(e) }, status: 0 };
  }
  if (res.error && erroDeRede(res.error, res.status)) {
    await guardarNoAparelho(opts.kind, {
      ...opts.ctx,
      sentOnce: true,
      motivo: 'Sem conexão com o servidor',
    });
    return { queued: true };
  }
  return {
    queued: false,
    data: (res.data as Record<string, unknown> | null | undefined) ?? null,
    error: res.error,
  };
}

/** True se o erro do Supabase é "não consegui falar com o servidor" (vale guardar no aparelho). */
export const erroDeRede = (err: unknown, status?: number): boolean =>
  classifyError(err, status) === 'network';
