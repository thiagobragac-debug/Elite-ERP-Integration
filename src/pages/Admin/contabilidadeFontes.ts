import { supabase } from '../../lib/supabase';
import { paraLancamento, type NomesContabeis, type Regime } from '../../utils/contabilidade';
import { lerPorIds, lerTudo } from '../../utils/supabasePaging';
import { carregarCaixaDoPeriodo } from '../Finance/LCDPR/utils/caixaDoPeriodo';

/** Lê tudo o que o arquivo precisa, sem o corte de 1.000 linhas do servidor. Lança erro se algo falhar. */
export const carregarLancamentos = async (
  tenantId: string,
  regime: Regime,
  de: string,
  ate: string
) => {
  const completo = { completo: true };
  const ok = <T>(r: { data: T[]; error: unknown }) => {
    if (r.error) {
      throw r.error;
    }
    return r.data;
  };
  let pagar: any[];
  let receber: any[];
  if (regime === 'competencia') {
    const colunas =
      'descricao, documento, data_emissao, data_vencimento, valor_total, valor_original, juros_multa, desconto, status, categoria_id, fazenda_id, centro_custo';
    const titulos = (tabela: 'contas_pagar' | 'contas_receber', parceiro: string) =>
      lerTudo<any>(
        (supabase.from(tabela) as any)
          .select(`${colunas}, ${parceiro}`)
          .eq('tenant_id', tenantId)
          .neq('status', 'CANCELADO')
          // sem emissão vale o vencimento
          .or(
            `and(data_emissao.gte.${de},data_emissao.lte.${ate}),and(data_emissao.is.null,data_vencimento.gte.${de},data_vencimento.lte.${ate})`
          )
          .order('id'),
        completo
      );
    const [p, r] = await Promise.all([
      titulos('contas_pagar', 'fornecedor_id'),
      titulos('contas_receber', 'cliente_id'),
    ]);
    pagar = ok(p);
    receber = ok(r);
  } else {
    // Adiantamento é dinheiro que se moveu; a compensação dele contra o título não é (e não vem na consulta).
    const [caixa, adi] = await Promise.all([
      carregarCaixaDoPeriodo({ tenantId, de, ate }),
      lerTudo<any>(
        (supabase as any)
          .from('adiantamentos')
          .select('id, tipo, descricao, valor, data, parceiro_id, fazenda_id')
          .eq('tenant_id', tenantId)
          .eq('origem', 'DINHEIRO')
          .neq('status', 'CANCELADO')
          .gte('data', de)
          .lte('data', ate)
          .order('id'),
        completo
      ),
    ]);
    const adiantamentos = ok(adi);
    const linhaDe = (a: any) => ({
      descricao: `Adiantamento${a.descricao ? `: ${a.descricao}` : ''}`,
      valor_baixado: a.valor,
      fazenda_id: a.fazenda_id,
    });
    pagar = [
      ...caixa.pagar,
      ...adiantamentos
        .filter((a) => a.tipo !== 'CLIENTE')
        .map((a) => ({ ...linhaDe(a), fornecedor_id: a.parceiro_id, data_pagamento: a.data })),
    ];
    receber = [
      ...caixa.receber,
      ...adiantamentos
        .filter((a) => a.tipo === 'CLIENTE')
        .map((a) => ({ ...linhaDe(a), cliente_id: a.parceiro_id, data_recebimento: a.data })),
    ];
  }

  const idsParceiro = [
    ...new Set(
      [...pagar.map((t) => t.fornecedor_id), ...receber.map((t) => t.cliente_id)]
        .filter(Boolean)
        .map(String)
    ),
  ];
  const [parceiros, categorias, fazendas] = await Promise.all([
    lerPorIds<any>(idsParceiro, (bloco) =>
      supabase.from('parceiros').select('id, nome, cnpj_cpf').in('id', bloco).order('id')
    ),
    lerTudo<any>(
      supabase.from('categorias_sistema').select('id, nome').eq('tenant_id', tenantId).order('id')
    ).then(ok),
    lerTudo<any>(
      supabase.from('fazendas').select('id, nome').eq('tenant_id', tenantId).order('id')
    ).then(ok),
  ]);
  const nomes: NomesContabeis = {
    parceiros: new Map(parceiros.map((p) => [String(p.id), p])),
    categorias: new Map(categorias.map((c) => [String(c.id), String(c.nome)])),
    fazendas: new Map(fazendas.map((f) => [String(f.id), String(f.nome)])),
  };
  return [
    ...pagar.map((c) => paraLancamento('Pagar', c, regime, nomes)),
    ...receber.map((c) => paraLancamento('Receber', c, regime, nomes)),
  ];
};
