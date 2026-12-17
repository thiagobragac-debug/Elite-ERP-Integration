/**
 * Busca todas as linhas de uma consulta paginando de 1.000 em 1.000 (o teto da API do Supabase) — FRO-19.
 * `buscarPagina(de, ate)` faz a consulta já com os filtros da tela e o `.range(de, ate)` pedido.
 * Para quando uma página vem incompleta ou quando chega ao `teto` (trava contra consulta sem fim).
 */
export async function buscarTodasAsLinhas<T>(
  buscarPagina: (
    de: number,
    ate: number
  ) => PromiseLike<{ data: T[] | null; error: { message?: string } | null }>,
  { porPagina = 1000, teto = 50000 }: { porPagina?: number; teto?: number } = {}
): Promise<{ linhas: T[]; truncado: boolean }> {
  const linhas: T[] = [];
  for (let de = 0; de < teto; de += porPagina) {
    const { data, error } = await buscarPagina(de, de + porPagina - 1);
    if (error) {
      throw new Error(error.message || 'Falha ao buscar os dados.');
    }
    const pagina = data ?? [];
    linhas.push(...pagina);
    if (pagina.length < porPagina) {
      return { linhas, truncado: false };
    }
  }
  return { linhas, truncado: true };
}
