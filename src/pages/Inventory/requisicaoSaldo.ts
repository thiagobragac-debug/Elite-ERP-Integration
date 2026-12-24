import { numeroBr } from '../../utils/numeroDigitado';

/** EST-24: atendimento parcial de requisição e saldo que falta. */
interface ItemRequisicao {
  produto_id: string;
  nome?: string;
  unidade?: string;
  quantidade: number | string;
  quantidade_atendida?: number | string | null;
}

/** Itens para a RPC: só os informados pelo almoxarife; o resto segue "tudo o que falta". */
export function itensDaEntrega(
  requisicaoId: string,
  itens: ItemRequisicao[],
  digitado: Record<string, string>
) {
  const informados = itens.flatMap((i) => {
    const txt = (digitado[`${requisicaoId}:${i.produto_id}`] ?? '').trim();
    return txt ? [{ produto_id: i.produto_id, quantidade_atendida: numeroBr(txt) }] : [];
  });
  return informados.length ? informados : null;
}

export function saldoRequisicao(r: { itens?: ItemRequisicao[] | null }) {
  return (r.itens || []).flatMap((i) => {
    const falta = Number(i.quantidade) - Number(i.quantidade_atendida || 0);
    return falta > 0
      ? [{ produto_id: i.produto_id, nome: i.nome, unidade: i.unidade, quantidade: falta }]
      : [];
  });
}
