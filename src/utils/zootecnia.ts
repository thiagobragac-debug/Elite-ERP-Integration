/**
 * Regras zootécnicas ÚNICAS da pesagem (bovinocultura).
 *
 * Antes cada tela mantinha a sua própria cópia (WeightForm, WeightManagement,
 * BatchWeightModal), com valores diferentes. Tudo que for meta de abate,
 * rendimento de carcaça, limites de peso, faixas de classe, limiares de GMD e
 * cálculo de GMD/arroba deve vir DAQUI.
 *
 * Convenções (Tauze):
 *  - @ de carcaça = 15 kg
 *  - GMD só existe entre duas pesagens em dias DIFERENTES (mesmo dia => null)
 */
import {
  categoriasDaEspecie,
  ESPECIE_DO_CADASTRO,
  METAS_POR_RACA,
  temAbate,
  regrasDoAnimal,
  usaMetasDoGado,
  type EspecieId,
  nomeDaCategoria,
  temControleDeVermes,
} from '../constants/especies';
import { KG_POR_ARROBA, semAcento } from '../constants/livestock';
import { numeroBr } from './numeroDigitado';

/** Peso (kg) de uma arroba de carcaça. */
export const ARROBA_CARCACA_KG = KG_POR_ARROBA;

// ── Raça / sexo ─────────────────────────────────────────────────────────────

export const normalizeBreedKey = (raca?: string | null): string =>
  (raca || '')
    .toLowerCase()
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .replace(/[^a-z]/g, '');

export const isFemale = (sexo?: string | null): boolean => {
  const s = (sexo || '').toUpperCase().normalize('NFD').replace(/[̀-ͯ]/g, '').trim();
  return s === 'F' || s === 'FEMEA';
};

/** Rendimento de carcaça estimado (%) por raça. */
export const CARCASS_YIELD_BY_BREED: Record<string, number> = {
  nelore: 50,
  brangus: 54,
  angus: 58,
  brahman: 50,
  simental: 56,
  limousin: 57,
  hereford: 55,
  gir: 49,
  guzera: 50,
  girolando: 48,
  default: 52,
};

export const getCarcassYield = (raca?: string | null): number =>
  CARCASS_YIELD_BY_BREED[normalizeBreedKey(raca)] ?? CARCASS_YIELD_BY_BREED.default;

/** Arrobas de CARCAÇA a partir do peso vivo e do rendimento (%). */
export const arrobasCarcaca = (pesoVivoKg: number, rendimentoPct: number): number =>
  pesoVivoKg > 0 ? (pesoVivoKg * (rendimentoPct / 100)) / ARROBA_CARCACA_KG : 0;

// ── Limites de peso por categoria ───────────────────────────────────────────

/** Aceita na pesagem de uma espécie que esta versão não conhece: só barra erro de digitação. */
const FAIXA_SEM_ESPECIE = { min: 5, max: 1500 };

export const getWeightLimits = (
  categoria?: string | null,
  especieId?: string | null
): { min: number; max: number } => {
  const regra = regrasDoAnimal(especieId);
  if (!regra) {
    return FAIXA_SEM_ESPECIE;
  }
  const alvo = semAcento(categoria || '');
  return (
    categoriasDaEspecie(especieId).find((c) => semAcento(c.nome) === alvo)?.pesoKg ?? {
      min: regra.pesoMinKg,
      max: regra.pesoMaxKg,
    }
  );
};

// ── Variação entre pesagens ─────────────────────────────────────────────────

/** > warnPct: alerta visual. > confirmPct: exige confirmação explícita. */
export const WEIGHT_VARIATION = { warnPct: 15, confirmPct: 30 } as const;

export type VariationLevel = 'ok' | 'warn' | 'confirm';

export const classifyVariation = (percentChange: number): VariationLevel => {
  const abs = Math.abs(percentChange);
  if (abs > WEIGHT_VARIATION.confirmPct) {
    return 'confirm';
  }
  if (abs > WEIGHT_VARIATION.warnPct) {
    return 'warn';
  }
  return 'ok';
};

// ── GMD ─────────────────────────────────────────────────────────────────────

/** Limiares únicos de GMD (kg/dia) para cor, filtro e selo. */
export const GMD_THRESHOLDS = { high: 0.8, medium: 0.4 } as const;

export type GmdLevel = 'high' | 'medium' | 'low';

export const gmdLevel = (gmd: number): GmdLevel =>
  gmd >= GMD_THRESHOLDS.high ? 'high' : gmd >= GMD_THRESHOLDS.medium ? 'medium' : 'low';

/**
 * GMD (kg/dia) além do que um bovino ganha ou perde de verdade: indica erro de digitação
 * do peso ou da data (ex.: +350 kg em 1 dia), não "performance excelente".
 */
export const GMD_MAX_PLAUSIVEL = 3;

export const isGmdImplausivel = (gmd: number | null | undefined): boolean =>
  gmd != null && Number.isFinite(gmd) && Math.abs(gmd) > GMD_MAX_PLAUSIVEL;

/** Data 'YYYY-MM-DD' (ou ISO) -> Date ao meio-dia local (sem deslocamento de fuso). */
export const parseLocalDate = (raw?: string | null): Date | null => {
  if (!raw) {
    return null;
  }
  const day = String(raw).split('T')[0];
  const d = new Date(`${day}T12:00:00`);
  return Number.isNaN(d.getTime()) ? null : d;
};

/** Data local 'YYYY-MM-DD' (sem deslocamento de fuso) — o que o <input type="date"> espera. */
export const toLocalISODate = (d: Date): string =>
  `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;

/** Soma `dias` a uma data 'YYYY-MM-DD' e devolve 'YYYY-MM-DD' (calendário local). */
export const addDaysISO = (raw: string | null | undefined, dias: number): string | null => {
  const base = parseLocalDate(raw);
  if (!base) {
    return null;
  }
  base.setDate(base.getDate() + Math.trunc(dias));
  return toLocalISODate(base);
};

/**
 * Carência de ABATE efetiva de um manejo: o maior entre `carencia_dias` (legado)
 * e `carencia_abate_dias` — mesma regra do romaneio no banco.
 */
export const carenciaAbateEfetiva = (s: {
  carencia_dias?: number | string | null;
  carencia_abate_dias?: number | string | null;
}): number => Math.max(Number(s.carencia_dias) || 0, Number(s.carencia_abate_dias) || 0);

export interface LiberacaoCarencia {
  /** Primeiro dia em que o animal está liberado (manejo + carência + 1). */
  dataLiberacao: Date;
  /** Dias até a liberação (> 0 = ainda bloqueado). */
  diasRestantes: number;
  bloqueado: boolean;
}

/**
 * Liberação após carência. Mesma regra do banco (process_romaneio_embarque):
 * o animal fica bloqueado até o DIA em que `data_manejo + carência` vence,
 * inclusive — portanto o primeiro dia liberado é o seguinte. Null sem carência
 * ou com data inválida.
 */
export const calcLiberacaoCarencia = (
  dataManejo: string | null | undefined,
  dias: number,
  hoje: Date = new Date()
): LiberacaoCarencia | null => {
  const base = parseLocalDate(dataManejo);
  if (!base || !(dias > 0)) {
    return null;
  }
  const dataLiberacao = new Date(base);
  dataLiberacao.setDate(dataLiberacao.getDate() + Math.trunc(dias) + 1);
  const ref = new Date(hoje);
  ref.setHours(12, 0, 0, 0);
  const diasRestantes = Math.round((dataLiberacao.getTime() - ref.getTime()) / 86400000);
  return { dataLiberacao, diasRestantes, bloqueado: diasRestantes > 0 };
};

/**
 * Número de uma dose digitada: aceita vírgula decimal ("2,5 ml" = 2.5) e usa o
 * primeiro número do texto ("1ml/50kg" = 1). Sem número ou zero => 1.
 * Espelha public.parse_dose_numeric (SQL).
 */
export const parseDoseNumeric = (raw: unknown): number => {
  const m = String(raw ?? '')
    .replace(',', '.')
    .match(/\d+(?:\.\d+)?/);
  const n = m ? Number(m[0]) : 0;
  return n > 0 ? n : 1;
};

/** Dias inteiros entre duas datas (b - a); null se alguma for inválida. */
export const daysBetween = (a?: string | null, b?: string | null): number | null => {
  const da = parseLocalDate(a);
  const db = parseLocalDate(b);
  if (!da || !db) {
    return null;
  }
  return Math.round((db.getTime() - da.getTime()) / 86400000);
};

/**
 * Intervalo mínimo (dias) entre duas pesagens para o GMD valer (PCT-20/REB-14). Abaixo disso o ganho é
 * enchimento do trato digestivo (3% a 5% do peso vivo), não desempenho. O servidor lê o mesmo valor em
 * fazendas.configuracoes.pecuaria.gmdIntervaloMinimoDias (fn_gmd_animais).
 */
export const GMD_INTERVALO_MINIMO_PADRAO = 21;

/**
 * GMD (kg/dia) entre a pesagem anterior e a atual.
 * Retorna null quando não há anterior, quando as datas são inválidas ou quando o intervalo é menor que
 * `minDias` (padrão 21; pesagens no mesmo dia nunca geram GMD).
 */
export const computeGmd = (
  pesoAtual: number,
  dataAtual: string | null | undefined,
  pesoAnterior: number | null | undefined,
  dataAnterior: string | null | undefined,
  minDias: number = GMD_INTERVALO_MINIMO_PADRAO
): number | null => {
  if (pesoAnterior == null || !(pesoAnterior > 0) || !(pesoAtual > 0)) {
    return null;
  }
  const days = daysBetween(dataAnterior, dataAtual);
  if (days == null || days <= 0 || days < Math.max(1, minDias)) {
    return null;
  }
  return (pesoAtual - pesoAnterior) / days;
};

/**
 * Dias até atingir o peso-alvo. 0 se já atingiu; null se não há GMD positivo.
 */
export const projectDaysToTarget = (
  pesoAtual: number,
  alvo: number,
  gmd: number | null | undefined
): number | null => {
  if (pesoAtual >= alvo) {
    return 0;
  }
  if (gmd == null || !(gmd > 0) || !Number.isFinite(alvo)) {
    return null;
  }
  return Math.ceil((alvo - pesoAtual) / gmd);
};

// ── Classes de peso (curva do lote) ─────────────────────────────────────────

/**
 * O servidor (get_lot_weight_performance) separa pela meta de abate de CADA animal (70%, 90% e 100%), não por
 * quilos fixos: a novilha de 400 kg pode estar pronta e o boi de 400 kg ainda em recria.
 */
export const WEIGHT_CLASS_LABELS = {
  light: 'Bezerros / Leves (abaixo de 70% da meta de abate)',
  recria: 'Recria (de 70% a 90% da meta)',
  termination: 'Terminação (de 90% a 100% da meta)',
  ready: 'Pronto para o abate (na meta ou acima)',
} as const;

// ── Animais elegíveis para pesagem ──────────────────────────────────────────

/**
 * Status que NÃO podem receber pesagem. O banco grava status em MAIÚSCULAS
 * (trigger de normalização + CHECK), mas há legados em minúsculas.
 */
export const STATUS_SEM_PESAGEM = [
  'A_CHEGAR', // comprado que ainda não chegou
  'VENDIDO',
  'MORTO',
  'ABATIDO',
  'EXCLUIDO',
  'TRANSFERIDO',
  'ARQUIVADO',
  'DESCARTADO',
  'EXTRAVIADO',
  'descartado',
  'extraviado',
  'vendido',
  'morto',
  'abatido',
  'arquivado',
];

/** Filtro PostgREST (.or) de animais ainda pesáveis (NULL é aceito). */
export const FILTRO_ANIMAL_PESAVEL = `status.is.null,status.not.in.(${STATUS_SEM_PESAGEM.join(',')})`;

/** Converte "450,5" ou "450.5" em número (aceita a vírgula decimal brasileira). */
export const parsePeso = (raw: string | number | null | undefined): number => numeroBr(raw);

// ── Chaves de armazenamento de preferências ─────────────────────────────────

/** Preço de referência da @ (R$/@ de carcaça) — por tenant. */
export const arrobaPriceStorageKey = (tenantId?: string | null) =>
  `tauze_arroba_price:${tenantId || 'default'}`;

// ── Unidade de estoque → kg ─────────────────────────────────────────────────

/**
 * Fator unidade → kg. Espelha public.fn_fator_kg no banco: o estoque é guardado na unidade
 * do produto (kg, g, tonelada) e a nutrição trabalha em kg. Devolve null quando a unidade
 * não é de massa (saco, litro, dose...): nesse caso não existe conversão segura.
 */
export const fatorKg = (unidade?: string | null, pesoUnitarioKg?: number | null): number | null => {
  const u = (unidade || '').trim().toUpperCase();
  if (u === '' || ['KG', 'KGS', 'QUILO', 'QUILOS'].includes(u)) {
    return 1;
  }
  if (['G', 'GR', 'GRAMA', 'GRAMAS'].includes(u)) {
    return 0.001;
  }
  if (['T', 'TON', 'TONELADA', 'TONELADAS'].includes(u)) {
    return 1000;
  }
  // Unidade que não é de massa (saco, un...) com o peso por unidade informado no cadastro.
  const peso = Number(pesoUnitarioKg);
  return Number.isFinite(peso) && peso > 0 ? peso : null;
};

/**
 * Custo por kg a partir do custo por unidade de estoque (R$/t → R$/kg, R$/g → R$/kg).
 * Unidade sem conversão para kg devolve null: quem chama decide o que mostrar.
 */
export const custoPorKg = (
  custoPorUnidade: number | null | undefined,
  unidade?: string | null,
  pesoUnitarioKg?: number | null
): number | null => {
  const f = fatorKg(unidade, pesoUnitarioKg);
  if (f == null) {
    return null;
  }
  return (Number(custoPorUnidade) || 0) / f;
};

/**
 * Meta de peso para abate (kg): UMA fonte para lista, dossiê e pesagem.
 * O macho usa o "peso do boi gordo" das Configurações > Rebanho (o mesmo que classifica a
 * categoria "Boi Gordo"). A fêmea usa a mesma meta ajustada pela proporção fêmea/macho da raça
 * (Nelore: 420 ÷ 480). Antes havia três metas diferentes para o mesmo animal (500 na lista,
 * 450 no dossiê, e a da raça na pesagem) e a tabela por raça nunca era usada.
 * Outra espécie usa a meta dela; espécie que esta versão não conhece nunca fica pronta (Infinity).
 */
export const metaAbateKg = (
  raca?: string | null,
  sexo?: string | null,
  pesoBoiGordo?: number | null,
  especieId?: string | null
): number => {
  const regra = regrasDoAnimal(especieId);
  if (!regra || !temAbate(especieId)) {
    return Infinity;
  }
  const base =
    usaMetasDoGado(especieId) && Number(pesoBoiGordo) > 0
      ? Number(pesoBoiGordo)
      : regra.pesoTerminadoKg;
  if (!isFemale(sexo)) {
    return base;
  }
  const chave = normalizeBreedKey(raca);
  const metas = METAS_POR_RACA[(especieId || ESPECIE_DO_CADASTRO.especie_id) as EspecieId];
  const daRaca = Object.entries(metas).find(([nome]) => normalizeBreedKey(nome) === chave)?.[1];
  const t = daRaca ?? { macho: regra.pesoTerminadoKg, femea: regra.pesoTerminadoFemeaKg };
  return Math.round(base * (t.femea / t.macho));
};

/**
 * Faixa de peso aceita numa pesagem. A faixa da categoria gravada no animal bloqueava pesagem
 * legítima (garrote terminando a 490 kg, novilha de 430, bezerro desmamado de 310) porque a
 * categoria só muda quando alguém edita o animal. Com o peso anterior conhecido, a faixa se
 * alarga em torno dele (a variação extrema já pede confirmação em outra regra); sem ele, vale a
 * da categoria. Erro de digitação (49 em vez de 490, 4900) continua barrado.
 */
export const limitesDePesagem = (
  categoria?: string | null,
  pesoAnterior?: number | null,
  especieId?: string | null
): { min: number; max: number } => {
  const base = getWeightLimits(categoria, especieId);
  const prev = Number(pesoAnterior);
  if (!Number.isFinite(prev) || prev <= 0) {
    return base;
  }
  return {
    min: Math.min(base.min, Math.floor(prev * 0.5)),
    max: Math.max(base.max, Math.ceil(prev * 1.3)),
  };
};

// ── Arrobas produzidas (ganho em @ de carcaça) ──────────────────────────────

/**
 * Diferença (pontos percentuais) entre o rendimento de carcaça do animal que ENTRA e o do que
 * SAI terminado. O boi magro que entra no cocho rende menos que o gordo que sai (menos gordura e
 * músculo). Valor de referência de mercado; sem dado de carcaça de entrada, é a premissa usada.
 */
export const DIFERENCA_RENDIMENTO_ENTRADA_PP = 4;

/**
 * Arrobas de carcaça produzidas por animal: (PF × RC_saída − PI × RC_entrada) ÷ 15.
 * Aplicar o rendimento médio sobre o ganho de peso vivo (ΔP × RC) subestimava a produção em cerca
 * de um quarto (o ganho no cocho rende bem mais que a média do animal) e inflava o custo da @.
 */
export const arrobasProduzidasPorAnimal = (
  pesoEntradaKg: number,
  pesoSaidaKg: number,
  rendimentoSaidaPct: number,
  rendimentoEntradaPct?: number
): number => {
  if (!(pesoEntradaKg > 0) || !(pesoSaidaKg > 0) || !(rendimentoSaidaPct > 0)) {
    return 0;
  }
  const rendEntrada =
    rendimentoEntradaPct && rendimentoEntradaPct > 0
      ? rendimentoEntradaPct
      : Math.max(rendimentoSaidaPct - DIFERENCA_RENDIMENTO_ENTRADA_PP, 30);
  const carcacaSaida = pesoSaidaKg * (rendimentoSaidaPct / 100);
  const carcacaEntrada = pesoEntradaKg * (rendEntrada / 100);
  return (carcacaSaida - carcacaEntrada) / ARROBA_CARCACA_KG;
};

// ── Peso ajustado à desmama (padrão de melhoramento: 205 dias) ──────────────

/** Idade de referência (dias) e janela em que uma pesagem ainda serve de "peso à desmama". */
export const IDADE_AJUSTE_DESMAMA_DIAS = 205;
export const JANELA_DESMAMA_DIAS = { min: 120, max: 300 } as const;
/** Peso ao nascer assumido (kg) quando não há registro confiável. */
export const PESO_NASCER_PADRAO_KG = 30;

/**
 * Peso ajustado aos 205 dias: ((Pdesmama − Pnascer) ÷ idade) × 205 + Pnascer.
 * É o que permite comparar bezerros pesados em idades diferentes (e a base do ranking de
 * matrizes e touros). Outra espécie usa a idade, a janela e o peso ao nascer dela. Devolve null fora da janela de desmama ou com dados inválidos.
 */
export const pesoAjustado205 = (
  pesoNoDiaKg: number,
  idadeDias: number,
  pesoNascerKg?: number | null,
  especieId?: string | null
): number | null => {
  const regra = usaMetasDoGado(especieId) ? null : regrasDoAnimal(especieId);
  const janela = regra
    ? { min: regra.desmamaMinDias, max: regra.desmamaMaxDias }
    : JANELA_DESMAMA_DIAS;
  if (!(pesoNoDiaKg > 0) || !(idadeDias >= janela.min) || idadeDias > janela.max) {
    return null;
  }
  const nascer =
    Number(pesoNascerKg) > 0 && Number(pesoNascerKg) < pesoNoDiaKg
      ? Number(pesoNascerKg)
      : (regra?.pesoNascerPresumidoKg ?? PESO_NASCER_PADRAO_KG);
  if (nascer >= pesoNoDiaKg) {
    return null;
  }
  const ajuste = regra?.desmamaAjusteDias ?? IDADE_AJUSTE_DESMAMA_DIAS;
  return ((pesoNoDiaKg - nascer) / idadeDias) * ajuste + nascer;
};

/**
 * Animal que faz sentido chamar de "pronto para abate" (o peso é conferido à parte): fora ficam
 * bezerro(a), reprodutor, matriz prenha e fêmea que não está em engorda ou descarte.
 */
export const elegivelAbate = (a: {
  sexo?: string | null;
  categoria?: string | null;
  finalidade?: string | null;
  situacao_reprodutiva?: string | null;
  especie_id?: string | null;
}): boolean => {
  const categoria = String(a.categoria ?? '');
  const finalidade = String(a.finalidade ?? '');
  const reprodutor = nomeDaCategoria('reprodutor', a.especie_id);
  // Cordeiro e cabrito vão para o abate; carneiro e bode de cobertura não.
  const fora = temControleDeVermes(a.especie_id)
    ? categoria === reprodutor
    : /^bezerr|^touro/i.test(categoria);
  if (fora || /repro|leite|matriz/i.test(finalidade)) {
    return false;
  }
  if (String(a.situacao_reprodutiva ?? '').toUpperCase() === 'PRENHA') {
    return false;
  }
  return !isFemale(a.sexo) || /engorda|descarte/i.test(finalidade);
};
