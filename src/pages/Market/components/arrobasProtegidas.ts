/** Arrobas de boi protegidas somando as duas origens de hedge: posições na B3 e hedges de contrato. */
export interface PosicaoB3 {
  ticker: string;
  lado: string;
  status: string;
  arrobas_total: number | string;
}
export interface HedgeDeContrato {
  status: string;
  quantidade_arroba: number | string;
}

export function arrobasProtegidas(b3: PosicaoB3[], contratos: HedgeDeContrato[]) {
  // venda protege, compra desfaz; milho (CCM) não é arroba de boi
  const naB3 = b3
    .filter((p) => p.status === 'ABERTA' && p.ticker.toUpperCase().startsWith('BGI'))
    .reduce((s, p) => s + (p.lado === 'COMPRADO' ? -1 : 1) * Number(p.arrobas_total), 0);
  const emContratos = contratos
    .filter((c) => c.status === 'ABERTA')
    .reduce((s, c) => s + Number(c.quantidade_arroba), 0);
  return { naB3, emContratos, total: naB3 + emContratos };
}
