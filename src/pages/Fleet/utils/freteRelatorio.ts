import type { Frete } from '../hooks/useFreights';

export type UnidadeUso = 'km' | 'h';

export interface LinhaFrete {
  chave: string;
  qtd: number;
  cabecas: number;
  /** custo só dos fretes que informam cabeças: o custo por cabeça não pode diluir frete sem cabeças */
  custoComCabecas: number;
  uso: number;
  /** unidade do medidor do caminhão; km e horas nunca são somados */
  unidade: UnidadeUso | null;
  custo: number;
  receita: number;
}

/** Agrupa fretes por uma chave: soma quantidade, cabeças, uso do caminhão, custo e receita (FRO-19). */
export function agruparFretes(
  lista: Frete[],
  chaveDe: (f: Frete) => string,
  unidadeDe?: (f: Frete) => UnidadeUso | null
): LinhaFrete[] {
  const mapa = new Map<string, LinhaFrete>();
  for (const f of lista) {
    const k = chaveDe(f);
    const l = mapa.get(k) || {
      chave: k,
      qtd: 0,
      cabecas: 0,
      custoComCabecas: 0,
      uso: 0,
      unidade: unidadeDe ? unidadeDe(f) : null,
      custo: 0,
      receita: 0,
    };
    const cab = Number(f.cabecas || 0);
    const custo = Number(f.custo_total || 0);
    l.qtd += 1;
    l.cabecas += cab;
    if (cab > 0) {
      l.custoComCabecas += custo;
    }
    l.uso += Number(f.uso || 0);
    l.custo += custo;
    l.receita += Number(f.valor_cobrado || 0);
    mapa.set(k, l);
  }
  return Array.from(mapa.values()).sort((a, b) => b.custo - a.custo);
}

/** R$ por cabeça só com os fretes que têm cabeças; null quando nenhum informa. */
export const custoPorCabeca = (
  l: Pick<LinhaFrete, 'cabecas' | 'custoComCabecas'>
): number | null => (l.cabecas > 0 ? l.custoComCabecas / l.cabecas : null);

/** R$ por km (caminhão em km) ou por hora (caminhão em horas); null sem uso ou sem medidor conhecido. */
export const custoPorUso = (l: Pick<LinhaFrete, 'uso' | 'custo' | 'unidade'>): number | null =>
  l.uso > 0 && l.unidade ? l.custo / l.uso : null;
