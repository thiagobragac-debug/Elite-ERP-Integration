/**
 * Executor da "Sessão de curral" (PCT-31, REB-35): grava, nesta ordem, pesagens, manejo sanitário,
 * castração, desmama e remanejamentos agrupados por lote de destino, e devolve o resultado de cada
 * operação (gravou / ficou na fila / recusado / pendente).
 *
 * Fila offline: pesagens, manejo sanitário e remanejamento já têm tipo de trabalho e chave de
 * idempotência (salvarPesagens, salvarManejoSanitario, relocate_animals_idem). Castração, desmama e
 * "associar sem lote" ainda NÃO têm tipo de trabalho na fila: sem sinal ficam "pendentes" (o resumo
 * diz e o usuário refaz). A chave dos remanejamentos é a mesma em toda tentativa da MESMA sessão
 * (`sessaoId`): salvar de novo depois de a rede cair não repete a movimentação.
 */
import { concordar } from './concordar';
import { supabase } from './supabase';
import { classifyError, JobRejectedError } from './offlineJobs';
import {
  guardarRemanejamento,
  salvarManejoSanitario,
  salvarPesagens,
  type HealthItem,
  type PesagemRow,
} from './offlineJobHandlers';
import type { GrupoRemanejamento, ItemSanitarioMontado, ResultadoOperacao } from '../utils/curral';

interface EntradaSessaoCurral {
  tenantId: string;
  /** Estável por tentativa de salvar (e reutilizado nas repetições): vira parte da chave de idempotência. */
  sessaoId: string;
  data: string;
  pesagens: PesagemRow[];
  brincos: Record<string, string>;
  /** Manejo sanitário já separado por fazenda (uma chamada por fazenda). */
  sanitario: { fazendaId: string; itens: ItemSanitarioMontado[] }[];
  castracao: { animalIds: string[]; metodo: string } | null;
  desmama: {
    fazendaId: string;
    itens: { animal_id: string; peso: string | null }[];
    loteDestinoId: string | null;
  } | null;
  remanejamentos: GrupoRemanejamento[];
  motivoRemanejamento?: string;
  userId: string | null;
  /** Pergunta ao usuário quando a desmama pede confirmação (fora da idade usual). */
  confirmarDesmama: (mensagem: string) => Promise<boolean>;
  /** Para o resumo dizer o nome do lote. */
  nomeLote?: (id: string) => string;
}

type RpcRes<T> = {
  data: T | null;
  error: { message?: string; code?: string } | null;
  status?: number;
};

const msgDe = (e: unknown) => String((e as { message?: string })?.message ?? e ?? 'erro');

/** Pesagens → fila/servidor. */
async function opPesagens(e: EntradaSessaoCurral): Promise<ResultadoOperacao> {
  const total = e.pesagens.length;
  if (total === 0) {
    return { chave: 'PESAGENS', status: 'pulado', total: 0, entrou: 0 };
  }
  try {
    const destino = await salvarPesagens(e.pesagens, { brincos: e.brincos });
    return {
      chave: 'PESAGENS',
      status: destino === 'queued' ? 'fila' : 'feito',
      total,
      entrou: total,
    };
  } catch (err) {
    return {
      chave: 'PESAGENS',
      status: err instanceof JobRejectedError ? 'recusado' : 'pendente',
      total,
      entrou: 0,
      mensagem: /ux_pesagens_tenant_animal_data|duplicate key/i.test(msgDe(err))
        ? 'algum animal já tem pesagem nesta data (a lista mudou durante o preenchimento). Reabra o painel e confira'
        : msgDe(err),
    };
  }
}

async function opSanitario(e: EntradaSessaoCurral): Promise<ResultadoOperacao> {
  const total = e.sanitario.reduce(
    (t, f) => t + f.itens.reduce((s, i) => s + (i.animal_ids?.length ?? 1), 0),
    0
  );
  if (total === 0) {
    return { chave: 'SANITARIO', status: 'pulado', total: 0, entrou: 0 };
  }
  let entrou = 0;
  let fila = false;
  let erro: { rejeitado: boolean; msg: string } | null = null;
  for (const f of e.sanitario) {
    try {
      // eslint-disable-next-line no-await-in-loop
      const destino = await salvarManejoSanitario(f.itens as unknown as HealthItem[], {
        tenantId: e.tenantId,
        fazendaId: f.fazendaId,
      });
      fila = fila || destino === 'queued';
      entrou += f.itens.reduce((s, i) => s + (i.animal_ids?.length ?? 1), 0);
    } catch (err) {
      erro = { rejeitado: err instanceof JobRejectedError, msg: msgDe(err) };
    }
  }
  if (erro && entrou === 0) {
    return {
      chave: 'SANITARIO',
      status: erro.rejeitado ? 'recusado' : 'pendente',
      total,
      entrou: 0,
      mensagem: erro.msg,
    };
  }
  return {
    chave: 'SANITARIO',
    status: erro ? 'pendente' : fila ? 'fila' : 'feito',
    total,
    entrou,
    mensagem: erro?.msg,
  };
}

async function opCastracao(e: EntradaSessaoCurral): Promise<ResultadoOperacao> {
  const total = e.castracao?.animalIds.length ?? 0;
  if (!e.castracao || total === 0) {
    return { chave: 'CASTRACAO', status: 'pulado', total: 0, entrou: 0 };
  }
  try {
    const res = (await supabase.rpc('rpc_registrar_castracao', {
      p_tenant_id: e.tenantId,
      p_animal_ids: e.castracao.animalIds,
      p_data: e.data,
      p_metodo: e.castracao.metodo,
      p_observacao: 'Sessão de curral',
    })) as unknown as RpcRes<{ castrados?: number }>;
    if (res.error) {
      const cls = classifyError(res.error, res.status);
      return {
        chave: 'CASTRACAO',
        status: cls === 'rejected' ? 'recusado' : 'pendente',
        total,
        entrou: 0,
        mensagem: cls === 'rejected' ? res.error.message : 'sem conexão com o servidor',
      };
    }
    return {
      chave: 'CASTRACAO',
      status: 'feito',
      total,
      entrou: Math.min(Number(res.data?.castrados ?? total), total),
    };
  } catch (err) {
    return { chave: 'CASTRACAO', status: 'pendente', total, entrou: 0, mensagem: msgDe(err) };
  }
}

async function opDesmama(e: EntradaSessaoCurral): Promise<ResultadoOperacao> {
  const total = e.desmama?.itens.length ?? 0;
  if (!e.desmama || total === 0) {
    return { chave: 'DESMAMA', status: 'pulado', total: 0, entrou: 0 };
  }
  const d = e.desmama;
  const chamar = async (forcar: boolean) =>
    (await supabase.rpc('registrar_desmama', {
      p_tenant_id: e.tenantId,
      p_fazenda_id: d.fazendaId,
      p_data: e.data,
      p_itens: d.itens,
      p_lote_destino_id: d.loteDestinoId,
      p_forcar: forcar,
    })) as unknown as RpcRes<{ desmamados?: number }>;
  try {
    let res = await chamar(false);
    if (res.error?.message?.startsWith('DESMAMA_CONFIRMAR:')) {
      const ok = await e.confirmarDesmama(
        res.error.message.replace('DESMAMA_CONFIRMAR:', '').trim()
      );
      if (!ok) {
        return {
          chave: 'DESMAMA',
          status: 'pendente',
          total,
          entrou: 0,
          mensagem: 'a desmama não foi confirmada',
        };
      }
      res = await chamar(true);
    }
    if (res.error) {
      const cls = classifyError(res.error, res.status);
      return {
        chave: 'DESMAMA',
        status: cls === 'rejected' ? 'recusado' : 'pendente',
        total,
        entrou: 0,
        mensagem: cls === 'rejected' ? res.error.message : 'sem conexão com o servidor',
      };
    }
    return {
      chave: 'DESMAMA',
      status: 'feito',
      total,
      entrou: Math.min(Number(res.data?.desmamados ?? total), total),
    };
  } catch (err) {
    return { chave: 'DESMAMA', status: 'pendente', total, entrou: 0, mensagem: msgDe(err) };
  }
}

async function opRemanejamento(e: EntradaSessaoCurral): Promise<ResultadoOperacao> {
  const total = e.remanejamentos.reduce((t, g) => t + g.animalIds.length, 0);
  if (total === 0) {
    return { chave: 'REMANEJAMENTO', status: 'pulado', total: 0, entrou: 0 };
  }
  const motivo = e.motivoRemanejamento || 'Apartação no curral';
  let entrou = 0;
  let fila = false;
  const falhas: string[] = [];
  let todasRecusadas = true;
  const nome = (id: string) => e.nomeLote?.(id) ?? id.slice(0, 8);

  for (const g of e.remanejamentos) {
    try {
      if (g.origemLoteId === null) {
        // Animais sem lote: associar (sem chave de idempotência no servidor, sem fila).
        // eslint-disable-next-line no-await-in-loop
        const res = (await supabase.rpc('assign_animals', {
          p_animal_ids: g.animalIds,
          p_target_lot_id: g.destinoLoteId,
          p_date: e.data,
          p_motivo: motivo,
          p_tenant_id: e.tenantId,
          p_user_id: e.userId,
          p_manter_pasto: false,
        } as never)) as unknown as RpcRes<{ success?: boolean; assigned?: number; error?: string }>;
        if (res.error || res.data?.success === false) {
          const cls = res.error ? classifyError(res.error, res.status) : 'rejected';
          if (cls !== 'rejected') {
            todasRecusadas = false;
          }
          falhas.push(
            `→ ${nome(g.destinoLoteId)}: ${res.error ? (cls === 'rejected' ? res.error.message : 'sem conexão') : res.data?.error}`
          );
          continue;
        }
        entrou += Number(res.data?.assigned ?? g.animalIds.length);
        continue;
      }

      const chave = `curral:${e.sessaoId}:${g.origemLoteId}:${g.destinoLoteId}`;
      // eslint-disable-next-line no-await-in-loop
      const res = (await supabase.rpc('relocate_animals_idem', {
        p_chave: chave,
        p_animal_ids: g.animalIds,
        p_source_lot_id: g.origemLoteId,
        p_target_lot_id: g.destinoLoteId,
        p_date: e.data,
        p_motivo: motivo,
        p_tenant_id: e.tenantId,
        p_user_id: e.userId,
        p_gta_confirmada: false,
        p_manter_pasto: false,
      } as never)) as unknown as RpcRes<{
        success?: boolean;
        error?: string;
        transferred?: number;
      }>;

      if (res.error) {
        const cls = classifyError(res.error, res.status);
        if (cls === 'rejected') {
          falhas.push(`→ ${nome(g.destinoLoteId)}: ${res.error.message}`);
          continue;
        }
        // Sem rede/sessão: guarda no aparelho com a MESMA chave (enviado depois, sem duplicar).
        todasRecusadas = false;
        try {
          // eslint-disable-next-line no-await-in-loop
          await guardarRemanejamento(
            {
              animalIds: g.animalIds,
              sourceLotId: g.origemLoteId,
              targetLotId: g.destinoLoteId,
              date: e.data,
              motivo,
              tenantId: e.tenantId,
              gtaConfirmada: false,
              manterPasto: false,
              chave,
            },
            {
              label: concordar(
                `Apartação · ${g.animalIds.length} animal(is) → ${nome(g.destinoLoteId)}`
              ),
              sentOnce: cls === 'network',
              motivo: 'Sem conexão',
            }
          );
          fila = true;
          entrou += g.animalIds.length;
        } catch (qe) {
          falhas.push(`→ ${nome(g.destinoLoteId)}: ${msgDe(qe)}`);
        }
        continue;
      }
      if (res.data && res.data.success === false) {
        falhas.push(`→ ${nome(g.destinoLoteId)}: ${res.data.error || 'recusado'}`);
        continue;
      }
      entrou += Number(res.data?.transferred ?? g.animalIds.length);
    } catch (err) {
      todasRecusadas = false;
      falhas.push(`→ ${nome(g.destinoLoteId)}: ${msgDe(err)}`);
    }
  }

  const mensagem = falhas.length > 0 ? falhas.slice(0, 3).join('; ') : undefined;
  if (entrou === 0) {
    return {
      chave: 'REMANEJAMENTO',
      status: todasRecusadas ? 'recusado' : 'pendente',
      total,
      entrou: 0,
      mensagem,
    };
  }
  return {
    chave: 'REMANEJAMENTO',
    status: entrou < total ? 'pendente' : fila ? 'fila' : 'feito',
    total,
    entrou,
    mensagem,
  };
}

/**
 * Roda as operações na ordem de gravação. Uma operação que falha NÃO impede as seguintes (o
 * resumo diz o que entrou e o que ficou pendente). Quem vai ao lote de desmama pela própria RPC de
 * desmama NÃO deve vir também em `remanejamentos` (quem monta a entrada o exclui).
 */
export async function executarSessaoCurral(e: EntradaSessaoCurral): Promise<ResultadoOperacao[]> {
  const out: ResultadoOperacao[] = [];
  out.push(await opPesagens(e));
  out.push(await opSanitario(e));
  out.push(await opCastracao(e));
  out.push(await opDesmama(e));
  out.push(await opRemanejamento(e));
  return out;
}
