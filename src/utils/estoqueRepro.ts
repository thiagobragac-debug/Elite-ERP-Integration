/** BOV-B-01/02: sêmen e hormônio do estoque na etapa de IA do protocolo e no lançamento em lote. */

export interface ProdutoEstoque {
  id: string;
  nome: string;
  is_storable: boolean | null;
}

export interface DadosIA {
  touro?: string;
  touro_animal_id?: string;
  semen_produto_id?: string;
  deposito_id?: string;
  partida?: string;
  tecnico?: string;
}

/** Só os campos preenchidos: vazio na exceção significa "igual ao padrão da etapa". */
function preenchidos(d: DadosIA): DadosIA {
  return Object.fromEntries(
    Object.entries(d)
      .map(([chave, valor]) => [chave, String(valor ?? '').trim()])
      .filter(([, valor]) => valor !== '')
  ) as DadosIA;
}

/** Monta o `p_ia` de executar_etapa_protocolo (padrão + exceções só das matrizes inseminadas). */
export function montarIA(
  padrao: DadosIA,
  excecoes: Record<string, DadosIA>,
  aplicados: string[]
): DadosIA & { excecoes?: Record<string, DadosIA> } {
  const porMatriz: Record<string, DadosIA> = {};
  for (const id of aplicados) {
    const e = preenchidos(excecoes[id] ?? {});
    if (Object.keys(e).length > 0) {
      porMatriz[id] = e;
    }
  }
  return {
    ...preenchidos(padrao),
    ...(Object.keys(porMatriz).length > 0 ? { excecoes: porMatriz } : {}),
  };
}

/** Sêmen estocável sem depósito em alguma matriz (o servidor recusaria a etapa inteira). */
export function erroDepositoIA(
  padrao: DadosIA,
  excecoes: Record<string, DadosIA>,
  aplicados: string[],
  semens: ProdutoEstoque[]
): string | null {
  const porId = new Map(semens.map((s) => [s.id, s]));
  const base = preenchidos(padrao);
  for (const id of aplicados) {
    const d = { ...base, ...preenchidos(excecoes[id] ?? {}) };
    const semen = porId.get(d.semen_produto_id ?? '');
    if (semen?.is_storable && !d.deposito_id) {
      return `Selecione o depósito de onde sai o sêmen "${semen.nome}".`;
    }
  }
  return null;
}

export function usaSemenDoEstoque(ia: ReturnType<typeof montarIA>): boolean {
  return !!ia.semen_produto_id || Object.values(ia.excecoes ?? {}).some((e) => e.semen_produto_id);
}

export interface ItemDoLote {
  produtoId: string;
  depositoId: string;
  /** Quantidade por matriz, na unidade do estoque. */
  quantidade: string;
}

export interface ProdutoAplicado {
  produto_id: string;
  quantidade: number;
  deposito_id: string | null;
}

const numero = (v: string) => Number(String(v).replace(',', '.'));

export function erroProdutosDoLote(itens: ItemDoLote[], produtos: ProdutoEstoque[]): string | null {
  const porId = new Map(produtos.map((p) => [p.id, p]));
  for (const item of itens) {
    const p = porId.get(item.produtoId);
    if (!p) {
      return 'Selecione o produto de cada item (ou remova a linha).';
    }
    if (!(numero(item.quantidade) > 0)) {
      return `Informe a quantidade por matriz de "${p.nome}".`;
    }
    if (p.is_storable && !item.depositoId) {
      return `Selecione o depósito de onde sai "${p.nome}".`;
    }
  }
  return null;
}

/** `p_produtos` de cada matriz do lote; a dose de sêmen entra como mais um item. */
export function produtosDoLote(
  semen: { produtoId: string; depositoId: string },
  itens: ItemDoLote[]
): ProdutoAplicado[] {
  return [
    ...(semen.produtoId ? [{ ...semen, quantidade: '1' }] : []),
    ...itens.filter((i) => i.produtoId),
  ].map((i) => ({
    produto_id: i.produtoId,
    quantidade: numero(i.quantidade),
    deposito_id: i.depositoId || null,
  }));
}
