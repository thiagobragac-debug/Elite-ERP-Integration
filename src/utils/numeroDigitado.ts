/**
 * Lê o número que a pessoa digitou ou colou, em padrão brasileiro: "1.234,56", "1500,5", "1500.5",
 * "R$ 90.000", "450 kg". Vazio = null; ilegível = NaN.
 * Sem vírgula, ponto com grupos de 3 algarismos é milhar ("90.000"). Em campo de 3 casas ou mais (GMD)
 * um ponto só é decimal: "1.200" é um quilo e duzentos por dia; quantidade com 3 ou 4 casas pede
 * `pontoUnicoDecimal = false`, para "10.000" continuar sendo dez mil.
 */
export const lerNumeroDigitado = (
  entrada: string,
  casas = 2,
  pontoUnicoDecimal = casas >= 3
): number | null => {
  const n = interpretar(entrada, pontoUnicoDecimal);
  return n === null || Number.isNaN(n)
    ? n
    : Number(`${Math.round(Number(`${n}e${casas}`))}e-${casas}`);
};

/**
 * Campo de texto livre (dinheiro, peso, quantidade, medidor), sem arredondar: "5.000" é cinco mil.
 * Vazio ou ilegível = NaN. `parseFloat(t.replace(',', '.'))` lia "5.000,00" como 5.
 */
export const numeroBr = (entrada: string | number | null | undefined): number =>
  typeof entrada === 'number' ? entrada : (interpretar(String(entrada ?? ''), false) ?? NaN);

function interpretar(entrada: string, pontoUnicoDecimal: boolean): number | null {
  const t = entrada.replace(/R\$|[^\d.,-]/g, '');
  if (!t) {
    return null;
  }
  if (!/^-?[\d.,]*\d[\d.,]*$/.test(t)) {
    return NaN;
  }
  let normal: string;
  if (t.includes(',')) {
    // vírgula decimal; os pontos antes dela só podem separar milhares
    if (!/^-?(\d*|\d{1,3}(\.\d{3})+),\d*$/.test(t)) {
      return NaN;
    }
    normal = t.replace(/\./g, '').replace(',', '.');
  } else if (
    /^-?[1-9]\d{0,2}(\.\d{3})+$/.test(t) &&
    !(pontoUnicoDecimal && t.split('.').length === 2)
  ) {
    normal = t.replace(/\./g, '');
  } else {
    normal = t;
  }
  const n = Number(normal);
  return Number.isFinite(n) ? n : NaN;
}

/** Para mostrar no campo: separador de milhar e vírgula. */
export const formatarNumeroCampo = (
  v: string | number | null | undefined,
  casas: number,
  casasMinimas: number,
  milhar = true
): string => {
  if (v === null || v === undefined || v === '' || !Number.isFinite(Number(v))) {
    return '';
  }
  return Number(v).toLocaleString('pt-BR', {
    minimumFractionDigits: casasMinimas,
    maximumFractionDigits: casas,
    useGrouping: milhar,
  });
};
