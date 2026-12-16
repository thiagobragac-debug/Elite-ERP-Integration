/**
 * Ponto de equilíbrio e "vender agora ou segurar" para o animal médio do rebanho.
 * Tudo em @ de CARCAÇA (1 @ = 15 kg de carcaça). Preço da @ mantido constante na projeção.
 */
import { KG_POR_ARROBA } from '../constants/livestock';

export interface BaseCusteio {
  /** custo total acumulado dos animais na base (R$) */
  custoTotal: number;
  /** arrobas de carcaça dos animais na base */
  arrobasCarcaca: number;
  /** quantidade de animais na base */
  animais: number;
}

export interface EntradaSegurar {
  precoArroba: number;
  /** ganho de peso vivo, kg/dia */
  gmdKg: number;
  /** custo diário por cabeça (nutrição, sanidade, mão de obra...), R$/dia */
  custoDiaCabeca: number;
  /** rendimento de carcaça, % */
  rendimentoPct: number;
  /** dias a manter o animal */
  dias: number;
}

export interface ResultadoEquilibrio {
  arrobasCabeca: number;
  custoCabeca: number;
  /** R$ por @ para empatar o custo acumulado de hoje */
  custoArroba: number;
  /** cotação − custo da @, R$ por @ (positivo = lucro) */
  margemArroba: number;
  margemCabecaHoje: number;
}

export function equilibrioHoje(base: BaseCusteio, precoArroba: number): ResultadoEquilibrio | null {
  if (base.animais <= 0 || base.arrobasCarcaca <= 0 || base.custoTotal <= 0) {
    return null;
  }
  const arrobasCabeca = base.arrobasCarcaca / base.animais;
  const custoCabeca = base.custoTotal / base.animais;
  const custoArroba = base.custoTotal / base.arrobasCarcaca;
  return {
    arrobasCabeca,
    custoCabeca,
    custoArroba,
    margemArroba: precoArroba - custoArroba,
    margemCabecaHoje: arrobasCabeca * precoArroba - custoCabeca,
  };
}

/** Sem configuração fiscal do cliente, a despesa de venda parte deste percentual (editável; confirmar com o contador). */
export const DESPESA_VENDA_PADRAO_PCT = 1.5;

/** O que sobra de cada @ vendida: preço − quebra no embarque (%) − despesas sobre a venda (%) − frete por @. */
export const receitaLiquidaArroba = (
  preco: number,
  despesaPct: number,
  freteArroba = 0,
  quebraPct = 0
): number => preco * (1 - quebraPct / 100) * (1 - despesaPct / 100) - freteArroba;

/** Caminho inverso: a que preço vender para sobrar `liquido` por @ depois das despesas. */
export const precoBrutoParaLiquido = (
  liquido: number,
  despesaPct: number,
  freteArroba = 0,
  quebraPct = 0
): number => (liquido + freteArroba) / ((1 - despesaPct / 100) * (1 - quebraPct / 100));

export interface ResultadoSegurar {
  /** @ de carcaça ganhas por dia */
  arrobasDia: number;
  /** receita extra de um dia a mais, R$/cab */
  receitaDia: number;
  /** resultado de um dia a mais = receita − custo do dia, R$/cab */
  ganhoDia: number;
  arrobasFinal: number;
  custoFinal: number;
  margemFinalCabeca: number;
  /** diferença da margem após `dias` contra vender hoje, R$/cab */
  diferencaVsHoje: number;
  /** a partir de quanto o dia deixa de compensar: R$/@ em que ganhoDia = 0; null se GMD ≤ 0 */
  precoMinimoParaSegurar: number | null;
}

export function simularSegurar(base: BaseCusteio, e: EntradaSegurar): ResultadoSegurar | null {
  const hoje = equilibrioHoje(base, e.precoArroba);
  if (!hoje) {
    return null;
  }
  const arrobasDia = (Math.max(e.gmdKg, 0) * (e.rendimentoPct / 100)) / KG_POR_ARROBA;
  const receitaDia = arrobasDia * e.precoArroba;
  const ganhoDia = receitaDia - Math.max(e.custoDiaCabeca, 0);
  const dias = Math.max(e.dias, 0);
  const arrobasFinal = hoje.arrobasCabeca + arrobasDia * dias;
  const custoFinal = hoje.custoCabeca + Math.max(e.custoDiaCabeca, 0) * dias;
  const margemFinalCabeca = arrobasFinal * e.precoArroba - custoFinal;
  return {
    arrobasDia,
    receitaDia,
    ganhoDia,
    arrobasFinal,
    custoFinal,
    margemFinalCabeca,
    diferencaVsHoje: margemFinalCabeca - hoje.margemCabecaHoje,
    precoMinimoParaSegurar: arrobasDia > 0 ? Math.max(e.custoDiaCabeca, 0) / arrobasDia : null,
  };
}
