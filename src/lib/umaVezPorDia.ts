/**
 * Conferências que não precisam ir ao banco a cada tela aberta: o resultado vale até virar o dia no Brasil
 * ou até alguém chamar `esquecer` (quem grava algo que muda o resultado chama).
 * "sessao" vale só para a aba aberta; "aparelho" vale para todas as abas. Sair da conta apaga tudo.
 */
import { hojeBrasilia } from '../utils/date';

const PREFIXO = 'uma_vez_por_dia:';
type Onde = 'sessao' | 'aparelho';
export type Conferencia = 'quarentena' | 'certificados';

const loja = (onde: Onde): Storage => (onde === 'sessao' ? sessionStorage : localStorage);
const chave = (nome: Conferencia, tenantId: string) => `${PREFIXO}${nome}:${tenantId}`;

/** Valor guardado hoje, ou null quando é preciso conferir de novo. */
export function lerDeHoje(onde: Onde, nome: Conferencia, tenantId: string): number | null {
  try {
    const guardado = JSON.parse(loja(onde).getItem(chave(nome, tenantId)) || 'null');
    return guardado?.dia === hojeBrasilia() && typeof guardado.valor === 'number'
      ? guardado.valor
      : null;
  } catch {
    return null;
  }
}

export function guardarDeHoje(
  onde: Onde,
  nome: Conferencia,
  tenantId: string,
  valor: number
): void {
  try {
    loja(onde).setItem(chave(nome, tenantId), JSON.stringify({ dia: hojeBrasilia(), valor }));
  } catch {
    // armazenamento bloqueado ou cheio: confere de novo na próxima vez
  }
}

/** Apaga o que foi guardado de uma conferência, ou de todas quando não se diz qual. */
export function esquecer(nome?: Conferencia): void {
  const inicio = nome ? `${PREFIXO}${nome}:` : PREFIXO;
  for (const onde of ['sessao', 'aparelho'] as const) {
    try {
      Object.keys(loja(onde))
        .filter((k) => k.startsWith(inicio))
        .forEach((k) => loja(onde).removeItem(k));
    } catch {
      // armazenamento bloqueado: não havia nada guardado
    }
  }
}
