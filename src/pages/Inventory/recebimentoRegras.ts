/** EST-06: conferência física. A tela digita na unidade do pedido; o servidor recebe na unidade base. */
export interface LinhaConferencia {
  produto_id: string;
  nome: string;
  fator: number;
  controla_lote: boolean;
  recebido: string;
  avaria: string;
  lote: string;
  data_validade: string;
  deposito_id: string;
}

const numero = (t: string) => (t.trim() === '' ? 0 : Number(t.replace(',', '.')));
const arred = (n: number) => Math.round(n * 1e6) / 1e6;

export function montarItensRecebimento(linhas: LinhaConferencia[]) {
  const itens = [];
  for (const l of linhas) {
    // linha em branco = produto que não veio neste caminhão
    if (l.recebido.trim() === '' && l.avaria.trim() === '') {
      continue;
    }
    const q = numero(l.recebido);
    const av = numero(l.avaria);
    if (!(q >= 0) || !(av >= 0)) {
      return { erro: `Quantidade inválida em "${l.nome}".`, itens: [] };
    }
    if (q > 0 && !l.deposito_id) {
      return { erro: `Escolha o depósito de "${l.nome}".`, itens: [] };
    }
    if (q > 0 && l.controla_lote && (!l.lote.trim() || !l.data_validade)) {
      return { erro: `Informe o lote e a validade de "${l.nome}".`, itens: [] };
    }
    const fator = l.fator > 0 ? l.fator : 1;
    itens.push({
      produto_id: l.produto_id,
      deposito_id: l.deposito_id || null,
      quantidade: arred(q * fator),
      avaria: arred(av * fator),
      lote: l.lote.trim() || null,
      data_validade: l.data_validade || null,
    });
  }
  return { erro: itens.length ? null : 'Informe o que chegou em ao menos um item.', itens };
}
