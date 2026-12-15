/**
 * Leitura de cocho e previsto do trato (PCT-23 / NUT-02). Fonte única do cálculo na tela.
 *
 * Convenções:
 *  - previsto e fornecido em kg de MATÉRIA NATURAL (o que o vagão pesa);
 *  - consumo esperado da dieta em % do peso vivo na base de MATÉRIA SECA (sal mineral: g/cabeça/dia);
 *  - a nota do cocho ajusta o fornecido do último dia tratado, por cabeça (se entrou ou saiu boi, acompanha).
 */

export interface AjusteCocho {
  /** % a mais quando o cocho amanhece limpo (nota 0 ou −1). */
  aumentoPct: number;
  /** % a menos com sobra moderada (nota 2). */
  reducaoLevePct: number;
  /** % a menos com muita sobra (nota 3 ou 4). */
  reducaoAltaPct: number;
}

export const AJUSTE_COCHO_PADRAO: AjusteCocho = {
  aumentoPct: 5,
  reducaoLevePct: 5,
  reducaoAltaPct: 10,
};

export const NOTAS_COCHO: { nota: number; titulo: string; descricao: string }[] = [
  { nota: -1, titulo: 'Lambido', descricao: 'Cocho limpo e boi esperando com fome' },
  { nota: 0, titulo: 'Limpo', descricao: 'Sem sobra' },
  { nota: 1, titulo: 'Quase limpo', descricao: 'Só uma camada fina de ração' },
  { nota: 2, titulo: 'Sobra moderada', descricao: 'Até metade do que foi posto' },
  { nota: 3, titulo: 'Muita sobra', descricao: 'Mais da metade do que foi posto' },
  { nota: 4, titulo: 'Quase intacto', descricao: 'Boi não comeu: ver água, mistura e saúde' },
];

export const tituloNota = (nota: number): string =>
  NOTAS_COCHO.find((n) => n.nota === nota)?.titulo ?? String(nota);

/** Ajuste (%) do próximo trato para a nota: ≤0 aumenta, 1 mantém, 2 reduz pouco, ≥3 reduz mais. */
export const ajustePorNota = (nota: number, a: AjusteCocho = AJUSTE_COCHO_PADRAO): number => {
  if (nota <= 0) {
    return a.aumentoPct;
  }
  if (nota === 1) {
    return 0;
  }
  if (nota === 2) {
    return a.reducaoLevePct === 0 ? 0 : -a.reducaoLevePct;
  }
  return a.reducaoAltaPct === 0 ? 0 : -a.reducaoAltaPct;
};

// ── Formato devolvido por get_cocho_dia ─────────────────────────────────────

export interface CochoLote {
  lote_id: string;
  nome: string;
  confinado: boolean;
  cabecas: number;
  peso_medio: number | null;
  base: {
    data: string;
    dieta_id: string | null;
    fornecido_kg: number;
    sobra_kg: number | null;
    cabecas: number | null;
    tratos: number;
    tratos_no_dia: number;
  } | null;
  /** Leitura que ainda não virou trato. */
  leitura: { data: string; nota: number; ajuste_pct: number } | null;
  leitura_do_dia: { nota: number; ajuste_pct: number; observacao: string | null } | null;
  em_manejo_de_cocho: boolean;
  hoje: {
    tratos: number;
    numeros: number[];
    previsto_kg: number | null;
    fornecido_kg: number;
    fornecido_com_previsto_kg: number | null;
  };
  ultimo_trato: {
    trato_id: string;
    data: string;
    numero_trato: number | null;
    fornecido_kg: number;
    sobra_kg: number | null;
  } | null;
}

export interface CochoDia {
  data: string;
  resumo: {
    previsto_kg: number;
    fornecido_kg: number;
    eficiencia_pct: number | null;
    sobra_pct: number | null;
  };
  lotes: CochoLote[];
}

interface DietaConsumo {
  id?: string | null;
  tipo?: string | null;
  consumo_esperado?: number | null;
  percentual_ms?: number | null;
}

/** kg de matéria natural por DIA pelo consumo esperado da dieta (sem leitura de cocho). */
export function consumoTeoricoDia(
  lote: { num_animais?: number; peso_medio?: number },
  dieta: DietaConsumo | null
): number | null {
  const consumo = Number(dieta?.consumo_esperado) || 0;
  const cabecas = lote.num_animais || 0;
  if (!dieta || consumo <= 0 || cabecas <= 0) {
    return null;
  }
  if (dieta.tipo === 'Sal Mineral') {
    return (consumo * cabecas) / 1000;
  }
  const peso = lote.peso_medio || 0;
  if (peso <= 0) {
    return null;
  } // sem peso não há como estimar: melhor vazio do que zero
  const ms = Number(dieta.percentual_ms) > 0 ? Number(dieta.percentual_ms) / 100 : 1;
  return ((consumo / 100) * peso * cabecas) / ms;
}

export interface PrevistoDia {
  kg: number;
  /** De onde veio, para a tela explicar. */
  origem: 'cocho' | 'teorico';
  ajustePct: number;
}

/**
 * Previsto do dia para o lote.
 *  - Lote com leitura de cocho e a mesma dieta do último dia tratado: fornecido por cabeça × cabeças de hoje × ajuste.
 *  - Sem leitura na semana, dieta diferente ou sal mineral: consumo esperado da dieta (com o ajuste pendente, se houver).
 */
export function previstoDoDia(
  lote: { num_animais?: number; peso_medio?: number },
  dieta: DietaConsumo | null,
  cocho?: CochoLote | null
): PrevistoDia | null {
  const sal = dieta?.tipo === 'Sal Mineral';
  const ajustePct = sal ? 0 : Number(cocho?.leitura?.ajuste_pct) || 0;
  const fator = 1 + ajustePct / 100;
  const base = cocho?.base;
  if (
    !sal &&
    dieta &&
    cocho?.em_manejo_de_cocho &&
    base &&
    Number(base.fornecido_kg) > 0 &&
    String(base.dieta_id) === String(dieta.id)
  ) {
    const cabBase = Number(base.cabecas) || 0;
    const cabHoje = lote.num_animais || 0;
    const porCabeca = cabBase > 0 && cabHoje > 0 ? cabHoje / cabBase : 1;
    // Dia com trato faltando (1 de 2 lançado): completa pela média por trato, senão a base sairia pela metade.
    const completa = base.tratos > 0 ? Math.max(1, base.tratos_no_dia / base.tratos) : 1;
    return {
      kg: Number(base.fornecido_kg) * completa * porCabeca * fator,
      origem: 'cocho',
      ajustePct,
    };
  }
  const teorico = consumoTeoricoDia(lote, dieta);
  return teorico == null ? null : { kg: teorico * fator, origem: 'teorico', ajustePct };
}

/** Fornecido ÷ previsto em %; null sem previsto. */
export const eficienciaTrato = (
  fornecidoKg: number | null | undefined,
  previstoKg: number | null | undefined
): number | null =>
  Number(previstoKg) > 0 ? (Number(fornecidoKg || 0) / Number(previstoKg)) * 100 : null;

/** Faixa do confinamento: entre 95% e 105% do previsto está no alvo. */
export const eficienciaNoAlvo = (pct: number): boolean => pct >= 95 && pct <= 105;

/** Próximo número livre (1 a 6), dado o que já foi lançado no dia. */
export const proximoNumeroTrato = (lancados: number[]): number =>
  Math.min(6, (lancados.length ? Math.max(...lancados) : 0) + 1);

/** Parte do fornecido que foi de fato consumida (1 = sem sobra pesada). */
export const fracaoConsumida = (fornecidoKg: number, sobraKg: number | null | undefined): number =>
  fornecidoKg > 0 ? Math.max(0, 1 - (Number(sobraKg) || 0) / fornecidoKg) : 1;
