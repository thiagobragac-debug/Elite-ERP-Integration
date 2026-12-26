import { regrasDoAnimal } from '../constants/especies';
import { IDADE_AJUSTE_DESMAMA_DIAS, PESO_NASCER_PADRAO_KG } from './zootecnia';

/** Acima disto o peso inicial é de animal comprado, não de nascimento. */
export const pesoNascerTeto = (especieId?: string | null): number =>
  Math.min(60, regrasDoAnimal(especieId)?.pesoNascerMaxKg ?? 60);

/**
 * Peso de desmama ajustado à idade da espécie (gado: 205 dias), com a mesma conta da função registrar_desmama:
 * ((peso − nascer) ÷ idade) × idade de ajuste + nascer. Sem peso ao nascer plausível usa o
 * presumido da espécie (gado: 30 kg) e avisa.
 */
export function pesoDesmamaAjustado(
  pesoKg: number,
  idadeDias: number,
  pesoNascerKg?: number | null,
  especieId?: string | null
): { kg: number; estimado: boolean } | null {
  if (!(pesoKg > 0) || !(idadeDias > 0)) {
    return null;
  }
  const regra = regrasDoAnimal(especieId);
  const n = Number(pesoNascerKg);
  const informado = n > 0 && n < pesoNascerTeto(especieId) && n < pesoKg;
  const nascer = informado ? n : (regra?.pesoNascerPresumidoKg ?? PESO_NASCER_PADRAO_KG);
  const ajuste = regra?.desmamaAjusteDias ?? IDADE_AJUSTE_DESMAMA_DIAS;
  if (pesoKg <= nascer) {
    return null;
  }
  return {
    kg: Math.round((((pesoKg - nascer) / idadeDias) * ajuste + nascer) * 100) / 100,
    estimado: !informado,
  };
}
