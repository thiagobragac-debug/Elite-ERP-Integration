import { supabase } from '../../../../lib/supabase';
import { lerPorIds, lerTudo } from '../../../../utils/supabasePaging';
import { somarDiasData } from '../../../../utils/date';
import { colunasTituloDaBaixa, combinarTitulosEBaixas } from './lcdprBaixas';
import type { Row } from './lcdprMapeamento';

/** contas_pagar quita como PAGO; contas_receber como RECEBIDO (valores reais do banco). */
export const STATUS_PAGOS = ['PAGO', 'RECEBIDO'];

/**
 * Tudo o que entrou e saiu em dinheiro por título no período (regime de caixa), sem o corte de 1.000 linhas do
 * servidor: uma linha por baixa, mais os títulos antigos pagos sem baixa registrada. É a fonte do LCDPR e da
 * exportação contábil: se alguma leitura falhar, lança erro (livro incompleto é pior que nenhum).
 *
 * Os títulos antigos vêm numa janela 2 dias mais larga (as colunas são timestamptz): quem chama decide o dia exato
 * em America/Sao_Paulo com `dataCaixa`.
 */
export const carregarCaixaDoPeriodo = async (p: {
  tenantId: string;
  /** AAAA-MM-DD */
  de: string;
  /** AAAA-MM-DD */
  ate: string;
}): Promise<{ receber: Row[]; pagar: Row[] }> => {
  const completo = { completo: true };
  const janelaDe = `${somarDiasData(p.de, -2)}T00:00:00Z`;
  const janelaAte = `${somarDiasData(p.ate, 2)}T23:59:59Z`;
  const pagos = (tabela: 'contas_pagar' | 'contas_receber', coluna: string) =>
    lerTudo<Row>(
      (supabase.from(tabela) as any)
        .select('*')
        .eq('tenant_id', p.tenantId)
        .in('status', STATUS_PAGOS)
        .gte(coluna, janelaDe)
        .lte(coluna, janelaAte)
        .order('id'),
      completo
    );
  const [rec, pag, bai] = await Promise.all([
    pagos('contas_receber', 'data_recebimento'),
    pagos('contas_pagar', 'data_pagamento'),
    lerTudo<Row>(
      (supabase as any)
        .from('titulos_baixas')
        .select('*')
        .eq('tenant_id', p.tenantId)
        .eq('tipo', 'DINHEIRO')
        .eq('estornada', false)
        .gte('data', p.de)
        .lte('data', p.ate)
        .order('id'),
      completo
    ),
  ]);
  const falha = rec.error || pag.error || bai.error;
  if (falha) {
    throw falha;
  }

  // Baixa parcial (FIN-04): cada baixa em dinheiro é uma linha, na data em que o dinheiro se moveu.
  const idsDe = (tipo: string) => [
    ...new Set(bai.data.filter((b) => b.titulo_tipo === tipo).map((b) => String(b.titulo_id))),
  ];
  const titulosDe = (tabela: 'contas_pagar' | 'contas_receber', ids: string[]) =>
    lerPorIds<Row>(
      ids,
      (bloco) =>
        (supabase.from(tabela) as any)
          .select(colunasTituloDaBaixa(tabela))
          .in('id', bloco)
          .order('id'),
      completo
    );
  const [tPagar, tReceber, comBaixa] = await Promise.all([
    titulosDe('contas_pagar', idsDe('PAGAR')),
    titulosDe('contas_receber', idsDe('RECEBER')),
    // Título legado, sem nenhuma baixa registrada, segue inteiro: aqui só se descobre quem TEM baixa.
    lerPorIds<Row>(
      [...rec.data, ...pag.data].map((t) => String(t.id)),
      (bloco) =>
        (supabase as any)
          .from('titulos_baixas')
          .select('titulo_id')
          .eq('tenant_id', p.tenantId)
          .in('titulo_id', bloco)
          .order('id'),
      completo
    ),
  ]);
  return combinarTitulosEBaixas({
    receber: rec.data,
    pagar: pag.data,
    baixas: bai.data,
    titulosDasBaixas: new Map([...tPagar, ...tReceber].map((t) => [String(t.id), t])),
    titulosComBaixa: new Set(comBaixa.map((b) => String(b.titulo_id))),
    jaImportados: new Set<string>(),
  });
};
