import type { Row } from './lcdprMapeamento';

/**
 * LCDPR em regime de caixa com baixa parcial (FIN-04): cada baixa em dinheiro (titulos_baixas, tipo DINHEIRO,
 * não estornada) vira uma linha na data em que o dinheiro se moveu, com origem_id = id da baixa.
 * Compensação de adiantamento não entra (não houve dinheiro; o adiantamento já foi lançado quando pago).
 *
 * Título legado, sem nenhuma baixa registrada, continua pelo caminho antigo (título inteiro na data do pagamento).
 * Título já importado antes desta regra (origem_id = id do título) não é importado de novo pelas baixas.
 */
interface EntradaBaixas {
  receber: Row[];
  pagar: Row[];
  /** Baixas em dinheiro do período (já filtradas: DINHEIRO, não estornadas). */
  baixas: Row[];
  /** Títulos das baixas (descrição, categoria, parceiro, fazenda, conta), por id. */
  titulosDasBaixas: Map<string, Row>;
  /** Ids de títulos que têm QUALQUER baixa registrada (dinheiro ou compensação, de qualquer ano). */
  titulosComBaixa: Set<string>;
  jaImportados: Set<string>;
}

export const combinarTitulosEBaixas = (e: EntradaBaixas): { receber: Row[]; pagar: Row[] } => {
  const legado = (rows: Row[]) => rows.filter((t) => !e.titulosComBaixa.has(String(t.id)));
  const receber = legado(e.receber);
  const pagar = legado(e.pagar);
  for (const b of e.baixas) {
    if (e.jaImportados.has(String(b.titulo_id))) {
      continue;
    }
    const t = e.titulosDasBaixas.get(String(b.titulo_id));
    if (!t) {
      continue;
    }
    const linha: Row = {
      id: b.id,
      titulo_id: b.titulo_id,
      titulo_valor_total: t.valor_total,
      romaneio_id: t.romaneio_id,
      descricao: t.descricao,
      categoria_id: t.categoria_id,
      fazenda_id: t.fazenda_id,
      conta_bancaria_id: b.conta_bancaria_id || t.conta_bancaria_id,
      valor_baixado: b.valor_movimento,
      valor_total: b.valor_principal,
      documento: t.documento,
      nota_entrada_id: t.nota_entrada_id,
      nota_saida_id: t.nota_saida_id,
      financiamento_id: t.financiamento_id,
      valor_juros: t.valor_juros,
      valor_original: t.valor_original,
      // só para a exportação contábil (o livro não usa)
      data_vencimento: t.data_vencimento,
      data_emissao: t.data_emissao,
      centro_custo: t.centro_custo,
      encargos_baixa: b.juros_multa,
      desconto_baixa: b.desconto,
    };
    if (b.titulo_tipo === 'RECEBER') {
      receber.push({ ...linha, cliente_id: t.cliente_id, data_recebimento: b.data });
    } else {
      pagar.push({ ...linha, fornecedor_id: t.fornecedor_id, data_pagamento: b.data });
    }
  }
  return { receber, pagar };
};

/**
 * Colunas a buscar no título de cada baixa. Cada tabela tem só o seu parceiro: pedir a coluna da outra
 * derruba a consulta com 42703 e a importação inteira não grava nada.
 */
export const colunasTituloDaBaixa = (tabela: 'contas_pagar' | 'contas_receber'): string =>
  `id, descricao, categoria_id, fazenda_id, conta_bancaria_id, documento, data_vencimento, data_emissao, centro_custo, ${
    tabela === 'contas_pagar'
      ? 'fornecedor_id, nota_entrada_id, financiamento_id, valor_juros, valor_original, valor_total'
      : 'cliente_id, nota_saida_id, romaneio_id, valor_total'
  }`;
