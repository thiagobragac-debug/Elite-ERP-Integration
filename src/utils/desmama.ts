import { IDADE_AJUSTE_DESMAMA_DIAS, PESO_NASCER_PADRAO_KG } from './zootecnia';

/** Fora desta idade o servidor pede confirmação (registrar_desmama). */
export const IDADE_DESMAMA_DIAS = { min: 90, max: 365 } as const;

/**
 * Peso de desmama ajustado a 205 dias, com a mesma conta da função registrar_desmama:
 * ((peso − nascer) ÷ idade) × 205 + nascer. Sem peso ao nascer plausível usa 30 kg e avisa.
 */
export function pesoDesmamaAjustado(
  pesoKg: number,
  idadeDias: number,
  pesoNascerKg?: number | null
): { kg: number; estimado: boolean } | null {
  if (!(pesoKg > 0) || !(idadeDias > 0)) {
    return null;
  }
  const n = Number(pesoNascerKg);
  const informado = n > 0 && n < 60 && n < pesoKg;
  const nascer = informado ? n : PESO_NASCER_PADRAO_KG;
  if (pesoKg <= nascer) {
    return null;
  }
  return {
    kg:
      Math.round((((pesoKg - nascer) / idadeDias) * IDADE_AJUSTE_DESMAMA_DIAS + nascer) * 100) /
      100,
    estimado: !informado,
  };
}
