/** Indicadores do painel de Compras calculados só com dados reais (EST-09). */
import { normalizarPropostas } from './cotacao';

export interface PedidoPainel {
  id: string;
  status: string;
  valor_total: number | null;
}

/**
 * Economia dos mapas contratados: média do custo total das propostas menos o custo total da
 * contratada (preço x quantidade + frete). Mapa sem contratada ou com uma só proposta não conta.
 */
export function economiaContratada(mapa: unknown): number {
  const validas = normalizarPropostas(mapa).filter((p) => p.valida);
  const vencedora = validas.find((p) => p.vencedor);
  if (!vencedora || validas.length < 2) {
    return 0;
  }
  const media = validas.reduce((s, p) => s + p.custoTotal, 0) / validas.length;
  return media - vencedora.custoTotal;
}

/** Saldo a receber dos pedidos liberados/parciais (valor menos o já faturado em notas do pedido). */
export function exposicaoCaixa(
  pedidos: PedidoPainel[],
  notas: { pedido_id: string | null; valor_total: number | null }[]
): number {
  const faturado = new Map<string, number>();
  for (const n of notas) {
    if (n.pedido_id) {
      faturado.set(n.pedido_id, (faturado.get(n.pedido_id) || 0) + Number(n.valor_total || 0));
    }
  }
  return pedidos
    .filter((p) => p.status === 'ordered' || p.status === 'partial')
    .reduce((s, p) => s + Math.max(Number(p.valor_total || 0) - (faturado.get(p.id) || 0), 0), 0);
}

/** Soma por mês (AAAA-MM) dos últimos meses com dado: é a série do gráfico, sem pontos sintéticos. */
export function serieMensal<T>(
  linhas: T[],
  data: (l: T) => string | null | undefined,
  valor: (l: T) => number,
  meses = 7
): { value: number; label: string }[] {
  const soma = new Map<string, number>();
  for (const l of linhas) {
    const mes = data(l)?.slice(0, 7);
    if (mes) {
      soma.set(mes, (soma.get(mes) || 0) + valor(l));
    }
  }
  return Array.from(soma.entries())
    .sort((a, b) => a[0].localeCompare(b[0]))
    .slice(-meses)
    .map(([mes, v]) => ({
      value: Math.round(v),
      label: `${mes.slice(5)}/${mes.slice(2, 4)}`,
    }));
}
