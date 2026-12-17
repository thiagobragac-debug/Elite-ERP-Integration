/**
 * VEN-06: contas do hedge de um contrato de venda. O resultado é medido contra o preço de AJUSTE do contrato futuro
 * (ou o de encerramento), nunca contra o físico à vista; sem esse preço não há resultado a mostrar.
 */
export interface HedgeLinha {
  status?: string | null;
  preco_travado: number | string;
  quantidade_arroba: number | string;
  preco_ajuste_atual?: number | string | null;
  preco_encerramento?: number | string | null;
  custos?: number | string | null;
}

const n = (v: unknown) => (v === null || v === undefined || v === '' ? null : Number(v));

/** Volume protegido por N contratos de `tamanho` arrobas. */
export function arrobasDeContratos(contratos: number, tamanho: number): number {
  return contratos > 0 && tamanho > 0 ? contratos * tamanho : 0;
}

/** Quantos contratos inteiros cabem em `arrobas` e quanto sobra descoberto (arredonda para baixo). */
export function contratosParaArrobas(arrobas: number, tamanho: number) {
  if (!(arrobas > 0) || !(tamanho > 0)) {
    return { contratos: 0, cobertas: 0, descobertas: Math.max(0, arrobas || 0) };
  }
  const contratos = Math.floor(arrobas / tamanho);
  const cobertas = contratos * tamanho;
  return { contratos, cobertas, descobertas: Math.round((arrobas - cobertas) * 100) / 100 };
}

/**
 * Resultado = (preço travado − preço de ajuste atual ou de encerramento) × arrobas − custos.
 * `null` = falta o preço de ajuste: a tela deve pedir, em vez de usar o CEPEA.
 */
export function resultadoDoHedge(h: HedgeLinha): number | null {
  const ref = h.status === 'ENCERRADA' ? n(h.preco_encerramento) : n(h.preco_ajuste_atual);
  if (ref === null || Number.isNaN(ref)) {
    return null;
  }
  const r = (Number(h.preco_travado) - ref) * Number(h.quantidade_arroba) - (n(h.custos) ?? 0);
  return Math.round(r * 100) / 100;
}

/** Preço de venda esperado no físico: travado + base da praça (R$/@, com sinal). */
export function precoLiquidoEsperado(precoTravado: number, base: number): number {
  return Math.round((precoTravado + (base || 0)) * 100) / 100;
}
