/**
 * V-11: valor do animal que já estava na fazenda quando o sistema começou a ser usado. Sem ele, a venda aparece
 * com margem maior do que a real.
 */
export type UnidadeValor = 'CAB' | 'ARROBA';

/** 1 @ viva = 30 kg de peso vivo (a mesma conta do cadastro de compra). */
const KG_VIVO_POR_ARROBA = 30;

/** Valor por cabeça a partir de R$/cabeça ou R$/@ viva. Sem preço, ou sem peso para a @, não há valor. */
export function valorPorCabeca(
  preco: number | null | undefined,
  unidade: UnidadeValor,
  pesoKg: number | null | undefined
): number | null {
  if (!preco || !(preco > 0)) {
    return null;
  }
  if (unidade === 'CAB') {
    return Math.round(preco * 100) / 100;
  }
  return pesoKg && pesoKg > 0
    ? Math.round(((preco * pesoKg) / KG_VIVO_POR_ARROBA) * 100) / 100
    : null;
}

interface LinhaComValor {
  valor_compra: number | null;
  peso_atual: number | null;
}

/** Preenche o valor só nas linhas que vieram sem ele; o que está na planilha não muda. */
export function preencherValorImplantacao<T extends LinhaComValor>(
  linhas: T[],
  preco: number | null,
  unidade: UnidadeValor
): T[] {
  return linhas.map((l) =>
    l.valor_compra === null
      ? { ...l, valor_compra: valorPorCabeca(preco, unidade, l.peso_atual) }
      : l
  );
}

/** Texto único do aviso (acerto, resumo do romaneio, DRE). Vazio quando não há o que avisar. */
export function avisoSemCustoOrigem(semCusto: unknown, vendidos: unknown): string {
  const n = Number(semCusto) || 0;
  const m = Number(vendidos) || 0;
  if (n <= 0 || m <= 0) {
    return '';
  }
  return `${n} de ${m} ${m === 1 ? 'animal vendido' : 'animais vendidos'} sem custo de origem; a margem está superestimada.`;
}
