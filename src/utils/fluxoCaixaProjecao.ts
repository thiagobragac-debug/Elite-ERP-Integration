/**
 * Fluxo de caixa: saldo projetado e resumo por período.
 *
 * Regras (FIN-02):
 *  - O saldo parte do saldo REAL das contas e soma só o que ainda vai acontecer (linhas "a realizar"),
 *    em ordem de data. O que já foi realizado já está no saldo da conta (runningBalance = null).
 *  - Título vencido entra na data de hoje (campo `ordem`, devolvido pelo servidor), marcado "atrasado".
 *  - No mesmo dia, a saída vem antes da entrada: é o cenário prudente, que mostra o aperto antes.
 *  - O cálculo é feito sobre a lista COMPLETA do período; busca e filtros da tela só escondem linhas.
 */

export interface LinhaFluxo {
  id: string;
  /** Vencimento (a realizar) ou data do dinheiro (realizado), AAAA-MM-DD. */
  date: string;
  /** Data em que a linha pesa no saldo: vencido = hoje. Sem ela, vale `date`. */
  ordem?: string | null;
  amount: number;
  type: 'inflow' | 'outflow';
  status: 'paid' | 'pending';
}

export type LinhaComSaldo<T extends LinhaFluxo> = T & { runningBalance: number | null };

const arredonda = (v: number) => Math.round(v * 100) / 100;
const chaveData = (l: LinhaFluxo) => String(l.ordem || l.date || '');

/** Ordena por data de efeito (saída antes de entrada no mesmo dia) e acumula o saldo nas linhas a realizar. */
export function calcularSaldoProjetado<T extends LinhaFluxo>(
  linhas: T[],
  saldoInicial: number
): LinhaComSaldo<T>[] {
  const ordenadas = [...linhas].sort((a, b) => {
    const porData = chaveData(a).localeCompare(chaveData(b));
    if (porData !== 0) {
      return porData;
    }
    if (a.type !== b.type) {
      return a.type === 'outflow' ? -1 : 1;
    }
    return 0;
  });
  let saldo = Number(saldoInicial) || 0;
  return ordenadas.map((l) => {
    if (l.status === 'paid') {
      return { ...l, runningBalance: null };
    }
    saldo = arredonda(saldo + (l.type === 'inflow' ? Number(l.amount) : -Number(l.amount)));
    return { ...l, runningBalance: saldo };
  });
}

export type Agrupamento = 'semana' | 'mes';

export interface ResumoPeriodo {
  /** Primeiro dia do período (segunda-feira ou dia 1), AAAA-MM-DD. */
  inicio: string;
  entradas: number;
  saidas: number;
  saldoFinal: number;
  negativo: boolean;
  /** Verdadeiro só no primeiro período em que o saldo fica negativo. */
  primeiroNegativo: boolean;
}

/** Primeiro dia do período a que a data pertence: segunda-feira (semana) ou dia 1 (mês). */
export function inicioDoPeriodo(dataIso: string, agrupamento: Agrupamento): string {
  const [a, m, d] = dataIso.slice(0, 10).split('-').map(Number);
  if (agrupamento === 'mes') {
    return `${String(a).padStart(4, '0')}-${String(m).padStart(2, '0')}-01`;
  }
  const dt = new Date(Date.UTC(a, m - 1, d));
  const diaSemana = dt.getUTCDay(); // 0 = domingo
  dt.setUTCDate(dt.getUTCDate() - ((diaSemana + 6) % 7));
  return dt.toISOString().slice(0, 10);
}

/**
 * Entradas, saídas e saldo final por semana ou mês, só com o que ainda vai acontecer.
 * `linhas` deve ser a lista completa do período (sem filtros de tela).
 */
export function resumirPorPeriodo(
  linhas: LinhaFluxo[],
  saldoInicial: number,
  agrupamento: Agrupamento
): ResumoPeriodo[] {
  const aRealizar = linhas.filter((l) => l.status === 'pending');
  const porPeriodo = new Map<string, { entradas: number; saidas: number }>();
  for (const l of aRealizar) {
    const chave = inicioDoPeriodo(chaveData(l), agrupamento);
    const acc = porPeriodo.get(chave) || { entradas: 0, saidas: 0 };
    if (l.type === 'inflow') {
      acc.entradas += Number(l.amount);
    } else {
      acc.saidas += Number(l.amount);
    }
    porPeriodo.set(chave, acc);
  }
  let saldo = Number(saldoInicial) || 0;
  let achouNegativo = false;
  return [...porPeriodo.entries()]
    .sort(([a], [b]) => a.localeCompare(b))
    .map(([inicio, v]) => {
      saldo = arredonda(saldo + v.entradas - v.saidas);
      const negativo = saldo < 0;
      const primeiroNegativo = negativo && !achouNegativo;
      achouNegativo = achouNegativo || negativo;
      return {
        inicio,
        entradas: arredonda(v.entradas),
        saidas: arredonda(v.saidas),
        saldoFinal: saldo,
        negativo,
        primeiroNegativo,
      };
    });
}

/** Hoje (AAAA-MM-DD) no fuso de Brasília. */
export function hojeBrasilia(agora: Date = new Date()): string {
  return new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Sao_Paulo' }).format(agora);
}

/** Soma `dias` a uma data AAAA-MM-DD sem depender do fuso da máquina. */
export function somarDias(dataIso: string, dias: number): string {
  const [a, m, d] = dataIso.slice(0, 10).split('-').map(Number);
  const dt = new Date(Date.UTC(a, m - 1, d + dias));
  return dt.toISOString().slice(0, 10);
}
