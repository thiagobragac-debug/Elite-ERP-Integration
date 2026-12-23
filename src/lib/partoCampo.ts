import { supabase } from './supabase';
import { classifyError } from './offlineJobs';
import { guardarEventoReprodutivo } from './offlineJobHandlers';
import { criasParaEnvio, type CriaParto } from '../pages/Bovinocultura/components/CriasDoParto';

export interface PartoCampo {
  tenantId: string;
  fazendaId: string | null;
  mae: { id: string; brinco?: string };
  data: string;
  crias: CriaParto[];
  comAjuda: boolean;
  /** Mesma chave na nova tentativa: o servidor não grava o parto duas vezes. */
  chave: string;
}

/** Evento de parto no formato do servidor: tira a matriz de prenha e cadastra as crias vivas com mãe, pai e raça. */
export const montarParto = (p: PartoCampo) => {
  const resultado = p.crias.every((c) => !c.vivo)
    ? 'Natimorto'
    : p.comAjuda
      ? 'Distocia'
      : 'Normal';
  return {
    reproPayload: {
      animal_id: p.mae.id,
      tipo_evento: 'Parto',
      data_evento: p.data,
      resultado,
      status: 'completed',
      dificuldade_parto: p.comAjuda ? 2 : 1,
      observacoes: 'Lançado no Modo Campo',
      crias: criasParaEnvio(p.crias),
      cadastrar_crias: true,
    },
    animalId: p.mae.id,
    resultado,
    produtos: [] as unknown[],
    insertPayload: { tenant_id: p.tenantId, fazenda_id: p.fazendaId } as Record<string, unknown>,
    chave: p.chave,
  };
};

/** Envia o parto; sem sinal, guarda no aparelho. Recusa do servidor (regra) vira erro para a tela mostrar. */
export async function registrarPartoCampo(p: PartoCampo): Promise<'sent' | 'queued'> {
  const evento = montarParto(p);
  const guardar = async (sentOnce: boolean, motivo: string) => {
    await guardarEventoReprodutivo(evento, {
      tenantId: p.tenantId,
      label: `Nascimento · matriz ${p.mae.brinco ?? '—'} · ${p.data.split('-').reverse().join('/')}`,
      sentOnce,
      motivo,
    });
    return 'queued' as const;
  };
  if (typeof navigator !== 'undefined' && !navigator.onLine) {
    return guardar(false, 'Sem conexão');
  }
  const { error, status } = (await supabase.rpc('register_reproduction_event_idem', {
    p_chave: evento.chave,
    p_repro_payload: evento.reproPayload,
    p_animal_id: evento.animalId,
    p_resultado: evento.resultado,
    p_produtos: evento.produtos,
    p_insert_payload: evento.insertPayload,
  } as never)) as unknown as { error: { message?: string; code?: string } | null; status?: number };
  if (!error) {
    return 'sent';
  }
  if (classifyError(error, status) !== 'rejected') {
    return guardar(true, 'Sem conexão com o servidor');
  }
  throw new Error(error.message || 'O servidor recusou o parto.');
}
