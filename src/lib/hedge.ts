/**
 * Conta de hedge (MER-04), compartilhada entre a simulação de Vendas e a calculadora da B3.
 * Simulação: não é recomendação de investimento.
 */

/** Contrato futuro de boi gordo da B3 (BGI): 330 arrobas. */
export const ARROBAS_POR_CONTRATO_BGI = 330;

export interface Variacao {
  label: string;
  pct: number;
}

export interface CenarioHedge {
  label: string;
  simulatedPriceBase: number;
  physicalResultBRL: number;
  financialGainBRL: number;
  costTotalBRL: number;
  netResultBRL: number;
  diffVsUnhedged: number;
}

export interface EntradaCenarios {
  /** 'put' = opção de venda; 'future' / 'ndf' = ajuste linear. */
  instrument: 'put' | 'future' | 'ndf' | string;
  currentPrice: number;
  /** Strike da opção ou preço travado do futuro. */
  targetPrice: number;
  quantity: number;
  /** Câmbio (1 quando a cotação já é em reais). */
  fx: number;
  costTotalBRL: number;
  variations: Variacao[];
}

export function cenariosDeHedge(e: EntradaCenarios): CenarioHedge[] {
  const exposureBRL = e.quantity * e.currentPrice * e.fx;
  return e.variations.map((v) => {
    const simulatedPriceBase = e.currentPrice * (1 + v.pct);
    const physicalResultBRL = simulatedPriceBase * e.quantity * e.fx;
    let financialGainBRL = 0;
    if (e.instrument === 'put') {
      if (simulatedPriceBase < e.targetPrice) {
        financialGainBRL = (e.targetPrice - simulatedPriceBase) * e.quantity * e.fx;
      }
    } else if (e.instrument === 'future' || e.instrument === 'ndf') {
      financialGainBRL = (e.targetPrice - simulatedPriceBase) * e.quantity * e.fx;
    }
    const netResultBRL = physicalResultBRL + financialGainBRL - e.costTotalBRL;
    return {
      label: v.label,
      simulatedPriceBase,
      physicalResultBRL,
      financialGainBRL,
      costTotalBRL: e.costTotalBRL,
      netResultBRL,
      diffVsUnhedged: netResultBRL - exposureBRL,
    };
  });
}

export interface CoberturaB3 {
  contratos: number;
  cobertas: number;
  /** Arrobas descobertas (sobra do arredondamento para baixo). */
  descobertas: number;
}

/** Contratos para cobrir `pct`% das arrobas, sempre arredondando para baixo. */
export function coberturaB3(
  arrobas: number,
  pct: number,
  arrobasPorContrato = ARROBAS_POR_CONTRATO_BGI
): CoberturaB3 {
  const alvo = arrobas * (pct / 100);
  const contratos = Math.max(0, Math.floor(alvo / arrobasPorContrato + 1e-9));
  const cobertas = contratos * arrobasPorContrato;
  return { contratos, cobertas, descobertas: Math.max(0, arrobas - cobertas) };
}

export interface EntradaTrava {
  futuro: number;
  /** Base esperada da praça (praça − futuro). */
  base: number | null;
  /** Corretagem + taxas por contrato (R$), digitada. */
  custoPorContrato: number;
  contratos: number;
  arrobasCobertas: number;
}

/** Preço travado líquido por @ = futuro + base esperada − custos ÷ arrobas cobertas. */
export function precoTravadoLiquido(e: EntradaTrava): number | null {
  if (e.base === null || e.arrobasCobertas <= 0) {
    return null;
  }
  return e.futuro + e.base - (e.custoPorContrato * e.contratos) / e.arrobasCobertas;
}

export interface CenarioBolsa {
  label: string;
  pct: number;
  precoFisico: number;
  fisicoRS: number;
  /** Ajuste acumulado da posição vendida: ganha quando o futuro cai. */
  ajusteRS: number;
  liquidoRS: number;
  liquidoPorArroba: number;
}

/**
 * Cenários de preço (padrão −10%, −5%, 0, +5%, +10%) sobre o preço do físico, com o futuro
 * acompanhando a mesma variação. Posição vendida: ajuste = (futuro de entrada − futuro simulado) × arrobas.
 */
export function cenariosPosicaoVendida(p: {
  fisico: number;
  futuro: number;
  arrobasCobertas: number;
  arrobasTotais: number;
  custoTotal: number;
  pcts?: number[];
}): CenarioBolsa[] {
  return (p.pcts ?? [-10, -5, 0, 5, 10]).map((pct) => {
    const f = 1 + pct / 100;
    const precoFisico = p.fisico * f;
    const futuroSim = p.futuro * f;
    const fisicoRS = precoFisico * p.arrobasTotais;
    const ajusteRS = (p.futuro - futuroSim) * p.arrobasCobertas;
    const liquidoRS = fisicoRS + ajusteRS - p.custoTotal;
    return {
      label: `${pct > 0 ? '+' : ''}${pct}%`,
      pct,
      precoFisico,
      fisicoRS,
      ajusteRS,
      liquidoRS,
      liquidoPorArroba: p.arrobasTotais > 0 ? liquidoRS / p.arrobasTotais : 0,
    };
  });
}
