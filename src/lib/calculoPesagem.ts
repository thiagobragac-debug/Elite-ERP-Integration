import { vendePorArroba } from '../constants/especies';
/**
 * Conta de uma pesagem (GMD, variação, arrobas, faixa e projeção de abate). A pesagem em massa e o Pesar
 * do Campo usam esta mesma função, para o mesmo peso nunca dar dois resultados.
 */
import type { WeightRow } from './pesagemCampo';
import { gmdDoPar } from '../utils/curral';
import {
  arrobasCarcaca,
  classifyVariation,
  elegivelAbate,
  getCarcassYield,
  isGmdImplausivel,
  limitesDePesagem,
  metaAbateKg,
  parseLocalDate,
  parsePeso,
  projectDaysToTarget,
} from '../utils/zootecnia';

export interface CondicaoDaPesagem {
  /** AAAA-MM-DD */
  data: string;
  hoje: string;
  emJejum: boolean;
  quebraJejumPct: number;
  pesoBoiGordo: number;
}

/** dd/mm/aaaa a partir de 'AAAA-MM-DD' (sem deslocamento de fuso). */
const dia = (iso: string) => parseLocalDate(iso)?.toLocaleDateString('pt-BR') ?? iso;

export function calcularPesagem(row: WeightRow, c: CondicaoDaPesagem): WeightRow {
  const { data: date } = c;
  const w = parsePeso(row.newWeight);
  if (isNaN(w) || w <= 0) {
    return {
      ...row,
      evolucao: 0,
      gmd: 0,
      hasGmd: false,
      gmdAjustado: false,
      isTypoWarning: false,
      isTimeTravelWarning: false,
      dateError: null,
      outOfRange: false,
      arrobas: 0,
      diasParaAbate: null,
      isAbate: false,
    };
  }
  // Mesmas regras do servidor (trigger de pesagens): nada no futuro nem antes da entrada.
  const dateError =
    date && date > c.hoje
      ? 'Data futura'
      : date && row.entrada && date < row.entrada
        ? `Anterior à entrada (${dia(row.entrada)})`
        : null;
  const lastDay = row.lastDate ? String(row.lastDate).split('T')[0] : null;
  const isTimeTravel = !!lastDay && !!date && date < lastDay;
  // Pesagem antiga (histórico) não é comparada com o peso de uma data posterior.
  const limits = limitesDePesagem(row.categoria, isTimeTravel ? 0 : row.lastWeight, row.especie_id);
  const hasLast = row.lastWeight > 0;
  const diff = hasLast ? w - row.lastWeight : 0;
  // REB-34: par que mistura peso cheio e peso em jejum → converte o cheio (GMD "ajustado").
  const par =
    hasLast && !isTimeTravel
      ? gmdDoPar(
          {
            pesoAtual: w,
            jejumAtual: c.emJejum,
            pesoAnterior: row.lastWeight,
            jejumAnterior: !!row.lastEmJejum,
            dataAtual: date,
            dataAnterior: row.lastDate,
          },
          c.quebraJejumPct
        )
      : { gmd: null, ajustado: false };
  const gmdVal = par.gmd;
  const variation =
    hasLast && !isTimeTravel ? classifyVariation((diff / row.lastWeight) * 100) : 'ok';
  // Meta de abate: a mesma da lista e do dossiê (Configurações, ajustada por sexo e raça)
  const target = metaAbateKg(row.raca, row.sexo, c.pesoBoiGordo, row.especie_id);
  const days = projectDaysToTarget(w, target, gmdVal);

  return {
    ...row,
    evolucao: diff,
    gmd: gmdVal ?? 0,
    hasGmd: gmdVal !== null,
    gmdAjustado: par.ajustado,
    // Variação > 30% OU GMD impossível (ex.: +350 kg em 1 dia): exige confirmação explícita
    isTypoWarning: variation === 'confirm' || isGmdImplausivel(gmdVal),
    isTimeTravelWarning: isTimeTravel,
    dateError,
    outOfRange: w < limits.min || w > limits.max,
    // 0 = não mostra: quem não é vendido por arroba fica só com o peso
    arrobas: vendePorArroba(row.especie_id) ? arrobasCarcaca(w, getCarcassYield(row.raca)) : 0,
    diasParaAbate: days,
    isAbate: days === 0 && elegivelAbate(row),
  };
}
