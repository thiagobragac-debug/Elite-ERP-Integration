/**
 * Regras de lote compartilhadas entre as telas (associar, remanejar) e espelhadas
 * no banco (fn_lote_validar_entrada). Mantenha as duas versões coerentes.
 *
 * O lote guarda o sexo permitido como MISTO | MACHO | FEMEA, mas o animal guarda
 * 'M' | 'F'. Comparar os dois diretamente barrava TODO animal em lote restrito.
 */

export type SexoPermitido = 'MISTO' | 'MACHO' | 'FEMEA';

const inicial = (v?: string | null): string => (v || '').trim().charAt(0).toUpperCase();

/** Lote com restrição de sexo (MACHO ou FEMEA)? */
export const loteRestringeSexo = (sexoPermitido?: string | null): boolean => {
  const s = (sexoPermitido || 'MISTO').toUpperCase();
  return s === 'MACHO' || s === 'FEMEA';
};

/**
 * O animal pode entrar no lote quanto ao sexo?
 * Animal sem sexo cadastrado não é barrado (mesmo critério do banco).
 */
export const sexoCompativel = (
  sexoPermitido?: string | null,
  sexoAnimal?: string | null
): boolean => {
  if (!loteRestringeSexo(sexoPermitido)) return true;
  if (!sexoAnimal || !sexoAnimal.trim()) return true;
  return inicial(sexoAnimal) === inicial(sexoPermitido);
};

/** Texto para mensagens: "machos" / "fêmeas". */
export const sexoPermitidoPlural = (sexoPermitido?: string | null): string =>
  (sexoPermitido || '').toUpperCase() === 'MACHO' ? 'machos' : 'fêmeas';
