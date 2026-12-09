/**
 * Cálculo da baixa de um título (FIN-04): "Valor pago agora" pode ser menor que o saldo (baixa parcial).
 * Mesmas regras do servidor (financeiro_baixar_parcial):
 *  - principal + desconto não passa do saldo em aberto e é maior que zero;
 *  - dinheiro que sai/entra no extrato = principal + juros/multa;
 *  - o desconto abate o saldo sem mexer no dinheiro.
 */
export interface EntradaBaixa {
  /** Saldo em aberto do título (valor_total de um título pendente). */
  saldo: number;
  /** "Valor pago agora"; vazio/null = quitar o saldo (descontando o desconto). */
  valorPago?: number | null;
  juros?: number;
  desconto?: number;
}

export interface ResultadoBaixa {
  principal: number;
  juros: number;
  desconto: number;
  /** Dinheiro que vai para o extrato (principal + juros). */
  dinheiro: number;
  /** Quanto continua em aberto depois da baixa. */
  restante: number;
  parcial: boolean;
  erro?: string;
}

const r2 = (n: number) => Math.round((n + Number.EPSILON) * 100) / 100;

export function calcularBaixa({
  saldo,
  valorPago,
  juros = 0,
  desconto = 0,
}: EntradaBaixa): ResultadoBaixa {
  const s = r2(Math.max(0, Number(saldo) || 0));
  const j = r2(Math.max(0, Number(juros) || 0));
  const d = r2(Math.max(0, Number(desconto) || 0));
  const informado = valorPago !== null && valorPago !== undefined && Number.isFinite(valorPago);
  const principal = informado ? r2(Math.max(0, Number(valorPago))) : r2(Math.max(0, s - d));
  const dinheiro = r2(principal + j);
  const restante = r2(s - principal - d);
  const base = { principal, juros: j, desconto: d, dinheiro, restante: Math.max(0, restante) };

  if (d > s) {
    return { ...base, parcial: false, erro: 'O desconto é maior que o saldo do título.' };
  }
  if (restante < 0) {
    return {
      ...base,
      parcial: false,
      erro: 'O valor pago (mais o desconto) é maior que o saldo em aberto.',
    };
  }
  if (!(dinheiro > 0)) {
    return { ...base, parcial: false, erro: 'O valor da baixa deve ser maior que zero.' };
  }
  return { ...base, parcial: restante > 0 };
}
