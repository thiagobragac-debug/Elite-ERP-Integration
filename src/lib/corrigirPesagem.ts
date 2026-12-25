import { supabase } from './supabase';
import { semSinalAgora } from './conexao';
import { discardJob, type OfflineJob } from './offlineJobs';
import { salvarPesagens, type PesagemRow, type PesagensPayload } from './offlineJobHandlers';

/** Pesagem de um animal num dia que ainda está guardada neste aparelho, sozinha no lançamento. */
export function pesagemGuardada(
  jobs: OfflineJob[],
  animalId: string,
  data: string
): { job: OfflineJob; linha: PesagemRow } | null {
  for (const job of jobs) {
    const rows = job.kind === 'pesagens_insert' ? (job.payload as PesagensPayload).rows : [];
    if (rows.length === 1 && rows[0].animal_id === animalId && rows[0].data_pesagem === data) {
      return { job, linha: rows[0] };
    }
  }
  return null;
}

/** Peso guardado no aparelho para o animal naquele dia (também dentro de um lançamento de vários). */
export function pesoGuardado(jobs: OfflineJob[], animalId: string, data: string): number | null {
  for (const job of jobs) {
    if (job.kind === 'pesagens_insert') {
      const linha = (job.payload as PesagensPayload).rows.find(
        (r) => r.animal_id === animalId && r.data_pesagem === data
      );
      if (linha) {
        return linha.peso;
      }
    }
  }
  return null;
}

/**
 * Troca o peso já lançado de um animal num dia. Se ele ainda não saiu do aparelho, troca o lançamento
 * guardado; se já foi enviado, altera no servidor (não há correção sem sinal de um peso já enviado).
 */
export async function corrigirPesagem(
  jobs: OfflineJob[],
  p: { tenantId: string; animalId: string; brinco: string; data: string; peso: number }
): Promise<'saved' | 'queued'> {
  const guardada = pesagemGuardada(jobs, p.animalId, p.data);
  if (guardada) {
    // grava o novo antes de soltar o antigo: se o servidor recusar, o antigo continua guardado
    const r = await salvarPesagens([{ ...guardada.linha, peso: p.peso }], {
      brincos: { [p.animalId]: p.brinco },
      label: guardada.job.label,
      temSinal: () => !semSinalAgora(),
    });
    await discardJob(guardada.job.id);
    return r;
  }
  if (pesoGuardado(jobs, p.animalId, p.data) !== null) {
    throw new Error(
      'Este peso está guardado junto com o de outros animais. Corrija depois que ele for enviado.'
    );
  }
  if (semSinalAgora()) {
    throw new Error('Este peso já foi enviado: para corrigir é preciso ter sinal.');
  }
  const { data, error } = await supabase
    .from('pesagens')
    .update({ peso: p.peso })
    .eq('tenant_id', p.tenantId)
    .eq('animal_id', p.animalId)
    .eq('data_pesagem', p.data)
    .is('deleted_at', null)
    .select('id');
  if (error) {
    throw error;
  }
  if (!data || data.length === 0) {
    throw new Error('Pesagem não encontrada ou sem permissão para alterar.');
  }
  return 'saved';
}
