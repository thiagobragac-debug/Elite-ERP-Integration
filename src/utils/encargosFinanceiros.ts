/**
 * Encargos de título pago em atraso (FIN-07): multa fixa + juros pro rata die.
 * Padrão de mercado: multa 2% e juros 1% ao mês (CDC e prática comercial); o usuário edita o valor sugerido.
 */
export interface ParametrosEncargos {
  multaPct?: number;
  jurosMesPct?: number;
  /** dias de tolerância após o vencimento antes de cobrar */
  diasCarencia?: number;
}

const dia = (s: string) => {
  const [a, m, d] = String(s).slice(0, 10).split('-').map(Number);
  return Date.UTC(a, (m || 1) - 1, d || 1);
};

export function diasDeAtraso(vencimento: string, dataBaixa: string): number {
  return Math.max(0, Math.round((dia(dataBaixa) - dia(vencimento)) / 86400000));
}

export function calcularEncargos(
  principal: number,
  vencimento: string,
  dataBaixa: string,
  p: ParametrosEncargos = {}
): { dias: number; multa: number; juros: number; total: number } {
  const { multaPct = 2, jurosMesPct = 1, diasCarencia = 0 } = p;
  const dias = diasDeAtraso(vencimento, dataBaixa);
  if (!(principal > 0) || dias <= Math.max(0, diasCarencia)) {
    return { dias, multa: 0, juros: 0, total: 0 };
  }
  const arred = (n: number) => Math.round(n * 100) / 100;
  const multa = arred((principal * multaPct) / 100);
  const juros = arred(((principal * jurosMesPct) / 100 / 30) * dias);
  return { dias, multa, juros, total: arred(multa + juros) };
}
