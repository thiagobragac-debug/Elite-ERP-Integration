/**
 * Regras da cotação (mapa comparativo), compartilhadas entre a lista, o modal de comparação e o
 * formulário.
 *
 * O critério de comparação é o CUSTO TOTAL da proposta — preço unitário × quantidade + frete —,
 * não o preço unitário: um preço menor com frete caro pode custar mais na fazenda.
 */

export interface Proposta {
  /** posição na lista gravada (identifica a proposta mesmo com fornecedores repetidos) */
  indice: number;
  supplier_id: string;
  nome: string;
  preco: number;
  frete: number;
  prazo: number;
  condicao: string;
  validade: string;
  vencedor: boolean;
  /** preço × quantidade + frete (quantidade ≤ 0 é tratada como 1) */
  custoTotal: number;
  /** proposta utilizável: preço positivo e prazo não negativo */
  valida: boolean;
  /** status do cadastro do fornecedor (ATIVO / INATIVO / BLOQUEADO), quando conhecido */
  statusFornecedor?: string;
}

export interface ResumoCotacao {
  propostas: Proposta[];
  validas: Proposta[];
  menor: Proposta | null;
  maior: Proposta | null;
  maisRapida: Proposta | null;
  vencedor: Proposta | null;
  /** diferença entre a proposta mais cara e a mais barata (custo total), em R$ */
  economiaValor: number;
  /** a mesma diferença em % da proposta mais cara */
  economiaPercentual: number;
}

const numero = (...candidatos: unknown[]): number => {
  for (const c of candidatos) {
    if (c === null || c === undefined || c === '') {
      continue;
    }
    const n = Number(c);
    if (Number.isFinite(n)) {
      return n;
    }
  }
  return 0;
};

export function normalizarPropostas(
  cotacao: any,
  nomes: Record<string, string> = {},
  status: Record<string, string> = {}
): Proposta[] {
  const bruto: any[] = cotacao?.dados_fornecedores || cotacao?.suppliers || [];
  const quantidade = numero(cotacao?.quantidade) > 0 ? numero(cotacao?.quantidade) : 1;

  return bruto.map((b, indice) => {
    const supplierId = String(b?.supplier_id || '');
    const preco = numero(b?.price, b?.preco);
    const frete = Math.max(numero(b?.freight, b?.frete), 0);
    const prazo = numero(b?.delivery_days, b?.deliveryDays, b?.prazo_entrega);
    return {
      indice,
      supplier_id: supplierId,
      nome: b?.name || b?.parceiro_nome || nomes[supplierId] || `Fornecedor ${indice + 1}`,
      preco,
      frete,
      prazo,
      condicao: String(b?.payment_terms || ''),
      validade: String(b?.validity || ''),
      vencedor: !!(b?.isWinner || b?.vencedor),
      custoTotal: preco * quantidade + frete,
      valida: preco > 0 && prazo >= 0,
      statusFornecedor: supplierId ? status[supplierId] : undefined,
    };
  });
}

export function resumirCotacao(
  cotacao: any,
  nomes: Record<string, string> = {},
  status: Record<string, string> = {}
): ResumoCotacao {
  const propostas = normalizarPropostas(cotacao, nomes, status);
  const validas = propostas.filter((p) => p.valida);
  const porCusto = [...validas].sort((a, b) => a.custoTotal - b.custoTotal);
  const menor = porCusto[0] || null;
  const maior = porCusto[porCusto.length - 1] || null;
  const maisRapida =
    [...validas].filter((p) => p.prazo > 0).sort((a, b) => a.prazo - b.prazo)[0] || null;
  const economiaValor =
    validas.length >= 2 && menor && maior ? maior.custoTotal - menor.custoTotal : 0;
  const economiaPercentual =
    maior && maior.custoTotal > 0 ? (economiaValor / maior.custoTotal) * 100 : 0;

  return {
    propostas,
    validas,
    menor,
    maior,
    maisRapida,
    vencedor: propostas.find((p) => p.vencedor) || null,
    economiaValor,
    economiaPercentual,
  };
}

/** Motivo pelo qual a proposta não pode ser aprovada (null = pode). */
/** Validade (AAAA-MM-DD) anterior a hoje; sem data informada a proposta não vence. */
export function propostaVencida(validade: string | undefined, hoje = new Date()): boolean {
  if (!/^\d{4}-\d{2}-\d{2}/.test(validade || '')) {
    return false;
  }
  const dia = [hoje.getFullYear(), hoje.getMonth() + 1, hoje.getDate()]
    .map((n) => String(n).padStart(2, '0'))
    .join('-');
  return (validade as string).slice(0, 10) < dia;
}

export function motivoNaoAprovar(p: Proposta): string | null {
  if (!(p.preco > 0)) {
    return 'Proposta sem preço válido.';
  }
  if (p.prazo < 0) {
    return 'Prazo de entrega inválido.';
  }
  if (p.statusFornecedor === 'BLOQUEADO') {
    return 'Fornecedor bloqueado: não pode ser contratado.';
  }
  if (p.statusFornecedor === 'INATIVO') {
    return 'Fornecedor inativo: reative o cadastro antes de contratar.';
  }
  if (propostaVencida(p.validade)) {
    return 'Proposta vencida: peça ao fornecedor uma nova validade.';
  }
  return null;
}

export const brl = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
