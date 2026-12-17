import type { CaLimites } from '../constants/livestock';

/** O que `get_nutricao_indicadores` devolve (regras em 20270203120000_pct12_conversao_alimentar.sql). */
export interface IndicadoresNutricao {
  ca: number | null;
  ca_animais: number;
  ca_pares: number;
  ca_melhor_intervalo: number | null;
  ca_melhor_dias_trato: number | null;
  ca_dias_trato: number;
  ca_intervalo_minimo: number;
  ca_cobertura_minima_pct: number;
  consumo_ms_cab_dia: number | null;
  consumo_animais: number;
  consumo_dias: number;
  suplemento_g_cab_dia: number | null;
  suplemento_animais: number;
  suplemento_animais_com_base: number;
  suplemento_esperado_g: number | null;
}

export interface CartaoNutricao {
  value: string;
  subtitle: string;
  change: string;
  trend: 'up' | 'down' | 'neutral';
}

const num = (v: number, casas: number) =>
  v.toLocaleString('pt-BR', { minimumFractionDigits: casas, maximumFractionDigits: casas });
const plural = (n: number, um: string, varios: string) => `${n} ${n === 1 ? um : varios}`;

const INDISPONIVEL: CartaoNutricao = {
  value: '---',
  subtitle: 'Cálculo indisponível no momento',
  change: 'Tente atualizar a tela',
  trend: 'neutral',
};

/** Conversão alimentar: só com base válida; fora disso diz o que falta em vez de dar nota. */
export function cartaoConversao(
  d: IndicadoresNutricao | null,
  limites: Pick<CaLimites, 'excelente' | 'adequado'>
): CartaoNutricao {
  if (!d) {
    return INDISPONIVEL;
  }
  if (d.ca !== null) {
    const ca = Number(d.ca);
    return {
      value: `${num(ca, 2)} : 1`,
      subtitle: `${plural(d.ca_animais, 'animal', 'animais')} com dieta total entre duas pesagens (90 dias)`,
      change:
        ca <= limites.excelente
          ? '✓ Excelente'
          : ca <= limites.adequado
            ? '⚠ Adequado'
            : '⚑ Revisar dieta',
      trend: ca <= limites.adequado ? 'up' : 'down',
    };
  }
  let subtitle: string;
  if (d.ca_animais > 0) {
    subtitle = 'Os animais avaliados não ganharam peso no período';
  } else if (d.ca_dias_trato === 0) {
    subtitle = 'Sem dieta total lançada nos últimos 90 dias';
  } else if (d.ca_pares === 0) {
    subtitle = `${plural(d.ca_dias_trato, 'dia', 'dias')} com trato; faltam duas pesagens do mesmo animal`;
  } else {
    subtitle = `${plural(d.ca_melhor_dias_trato ?? 0, 'dia', 'dias')} com trato em ${plural(d.ca_melhor_intervalo ?? 0, 'dia', 'dias')} entre pesagens`;
  }
  return {
    value: 'Sem base',
    subtitle,
    change: `Exige ${d.ca_intervalo_minimo} dias entre pesagens e trato em ${d.ca_cobertura_minima_pct}% deles`,
    trend: 'neutral',
  };
}

/** Consumo de matéria seca: só dieta total (confinamento ou Total Mix), por animal-dia tratado. */
export function cartaoConsumoMs(d: IndicadoresNutricao | null): CartaoNutricao {
  if (!d) {
    return INDISPONIVEL;
  }
  if (d.consumo_ms_cab_dia === null) {
    return {
      value: 'Sem dados',
      subtitle: 'Sem dieta total lançada nos últimos 30 dias',
      change: 'Sal e suplemento não entram',
      trend: 'neutral',
    };
  }
  return {
    value: `${num(Number(d.consumo_ms_cab_dia), 2)} kg/cab/dia`,
    subtitle: `${plural(d.consumo_animais, 'animal', 'animais')} · ${plural(d.consumo_dias, 'dia', 'dias')} com trato`,
    change: 'Dieta total, últimos 30 dias',
    trend: 'neutral',
  };
}

/** Suplemento a pasto (sal, proteinado, ração fora do confinamento), em gramas por cabeça por dia. */
export function cartaoSuplemento(d: IndicadoresNutricao | null): CartaoNutricao {
  if (!d) {
    return INDISPONIVEL;
  }
  if (d.suplemento_g_cab_dia === null) {
    return d.suplemento_animais > 0
      ? {
          value: 'Sem base',
          subtitle: `${plural(d.suplemento_animais, 'animal', 'animais')} com um só dia de fornecimento`,
          change: 'Exige dois dias de fornecimento para medir',
          trend: 'neutral',
        }
      : {
          value: 'Sem dados',
          subtitle: 'Sem sal ou suplemento lançado nos últimos 90 dias',
          change: 'Lançar o fornecimento no lote',
          trend: 'neutral',
        };
  }
  const esperado = d.suplemento_esperado_g;
  return {
    value: `${num(Number(d.suplemento_g_cab_dia), 0)} g/cab/dia`,
    subtitle: `${plural(d.suplemento_animais_com_base, 'animal', 'animais')} · média entre fornecimentos (90 dias)`,
    change: esperado
      ? `Esperado ${num(Number(esperado), 0)} g/cab/dia`
      : 'Fora da conversão alimentar',
    trend: 'neutral',
  };
}
