/**
 * "Faturado no ano" (VEN-03): o que foi faturado de fato, não o que foi pedido.
 * = notas de saída não canceladas do ano + acertos de romaneio do ano que ainda não têm nota.
 */
export interface NotaFaturada {
  valor_total: number | string | null;
  data_emissao: string | null;
}
export interface AcerteRomaneio {
  id: string;
  valor_bruto: number | string | null;
  acerto_data: string | null;
}
export interface DocumentoFaturado {
  data: string;
  valor: number;
  origem: 'nota' | 'acerto';
}

export function montarFaturado(
  notas: NotaFaturada[],
  acertos: AcerteRomaneio[],
  romaneiosComNota: Set<string>
): DocumentoFaturado[] {
  const docs: DocumentoFaturado[] = [];
  for (const n of notas) {
    if (n.data_emissao) {
      docs.push({ data: n.data_emissao, valor: Number(n.valor_total || 0), origem: 'nota' });
    }
  }
  for (const r of acertos) {
    if (r.acerto_data && !romaneiosComNota.has(r.id)) {
      docs.push({ data: r.acerto_data, valor: Number(r.valor_bruto || 0), origem: 'acerto' });
    }
  }
  return docs;
}

export const somaFaturado = (docs: DocumentoFaturado[]) => docs.reduce((a, d) => a + d.valor, 0);
