/**
 * Trava otimista de edição (UX-06): o formulário guarda o `updated_at` que leu e o UPDATE só vale se a linha
 * ainda tiver esse mesmo valor. Zero linhas afetadas = outra pessoa salvou antes. Substitui o record_locks.
 */
export const MSG_CONFLITO_EDICAO =
  'Este registro foi alterado por outra pessoa. Recarregue para ver a versão atual.';

/** Lança o aviso de conflito quando havia `updated_at` lido e nenhuma linha foi atualizada. */
export function exigirLinhaAtualizada(
  linhas: unknown[] | null | undefined,
  updatedAtLido: string | null | undefined
): void {
  if (updatedAtLido && (!linhas || linhas.length === 0)) {
    throw new Error(MSG_CONFLITO_EDICAO);
  }
}
