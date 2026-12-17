import { normalizarCodigo } from '../../../lib/leitorCodigo';

export interface MaquinaLida {
  id: string;
  nome?: string | null;
  placa?: string | null;
}

/**
 * Acha a máquina a partir do que a câmera leu (FRO-21). O QR da etiqueta guarda o link da tela de campo
 * (`…/frota/campo?maquina=<id>`); o leitor entrega o texto sem espaços e pontuação e em maiúsculas, então
 * o id é comparado do mesmo jeito. Placa ou nome exatos também valem (etiqueta antiga, digitação).
 */
export function maquinaPeloCodigo<T extends MaquinaLida>(
  maquinas: T[],
  codigoLido: string | null | undefined
): T | undefined {
  const lido = normalizarCodigo(codigoLido);
  if (!lido) {
    return undefined;
  }
  const porId = maquinas.find((m) => {
    const id = normalizarCodigo(m.id);
    return id.length >= 32 && lido.includes(id);
  });
  if (porId) {
    return porId;
  }
  return (
    maquinas.find((m) => normalizarCodigo(m.placa) === lido) ??
    maquinas.find((m) => normalizarCodigo(m.nome) === lido)
  );
}
