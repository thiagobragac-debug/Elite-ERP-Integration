/** VEN-12: confere a chave de acesso da NF-e/NFC-e (44 dígitos, dígito verificador módulo 11, pesos 2 a 9). Espelha fn_chave_acesso_valida. */
export function somenteDigitos(v: string): string {
  return (v || '').replace(/\D/g, '');
}

export function chaveAcessoValida(chave: string): boolean {
  const c = somenteDigitos(chave);
  if (c.length !== 44) {
    return false;
  }
  let soma = 0;
  let peso = 2;
  for (let i = 42; i >= 0; i--) {
    soma += Number(c[i]) * peso;
    peso = peso === 9 ? 2 : peso + 1;
  }
  const resto = soma % 11;
  return Number(c[43]) === (resto <= 1 ? 0 : 11 - resto);
}

/** Série (3 dígitos) e número (9 dígitos) que a chave carrega, sem zeros à esquerda. */
export function serieENumeroDaChave(chave: string): { serie: string; numero: string } | null {
  const c = somenteDigitos(chave);
  if (c.length !== 44) {
    return null;
  }
  return {
    serie: c.slice(22, 25).replace(/^0+/, '') || '0',
    numero: c.slice(25, 34).replace(/^0+/, ''),
  };
}

/** Agrupa de 4 em 4 para leitura. */
export function formatarChave(chave: string): string {
  return somenteDigitos(chave)
    .slice(0, 44)
    .replace(/(\d{4})(?=\d)/g, '$1 ');
}
