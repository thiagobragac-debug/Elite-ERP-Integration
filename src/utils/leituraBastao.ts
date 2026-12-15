import { RFID_DIGITOS, soDigitos } from './sisbov';

export interface LinhaLeitura {
  brinco: string;
  brinco_eletronico?: string | null;
}

export type ResultadoLeitura =
  | { tipo: 'achou'; indice: number }
  | { tipo: 'varios'; quantidade: number }
  | { tipo: 'nao_achou' };

/**
 * Chip lido pelo bastão, ou '' se o texto não é uma leitura de chip.
 * Os leitores mandam os 15 dígitos puros, com espaços ou com prefixo próprio ("LA 076 0000…",
 * "A0000000076000…"): valem os 15 últimos dígitos.
 */
export function chipDaLeitura(texto: string): string {
  const digitos = soDigitos(texto);
  return digitos.length >= RFID_DIGITOS ? digitos.slice(-RFID_DIGITOS) : '';
}

/**
 * Acha o animal da leitura. Chip (15 dígitos) casa só com o brinco eletrônico; texto curto casa com
 * o brinco visual: exato primeiro, "contém" só quando é único (o peso não pode cair no animal errado).
 */
export function localizarAnimalPorLeitura(rows: LinhaLeitura[], texto: string): ResultadoLeitura {
  const busca = texto.trim().toLowerCase();
  if (!busca) {
    return { tipo: 'nao_achou' };
  }
  const exato = rows.findIndex((r) => r.brinco.trim().toLowerCase() === busca);
  if (exato >= 0) {
    return { tipo: 'achou', indice: exato };
  }
  const chip = chipDaLeitura(texto);
  if (chip) {
    const i = rows.findIndex((r) => soDigitos(r.brinco_eletronico) === chip);
    return i >= 0 ? { tipo: 'achou', indice: i } : { tipo: 'nao_achou' };
  }
  const parciais = rows
    .map((r, i) => (r.brinco.toLowerCase().includes(busca) ? i : -1))
    .filter((i) => i >= 0);
  if (parciais.length > 1) {
    return { tipo: 'varios', quantidade: parciais.length };
  }
  return parciais.length === 1 ? { tipo: 'achou', indice: parciais[0] } : { tipo: 'nao_achou' };
}
