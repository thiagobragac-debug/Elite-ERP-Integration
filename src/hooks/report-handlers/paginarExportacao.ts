/**
 * FRO-18: o servidor entrega no máximo 1.000 linhas por consulta. A exportação percorre as páginas
 * até completar o total, sem repetir quando o relatório não pagina (devolve sempre o mesmo conjunto).
 */
export async function paginarExportacao<
  T extends { data: unknown[]; totalCount?: number; error?: string | null },
>(buscar: (page: number, pageSize: number) => Promise<T>, limite = 10000, pageSize = 1000) {
  const primeira = await buscar(1, pageSize);
  const linhas = [...primeira.data];
  let anterior = JSON.stringify(primeira.data[0] ?? null);
  let ultima = primeira.data.length;
  for (let page = 2; ultima === pageSize && linhas.length < limite; page++) {
    const r = await buscar(page, pageSize);
    if (r.error) {
      // arquivo pela metade é pior que erro
      return { ...primeira, data: [], error: r.error };
    }
    const chave = JSON.stringify(r.data[0] ?? null);
    if (chave === anterior) {
      break;
    }
    anterior = chave;
    ultima = r.data.length;
    linhas.push(...r.data);
  }
  // parou no limite com a última página cheia: há (ou pode haver) mais linhas do que o arquivo traz
  const truncado =
    linhas.length > limite ||
    (linhas.length === limite &&
      ultima === pageSize &&
      (primeira.totalCount === undefined || primeira.totalCount > limite));
  return { ...primeira, data: linhas.slice(0, limite), truncado };
}
