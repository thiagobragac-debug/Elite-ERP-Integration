/**
 * Resultado do lote (PCT-15). Os números vêm do servidor (`resultado_lote()`, `resultado_lotes()`), lidos do motor
 * único de custo do PCT-14. Este arquivo só descreve o formato e espelha as fórmulas para conferência e testes:
 * nenhuma tela soma custo por conta própria.
 *
 * @ = 15 kg de carcaça. Rendimento de saída = parâmetro `rendimentoCarcaca` (padrão 52%); o de entrada é 4 p.p. menor.
 */

import { KG_POR_ARROBA } from '../constants/livestock';
import { DIFERENCA_RENDIMENTO_ENTRADA_PP } from './zootecnia';

/** Formato devolvido por `resultado_lote()` (campos monetários e de @ chegam como número ou texto numérico). */
export interface ResultadoLote {
  lote_id: string;
  lote_nome?: string | null;
  status?: string | null;
  fechado?: boolean;
  fechado_em?: string | null;
  cabecas_entraram?: number;
  cabecas_atuais?: number;
  vendidas?: number;
  perdas_qtd?: number;
  /** Animais vivos que saíram do lote sem lote novo (soltura): o custo deles segue no lote. */
  cabecas_soltas?: number;
  /** Custos do lote fora dos animais: custo fixo por cabeça-dia e diária operacional do confinamento. */
  custo_fixo_lote?: number | string | null;
  custo_operacional_confinamento?: number | string | null;
  custo_aquisicao?: number | string | null;
  custo_nutricao?: number | string | null;
  custo_sanidade?: number | string | null;
  custo_outros?: number | string | null;
  /** Parte de custo_outros que veio de despesas do Financeiro rateadas no lote (PCT-16). */
  custo_despesas?: number | string | null;
  /** Despesa lançada no lote em mês sem nenhum animal nele: não entrou no custo (PCT-16). */
  despesas_sem_animais?: number | string | null;
  custo_total_com_perdas?: number | string | null;
  custo_perdas?: number | string | null;
  custo_vendidos?: number | string | null;
  receita?: number | string | null;
  receita_estimada?: boolean;
  arrobas_entrada?: number | string | null;
  arrobas_saida?: number | string | null;
  arrobas_vendidas?: number | string | null;
  arrobas_produzidas?: number | string | null;
  cabeca_dias?: number | string | null;
  /** O número principal segue a opção da fazenda (D-06): padrão "com perdas". */
  custo_arroba_produzida?: number | string | null;
  custo_arroba_produzida_com_perdas?: number | string | null;
  custo_arroba_produzida_sem_perdas?: number | string | null;
  principal_sem_perdas?: boolean;
  custo_arroba_vendida?: number | string | null;
  custo_cabeca_dia?: number | string | null;
  margem?: number | string | null;
  margem_pct?: number | string | null;
  margem_cabeca?: number | string | null;
  margem_arroba?: number | string | null;
}

/** Arrobas de carcaça ganhas por um animal: carcaça de saída − carcaça de entrada, cada uma com o seu rendimento. */
export function arrobasGanhas(
  pesoEntradaKg: number,
  pesoSaidaKg: number,
  rendimentoSaidaPct = 52
): number {
  if (!(pesoEntradaKg > 0) || !(pesoSaidaKg > 0)) {
    return 0;
  }
  const rendEntrada = rendimentoSaidaPct - DIFERENCA_RENDIMENTO_ENTRADA_PP;
  return (
    (pesoSaidaKg * (rendimentoSaidaPct / 100) - pesoEntradaKg * (rendEntrada / 100)) / KG_POR_ARROBA
  );
}

/** Custo da @ produzida: custo de produção (sem a compra do animal) ÷ @ ganhas. Nulo sem @ ganhas. */
export function custoArrobaProduzida(
  custoProducao: number,
  arrobasProduzidas: number
): number | null {
  return arrobasProduzidas > 0 ? Math.round((custoProducao / arrobasProduzidas) * 100) / 100 : null;
}

/** Margem do lote: receita − custo dos animais vendidos − custo das perdas (animais mortos, descartados ou extraviados). */
export function margemLote(receita: number, custoVendidos: number, custoPerdas: number): number {
  return Math.round((receita - custoVendidos - custoPerdas) * 100) / 100;
}

/** Converte o valor numérico (ou texto numérico) devolvido pelo servidor. Vazio e inválido viram null. */
export function numeroOuNulo(v: unknown): number | null {
  if (v === null || v === undefined || v === '') {
    return null;
  }
  const n = Number(v);
  return Number.isFinite(n) ? n : null;
}

const BRL = new Intl.NumberFormat('pt-BR', { style: 'currency', currency: 'BRL' });
export const formatarReais = (v: unknown): string => {
  const n = numeroOuNulo(v);
  return n === null ? '—' : BRL.format(n);
};

/** Texto do rótulo do número principal da @ produzida, conforme a opção da fazenda. */
export const rotuloArrobaProduzida = (semPerdas?: boolean): string =>
  semPerdas ? 'Custo da @ produzida (sem perdas)' : 'Custo da @ produzida (com perdas)';

const numeroBR = (v: unknown, casas = 1): string => {
  const n = numeroOuNulo(v);
  return n === null
    ? '—'
    : n.toLocaleString('pt-BR', { minimumFractionDigits: casas, maximumFractionDigits: casas });
};

/** Linhas do PDF do resultado do lote (REB-18): os mesmos números da tela, sem recalcular nada. */
export function linhasResultadoLote(
  r: ResultadoLote,
  podeVerFinanceiro = true
): Array<{ Indicador: string; Valor: string }> {
  const linhas: Array<{ Indicador: string; Valor: string }> = [
    { Indicador: 'Lote', Valor: String(r.lote_nome || '—') },
    { Indicador: 'Situação', Valor: r.fechado ? 'Encerrado (valores guardados)' : 'Parcial' },
    { Indicador: 'Cabeças que entraram', Valor: numeroBR(r.cabecas_entraram, 0) },
    { Indicador: 'Cabeças vendidas', Valor: numeroBR(r.vendidas, 0) },
    { Indicador: 'Perdas (mortes e extravios)', Valor: numeroBR(r.perdas_qtd, 0) },
    { Indicador: '@ produzidas', Valor: numeroBR(r.arrobas_produzidas) },
  ];
  if (!podeVerFinanceiro) {
    return linhas;
  }
  linhas.push(
    { Indicador: 'Receita', Valor: formatarReais(r.receita) },
    { Indicador: 'Custo de aquisição', Valor: formatarReais(r.custo_aquisicao) },
    { Indicador: 'Custo de nutrição', Valor: formatarReais(r.custo_nutricao) },
    { Indicador: 'Custo de sanidade', Valor: formatarReais(r.custo_sanidade) },
    { Indicador: 'Outros custos', Valor: formatarReais(r.custo_outros) },
    { Indicador: 'Custo total (com perdas)', Valor: formatarReais(r.custo_total_com_perdas) },
    {
      Indicador: rotuloArrobaProduzida(r.principal_sem_perdas),
      Valor: formatarReais(r.custo_arroba_produzida),
    },
    { Indicador: 'Custo por cabeça-dia', Valor: formatarReais(r.custo_cabeca_dia) },
    { Indicador: 'Margem do lote', Valor: formatarReais(r.margem) },
    { Indicador: 'Margem por cabeça', Valor: formatarReais(r.margem_cabeca) },
    { Indicador: 'Margem por @', Valor: formatarReais(r.margem_arroba) }
  );
  return linhas;
}
