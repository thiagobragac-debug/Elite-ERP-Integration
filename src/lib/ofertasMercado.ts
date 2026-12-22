/** Contas das ofertas de compradores (MER-11): valor à vista, líquido na fazenda e diferencial contra o indicador. */
import { valorAVista } from './precoPraca';

export interface OfertaConta {
  preco: number;
  prazo_dias: number;
  distancia_km?: number | null;
  /** bonificação (+) ou desconto (−) por unidade, pago junto com o preço */
  bonificacao?: number | null;
  /** false = preço sujeito à retenção de Funrural/Senar */
  livre_de_retencao?: boolean | null;
}

/** Frete em R$ por arroba: distância × R$/km ÷ @ da carga. Null sem os três dados. */
export function freteDaArroba(
  distanciaKm: number | null | undefined,
  reaisPorKm: number | null | undefined,
  arrobasDaCarga: number | null | undefined
): number | null {
  const km = Number(distanciaKm);
  const rkm = Number(reaisPorKm);
  const arr = Number(arrobasDaCarga);
  if (!(km > 0) || !(rkm > 0) || !(arr > 0)) {
    return null;
  }
  return (km * rkm) / arr;
}

/** Preço combinado: preço da oferta mais a bonificação (ou menos o desconto). */
export function precoComBonificacao(o: OfertaConta): number {
  return Math.round((Number(o.preco) + (Number(o.bonificacao) || 0)) * 100) / 100;
}

/** Valor líquido na fazenda: à vista menos o frete por @. Sem dados de frete, é o próprio à vista. */
export function valorLiquido(
  o: OfertaConta,
  taxaMensalPct: number,
  reaisPorKm: number | null | undefined,
  arrobasDaCarga: number | null | undefined,
  /** alíquota (%) de Funrural/Senar da empresa na venda; só incide em oferta com retenção (FRO-19) */
  retencaoPct?: number | null
): number {
  const frete = freteDaArroba(o.distancia_km, reaisPorKm, arrobasDaCarga);
  const retencao = o.livre_de_retencao === false ? Number(retencaoPct) || 0 : 0;
  const aVista = valorAVista({ ...o, preco: precoComBonificacao(o) }, taxaMensalPct);
  return aVista * (1 - retencao / 100) - (frete ?? 0);
}

export interface OfertaHistorico extends OfertaConta {
  comprador: string;
  parceiro_id?: string | null;
  categoria: string;
  data_oferta: string;
}

export interface DiferencialComprador {
  chave: string;
  comprador: string;
  ofertas: number;
  /** média de (à vista − indicador do dia da oferta), em R$/@ */
  diferencial: number;
}

/**
 * Quanto cada comprador pagou, em média, acima ou abaixo do indicador nos últimos `dias` dias (boi gordo).
 * `cotacoes` = indicador de cada dia ({date, value}); a oferta usa a cotação do dia ou a mais recente antes dela.
 */
export function diferencialPorComprador(
  ofertas: OfertaHistorico[],
  cotacoes: { date: string; value: number }[],
  taxaMensalPct: number,
  hoje: string,
  dias = 90
): DiferencialComprador[] {
  const corte = new Date(`${hoje}T12:00:00`);
  corte.setDate(corte.getDate() - dias);
  const desde = `${corte.getFullYear()}-${String(corte.getMonth() + 1).padStart(2, '0')}-${String(corte.getDate()).padStart(2, '0')}`;
  const ordenadas = [...cotacoes].sort((a, b) => a.date.localeCompare(b.date));
  const doDia = (dia: string): number | null => {
    let v: number | null = null;
    for (const c of ordenadas) {
      if (c.date > dia) {
        break;
      }
      v = Number(c.value);
    }
    return v;
  };
  const grupos = new Map<string, { comprador: string; soma: number; n: number }>();
  for (const o of ofertas) {
    if (o.categoria !== 'BOI_GORDO' || o.data_oferta < desde || o.data_oferta > hoje) {
      continue;
    }
    const ind = doDia(o.data_oferta);
    if (ind === null) {
      continue;
    }
    const chave = o.parceiro_id || o.comprador.trim().toLowerCase();
    const g = grupos.get(chave) ?? { comprador: o.comprador, soma: 0, n: 0 };
    g.soma += valorAVista(o, taxaMensalPct) - ind;
    g.n += 1;
    grupos.set(chave, g);
  }
  return Array.from(grupos.entries())
    .map(([chave, g]) => ({
      chave,
      comprador: g.comprador,
      ofertas: g.n,
      diferencial: g.soma / g.n,
    }))
    .sort((a, b) => b.diferencial - a.diferencial);
}
