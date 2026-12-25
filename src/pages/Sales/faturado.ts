/**
 * "Faturado no ano" (VEN-03): o que foi faturado de fato, não o que foi pedido.
 * = notas de saída não canceladas do ano + acertos de romaneio do ano que ainda não têm nota − o que os
 * clientes devolveram no ano.
 */
interface NotaFaturada {
  valor_total: number | string | null;
  data_emissao: string | null;
}
interface AcerteRomaneio {
  id: string;
  valor_bruto: number | string | null;
  acerto_data: string | null;
}
interface DevolucaoVenda {
  valor: number | string | null;
  created_at: string | null;
}
interface DocumentoFaturado {
  data: string;
  valor: number;
  origem: 'nota' | 'acerto' | 'devolucao';
}

export function montarFaturado(
  notas: NotaFaturada[],
  acertos: AcerteRomaneio[],
  romaneiosComNota: Set<string>,
  devolucoes: DevolucaoVenda[] = []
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
  for (const d of devolucoes) {
    if (d.created_at) {
      // a tela compara por dia, no horário de Brasília
      const dia = new Date(d.created_at).toLocaleDateString('en-CA', {
        timeZone: 'America/Sao_Paulo',
      });
      docs.push({ data: dia, valor: -Number(d.valor || 0), origem: 'devolucao' });
    }
  }
  return docs;
}

export const somaFaturado = (docs: DocumentoFaturado[]) => docs.reduce((a, d) => a + d.valor, 0);
