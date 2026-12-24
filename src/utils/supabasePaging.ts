const PAGINA = 1000;
const TETO_LINHAS = 200000;
const mensagemTeto = (n: number) =>
  `São mais de ${n.toLocaleString('pt-BR')} registros: reduza o período ou escolha uma fazenda.`;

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
  maxRows = TETO_LINHAS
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
      return all;
    }
  }
  // cortar calado faria a tela somar uma parte como se fosse o todo
  throw new Error(mensagemTeto(maxRows));
}

/** Como `fetchAllRows`, com até 4 páginas ao mesmo tempo: para relatório que soma o rebanho inteiro. */
export async function lerPaginasEmParalelo<T>(
  build: Parameters<typeof fetchAllRows<T>>[0]
): Promise<T[]> {
  const pagina = async (n: number) => {
    const { data, error } = await build(n * PAGINA, (n + 1) * PAGINA - 1);
    if (error) {
      throw new Error(error.message);
    }
    return data ?? [];
  };
  const todas = await pagina(0);
  let cheia = todas.length === PAGINA;
  for (let n = 1; cheia; n += 4) {
    if (n * PAGINA >= TETO_LINHAS) {
      throw new Error(mensagemTeto(TETO_LINHAS));
    }
    // eslint-disable-next-line no-await-in-loop
    const grupo = await Promise.all([n, n + 1, n + 2, n + 3].map(pagina));
    grupo.forEach((g) => todas.push(...g));
    cheia = grupo.every((g) => g.length === PAGINA);
  }
  return todas;
}

/** O que a consulta do Supabase precisa oferecer para ser lida por páginas. */
interface ConsultaPaginavel<T> {
  range: (
    from: number,
    to: number
  ) => PromiseLike<{ data: T[] | null; error: { message: string; code?: string } | null }>;
}

/**
 * Lê TODAS as linhas de uma consulta e devolve no mesmo formato do Supabase (`{ data, error }`), para trocar
 * `await consulta` por `await lerTudo(consulta)`. Use em tudo o que soma, exporta ou compara: `.limit(5000)`
 * não adianta, o servidor entrega no máximo 1.000.
 *
 * A consulta DEVE ter ordenação estável (termine com `.order('id')`), senão linhas repetem ou faltam entre páginas.
 *
 * `completo: true` (livro fiscal): só para quando o servidor devolve uma página vazia. Custa uma consulta a mais,
 * mas não depende de o teto do projeto ser mesmo 1.000. Passou do teto de segurança: devolve erro, nunca uma parte.
 */
export async function lerTudo<T>(
  consulta: ConsultaPaginavel<T>,
  { completo = false, teto = TETO_LINHAS }: { completo?: boolean; teto?: number } = {}
): Promise<{ data: T[]; error: { message: string; code?: string } | null }> {
  const todas: T[] = [];
  while (todas.length <= teto) {
    // eslint-disable-next-line no-await-in-loop
    const { data, error } = await consulta.range(todas.length, todas.length + PAGINA - 1);
    if (error) {
      return { data: [], error };
    }
    const linhas = data ?? [];
    todas.push(...linhas);
    if (linhas.length === 0 || (!completo && linhas.length < PAGINA)) {
      return { data: todas, error: null };
    }
  }
  return { data: [], error: { message: mensagemTeto(teto) } };
}

/** Busca por uma lista grande de ids, em blocos (a URL tem limite) e lendo cada bloco até o fim. Erro interrompe. */
export async function lerPorIds<T>(
  ids: string[],
  consulta: (bloco: string[]) => ConsultaPaginavel<T>,
  opcoes: { completo?: boolean } = {}
): Promise<T[]> {
  const out: T[] = [];
  // 4 blocos por vez: rápido sem abrir dezenas de conexões
  for (const grupo of chunk(chunk(ids, 200), 4)) {
    // eslint-disable-next-line no-await-in-loop
    const respostas = await Promise.all(grupo.map((bloco) => lerTudo(consulta(bloco), opcoes)));
    for (const { data, error } of respostas) {
      if (error) {
        throw error;
      }
      out.push(...data);
    }
  }
  return out;
}

/** Quebra um array em blocos (para .in() com muitos ids sem estourar a URL). */
export function chunk<T>(items: T[], size: number): T[][] {
  const out: T[][] = [];
  for (let i = 0; i < items.length; i += size) {
    out.push(items.slice(i, i + size));
  }
  return out;
}
