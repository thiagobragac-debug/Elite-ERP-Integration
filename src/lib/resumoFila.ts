import type { JobKind, OfflineJob } from './offlineJobs';

const NOMES: Record<JobKind, string> = {
  pesagens_insert: 'Pesagem',
  health_event: 'Vacina/tratamento',
  nutricao_trato: 'Trato',
  reproducao_evento: 'Reprodução',
  remanejar_animais: 'Troca de lote',
  associar_lote: 'Entrada em lote',
  baixar_animais: 'Baixa',
  mover_pasto_animais: 'Troca de pasto',
  mover_pasto_lote: 'Lote de pasto',
  cadastrar_animal: 'Cadastro de animal',
  castrar_animais: 'Castração',
  desmamar_bezerros: 'Desmama',
  leitura_cocho: 'Nota de cocho',
  sobra_trato: 'Sobra de cocho',
};

/** BOV-A-11: quantos lançamentos de cada tipo esperam envio (ex.: "Pesagem: 2 · Baixa: 1"). */
export function resumoFila(jobs: Pick<OfflineJob, 'kind' | 'state'>[]): string {
  const total = new Map<JobKind, number>();
  jobs
    .filter((j) => j.state === 'pending')
    .forEach((j) => total.set(j.kind, (total.get(j.kind) ?? 0) + 1));
  return [...total].map(([k, n]) => `${NOMES[k] ?? k}: ${n}`).join(' · ');
}
