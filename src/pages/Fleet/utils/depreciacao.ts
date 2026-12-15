/**
 * Depreciação por bem (PCT-28 · FRO-03). Espelha as funções do banco `fn_frota_depreciacao_padrao`
 * e `fn_frota_depreciacao_unidade_calc`: o que entra no custo da hora/km é
 * (valor de compra − valor de revenda) ÷ vida útil em horas ou km, e para quando a máquina já passou
 * da vida útil desde a compra. Os padrões são referências usuais de mercado: o dono confirma.
 */

export interface PadraoDepreciacao {
  /** vida útil em horas (horímetro) ou km (hodômetro) */
  vidaUtil: number;
  /** valor de revenda esperado, em % do valor de compra */
  residualPct: number;
}

const IMPLEMENTO =
  /(implemento|carreta|grade|arado|plantadeira|pulverizador|roçadeira|rocadeira|distribuidor)/;
const UTILITARIO = /(picape|pick-up|pickup|utilit|carro|camioneta)/;

export function padraoDepreciacao(
  tipo: string | null | undefined,
  emKm: boolean
): PadraoDepreciacao {
  const t = String(tipo || '').toLowerCase();
  if (emKm) {
    if (/moto/.test(t)) {
      return { vidaUtil: 80000, residualPct: 20 };
    }
    if (UTILITARIO.test(t)) {
      return { vidaUtil: 300000, residualPct: 30 };
    }
    return { vidaUtil: 800000, residualPct: 30 };
  }
  if (IMPLEMENTO.test(t)) {
    return { vidaUtil: 5000, residualPct: 10 };
  }
  return { vidaUtil: 10000, residualPct: 25 };
}

export interface EntradaDepreciacao {
  valorCompra: number | null | undefined;
  residualPct?: number | null;
  vidaUtil?: number | null;
  medidorAtual?: number | null;
  medidorAquisicao?: number | null;
  tipo?: string | null;
  emKm: boolean;
}

/** R$ por hora (ou km). 0 sem valor de compra ou quando a máquina já está toda depreciada. */
export function depreciacaoPorUnidade(e: EntradaDepreciacao): number {
  const padrao = padraoDepreciacao(e.tipo, e.emKm);
  const valor = Number(e.valorCompra || 0);
  const vida = Number(e.vidaUtil || 0) > 0 ? Number(e.vidaUtil) : padrao.vidaUtil;
  const residual =
    e.residualPct === null || e.residualPct === undefined || Number.isNaN(Number(e.residualPct))
      ? padrao.residualPct
      : Number(e.residualPct);
  if (valor <= 0 || vida <= 0) {
    return 0;
  }
  const usoDesdeCompra = Number(e.medidorAtual || 0) - Number(e.medidorAquisicao || 0);
  if (usoDesdeCompra >= vida) {
    return 0;
  }
  return (valor * (1 - residual / 100)) / vida;
}

const brl = (n: number) => n.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/** Linha mostrada no cadastro: "Depreciação: R$ 22,50 por hora". */
export function textoDepreciacao(e: EntradaDepreciacao): string {
  const unidade = e.emKm ? 'km' : 'hora';
  if (!(Number(e.valorCompra || 0) > 0)) {
    return 'Informe o valor de compra para calcular a depreciação.';
  }
  const v = depreciacaoPorUnidade(e);
  if (v === 0) {
    return `Depreciação: ${brl(0)} por ${unidade} — a máquina já passou da vida útil informada.`;
  }
  return `Depreciação: ${brl(v)} por ${unidade}.`;
}
