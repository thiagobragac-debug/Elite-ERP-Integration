/** CNPJ/CPF comparado só pelos dígitos, com ou sem máscara (EST-10). */
export const soDigitosDoc = (v: unknown): string => String(v ?? '').replace(/\D/g, '');

/** Padrão `ilike` que acha o documento gravado com qualquer máscara. */
export const padraoDocumento = (v: unknown): string => `%${soDigitosDoc(v).split('').join('%')}%`;

export const acharMesmoDocumento = <T extends { id: string; cnpj_cpf: string | null }>(
  linhas: T[],
  documento: unknown,
  ignorarId?: string
): T | undefined =>
  linhas.find((l) => l.id !== ignorarId && soDigitosDoc(l.cnpj_cpf) === soDigitosDoc(documento));
