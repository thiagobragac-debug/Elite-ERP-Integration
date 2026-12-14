// PCT-02 · SAAS-14 — dados de contato do cadastro: WhatsApp com DDD e UF. O banco valida de novo (register_new_tenant).

export const UFS = [
  'AC',
  'AL',
  'AP',
  'AM',
  'BA',
  'CE',
  'DF',
  'ES',
  'GO',
  'MA',
  'MT',
  'MS',
  'MG',
  'PA',
  'PB',
  'PR',
  'PE',
  'PI',
  'RJ',
  'RN',
  'RS',
  'RO',
  'RR',
  'SC',
  'SP',
  'SE',
  'TO',
] as const;

export const soDigitos = (v: string | null | undefined): string =>
  String(v ?? '').replace(/\D/g, '');

/** (62) 91234-5678 ou (62) 1234-5678, conforme o número digitado. */
export function mascararTelefone(valor: string): string {
  const d = soDigitos(valor).slice(0, 11);
  if (d.length === 0) {
    return '';
  }
  if (d.length <= 2) {
    return `(${d}`;
  }
  const ddd = d.slice(0, 2);
  const resto = d.slice(2);
  if (resto.length <= 4) {
    return `(${ddd}) ${resto}`;
  }
  const corte = d.length === 11 ? 5 : 4;
  return `(${ddd}) ${resto.slice(0, corte)}-${resto.slice(corte)}`;
}

/** DDD + número, 10 (fixo) ou 11 dígitos (celular). */
export function telefoneValido(valor: string): boolean {
  const d = soDigitos(valor);
  return (d.length === 10 || d.length === 11) && !/^(\d)\1+$/.test(d) && d.slice(0, 2) >= '11';
}

export function ufValida(valor: string): boolean {
  return (UFS as readonly string[]).includes(String(valor).toUpperCase());
}
