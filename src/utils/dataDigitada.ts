import { somarDiasData, hojeBrasilia } from './date';

export type DataDigitada = { iso: string; invalida: false } | { iso: ''; invalida: true };

const VAZIA: DataDigitada = { iso: '', invalida: false };
const INVALIDA: DataDigitada = { iso: '', invalida: true };
const ANO_MIN = 1900;
const ANO_MAX = 2100;

/** Só devolve a data se dia, mês e ano existem no calendário: `new Date` transforma 31/02 em 03/03. */
const montar = (dia: number, mes: number, ano: number): DataDigitada => {
  if (ano < ANO_MIN || ano > ANO_MAX) {
    return INVALIDA;
  }
  const d = new Date(ano, mes - 1, dia);
  if (d.getFullYear() !== ano || d.getMonth() !== mes - 1 || d.getDate() !== dia) {
    return INVALIDA; // cobre NaN, mês 0, mês 13, dia 0, 31/02 e 29/02 fora de ano bissexto
  }
  return {
    iso: `${ano}-${String(mes).padStart(2, '0')}-${String(dia).padStart(2, '0')}`,
    invalida: false,
  };
};

/**
 * Lê o que a pessoa digitou num campo de data: "h"/"t" (hoje), "+3"/"-5" (a partir da data do campo),
 * dd, ddmm, ddmmaa, ddmmaaaa, dd/mm, dd/mm/aa, dd/mm/aaaa e aaaa-mm-dd colado.
 * Data que não existe volta como `invalida`, nunca como outra data.
 */
export const lerDataDigitada = (entrada: string, baseIso?: string): DataDigitada => {
  const texto = entrada.trim().toLowerCase();
  if (!texto) {
    return VAZIA;
  }
  const hoje = hojeBrasilia();
  if (texto === 'h' || texto === 't') {
    return { iso: hoje, invalida: false };
  }
  const passo = /^([+-])(\d{0,4})$/.exec(texto);
  if (passo) {
    const dias = passo[2] === '' ? 1 : Number(passo[2]);
    return {
      iso: somarDiasData(baseIso || hoje, passo[1] === '-' ? -dias : dias),
      invalida: false,
    };
  }

  const [anoAtual, mesAtual] = hoje.split('-').map(Number);
  const anoDe = (t: string | undefined): number => {
    if (!t) {
      return anoAtual;
    }
    return t.length === 2 ? 2000 + Number(t) : Number(t);
  };

  const iso = /^(\d{4})-(\d{1,2})-(\d{1,2})$/.exec(texto);
  if (iso) {
    return montar(Number(iso[3]), Number(iso[2]), Number(iso[1]));
  }
  const partes = /^(\d{1,2})[/.-](\d{1,2})?(?:[/.-](\d{2}|\d{4})?)?$/.exec(texto);
  if (partes) {
    return montar(Number(partes[1]), partes[2] ? Number(partes[2]) : mesAtual, anoDe(partes[3]));
  }
  const corrido = /^(\d{1,2})$|^(\d{2})(\d{2})(\d{2}|\d{4})?$/.exec(texto);
  if (corrido) {
    return corrido[1]
      ? montar(Number(corrido[1]), mesAtual, anoAtual)
      : montar(Number(corrido[2]), Number(corrido[3]), anoDe(corrido[4]));
  }
  return INVALIDA;
};
