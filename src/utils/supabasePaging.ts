/**
 * O PostgREST/Supabase corta qualquer SELECT em 1.000 linhas (max-rows).
 * Esta função percorre as páginas com .range() até acabar, para consultas que
 * precisam do conjunto COMPLETO (ex.: todos os animais de um lote grande).
 *
 * A consulta recebida DEVE ter ordenação estável (ex.: .order('id')),
 * senão linhas podem repetir/faltar entre páginas.
 */
export async function fetchAllRows<T>(
  build: (
    from: number,
    to: number
  ) => PromiseLike<{ data: T[] | null; error: { message: string } | null }>,
  pageSize = 1000,
  maxRows = 50000
): Promise<T[]> {
  const all: T[] = [];
  for (let from = 0; from < maxRows; from += pageSize) {
    const { data, error } = await build(from, from + pageSize - 1);
    if (error) {
      throw new Error(error.message);
    }
    const rows = data ?? [];
    all.push(...rows);
    if (rows.length < pageSize) {
      break;
    }
  }
  return all;
}

/** Quebra um array em blocos (para .in() com muitos ids sem estourar a URL). */
export function chunk<T>(items: T[], size: number): T[][] {
  const out: T[][] = [];
  for (let i = 0; i < items.length; i += size) {
    out.push(items.slice(i, i + size));
  }
  return out;
}
