/**
 * Custo do animal vindo do motor único do servidor (PCT-14 / INT-02):
 * `custo_animais_resumo` (uma linha por animal, com os componentes) e `custo_animal_itens` (as linhas do extrato).
 * Nenhuma tela soma custo por conta própria: elas mostram o que o servidor devolve, então o mesmo animal tem
 * o mesmo total no dossiê, na margem da venda, no Financeiro e no painel.
 */

export interface CustoAnimalResumo {
  animal_id?: string;
  aquisicao?: number | string | null;
  nutricao?: number | string | null;
  sanidade?: number | string | null;
  reproducao?: number | string | null;
  estoque?: number | string | null;
  maquinario?: number | string | null;
  frete?: number | string | null;
  despesas?: number | string | null;
  total?: number | string | null;
  status?: string | null;
  lote_id?: string | null;
  e_perda?: boolean | null;
}

export interface CustoDoDossie {
  aquisicao: number;
  nutricao: number;
  sanidade: number;
  reproducao: number;
  /** Saída de estoque apropriada, maquinário, frete e despesas rateadas. */
  diversos: number;
  total: number;
}

export interface CustoAnimalItem {
  data: string | null;
  componente: string;
  valor: number | string;
  descricao: string;
  fase: string | null;
  origem: string;
  origem_id: string;
}

export type CategoriaCusto =
  | 'Aquisição'
  | 'Nutrição'
  | 'Sanidade'
  | 'Reprodução'
  | 'Diversos / Rateio';

const num = (v: unknown): number => {
  const n = Number(v ?? 0);
  return Number.isFinite(n) ? n : 0;
};

/** Agrupa os componentes do motor nas cinco linhas do dossiê. O total é o do servidor (não é recalculado). */
export function custoDoDossie(row?: CustoAnimalResumo | null): CustoDoDossie {
  const r = row ?? {};
  const diversos = num(r.estoque) + num(r.maquinario) + num(r.frete) + num(r.despesas);
  return {
    aquisicao: num(r.aquisicao),
    nutricao: num(r.nutricao),
    sanidade: num(r.sanidade),
    reproducao: num(r.reproducao),
    diversos,
    total: num(r.total),
  };
}

export function categoriaDoComponente(componente: string): CategoriaCusto {
  switch (componente) {
    case 'AQUISICAO':
      return 'Aquisição';
    case 'NUTRICAO':
      return 'Nutrição';
    case 'SANIDADE':
    case 'SANIDADE_SERVICO':
      return 'Sanidade';
    case 'REPRODUCAO':
      return 'Reprodução';
    default:
      return 'Diversos / Rateio';
  }
}

/** Soma dos itens por categoria (para conferir o extrato com os totais do dossiê). */
export function somaPorCategoria(itens: CustoAnimalItem[]): Record<CategoriaCusto, number> {
  const soma: Record<CategoriaCusto, number> = {
    Aquisição: 0,
    Nutrição: 0,
    Sanidade: 0,
    Reprodução: 0,
    'Diversos / Rateio': 0,
  };
  for (const i of itens) {
    soma[categoriaDoComponente(i.componente)] += num(i.valor);
  }
  return soma;
}

/** Resultado do animal vendido: receita menos o custo total do motor; sem venda só há custo acumulado. */
export function resultadoDoAnimal(
  custoTotal: number,
  valorVenda: number | null | undefined
): { semVenda: boolean; valor: number } {
  const receita = num(valorVenda);
  if (!receita) {
    return { semVenda: true, valor: custoTotal };
  }
  return { semVenda: false, valor: receita - custoTotal };
}
