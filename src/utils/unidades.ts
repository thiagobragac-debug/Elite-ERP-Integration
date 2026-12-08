/**
 * Conversão entre unidades de estoque. Espelha `fn_fator_unidade` do servidor (a regra de
 * capacidade do depósito usa a mesma tabela), para a tela e o servidor nunca discordarem.
 *
 * Só converte dentro da mesma grandeza (massa ou volume). Unidades "livres" (un, dose, saco...)
 * só contam quando são exatamente a mesma unidade.
 */
const GRANDEZAS: Record<string, { grupo: 'massa' | 'volume'; fator: number }> = {
  kg: { grupo: 'massa', fator: 1 },
  g: { grupo: 'massa', fator: 0.001 },
  t: { grupo: 'massa', fator: 1000 },
  ton: { grupo: 'massa', fator: 1000 },
  tonelada: { grupo: 'massa', fator: 1000 },
  toneladas: { grupo: 'massa', fator: 1000 },
  l: { grupo: 'volume', fator: 1 },
  lt: { grupo: 'volume', fator: 1 },
  litro: { grupo: 'volume', fator: 1 },
  litros: { grupo: 'volume', fator: 1 },
  ml: { grupo: 'volume', fator: 0.001 },
  'm³': { grupo: 'volume', fator: 1000 },
  m3: { grupo: 'volume', fator: 1000 },
};

const normaliza = (unidade?: string | null) => (unidade || '').trim().toLowerCase();

/** Quanto vale 1 `origem` expresso em `destino`; null quando não há conversão possível. */
export function fatorUnidade(origem?: string | null, destino?: string | null): number | null {
  const o = normaliza(origem);
  const d = normaliza(destino);
  if (!o || !d) {
    return null;
  }
  const go = GRANDEZAS[o];
  const gd = GRANDEZAS[d];
  if (!go && !gd) {
    return o === d ? 1 : null;
  }
  if (go && gd && go.grupo === gd.grupo) {
    return go.fator / gd.fator;
  }
  return null;
}

/**
 * Soma saldos de produtos em unidades diferentes na unidade da capacidade do depósito.
 * `semConversao` conta os itens que não puderam entrar na soma (unidade de outra grandeza).
 */
export function saldoNaUnidade(
  saldos: { quantidade: number | string | null; unidade?: string | null }[],
  unidadeAlvo?: string | null
): { total: number; semConversao: number } {
  let total = 0;
  let semConversao = 0;
  for (const s of saldos) {
    const qtd = Number(s.quantidade || 0);
    if (!qtd) {
      continue;
    }
    const fator = fatorUnidade(s.unidade, unidadeAlvo);
    if (fator === null) {
      semConversao += 1;
    } else {
      total += qtd * fator;
    }
  }
  return { total, semConversao };
}
