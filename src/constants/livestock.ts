/**
 * livestock.ts
 * Constantes centralizadas do módulo de bovinocultura.
 * Todos os componentes que precisam de listas de status, forrageiras,
 * tipos de solo etc. devem importar DAQUI — nunca redefinir localmente.
 */
import { AJUSTE_COCHO_PADRAO, type AjusteCocho } from '../utils/cocho';

// ---------------------------------------------------------------------------
// Status do Pasto
// ---------------------------------------------------------------------------

export const PASTURE_STATUS = {
  GRAZING: 'grazing',
  RESTING: 'resting',
  DEGRADED: 'degraded',
  // O CHECK pastos_status_check do banco só aceita resting|grazing|degraded|em_reforma.
  // O valor antigo 'renovation' nunca coube na coluna (gravar falhava).
  RENOVATION: 'em_reforma',
} as const;

export type PastureStatusKey = (typeof PASTURE_STATUS)[keyof typeof PASTURE_STATUS];

export const PASTURE_STATUS_LABEL: Record<PastureStatusKey, string> = {
  grazing: 'Em Pastejo',
  resting: 'Em Descanso',
  degraded: 'Degradado',
  em_reforma: 'Em Reforma',
};

// Aliases usados historicamente (normalizar gradualmente)
export const PASTURE_STATUS_ALIASES: Record<string, PastureStatusKey> = {
  descanso: 'resting',
  degradado: 'degraded',
  reforma: 'em_reforma',
  renovation: 'em_reforma',
  free: 'grazing',
  occupied: 'grazing',
};

/** Resolve qualquer variação de string de status para o enum canônico */
export function normalizePastureStatus(raw: string): PastureStatusKey {
  const lower = (raw ?? '').toLowerCase();
  return (
    (PASTURE_STATUS_ALIASES[lower] as PastureStatusKey) ??
    (Object.values(PASTURE_STATUS).includes(lower as PastureStatusKey)
      ? (lower as PastureStatusKey)
      : 'grazing')
  );
}

// ---------------------------------------------------------------------------
// Forrageiras / Variedades de Capim
// Mantida em sync com PastureFilterModal chips
// ---------------------------------------------------------------------------

export const FORRAGEIRAS: { value: string; label: string; grupo: string }[] = [
  // Brachiaria
  {
    value: 'Brachiaria brizantha',
    label: 'Brachiaria brizantha (Marandu/Piatã)',
    grupo: 'Brachiaria',
  },
  { value: 'Brachiaria decumbens', label: 'Brachiaria decumbens', grupo: 'Brachiaria' },
  { value: 'Brachiaria ruziziensis', label: 'Brachiaria ruziziensis', grupo: 'Brachiaria' },
  // Panicum
  { value: 'Mombaça', label: 'Mombaça (Panicum maximum)', grupo: 'Panicum' },
  { value: 'Tanzânia', label: 'Tanzânia (Panicum maximum)', grupo: 'Panicum' },
  { value: 'Zuri', label: 'Zuri (Panicum maximum)', grupo: 'Panicum' },
  { value: 'Quênia', label: 'Quênia (Megathyrsus maximus)', grupo: 'Panicum' },
  // Cynodon
  { value: 'Tifton 85', label: 'Tifton 85 (Cynodon sp.)', grupo: 'Cynodon' },
  { value: 'Estrela', label: 'Estrela (Cynodon nlemfuensis)', grupo: 'Cynodon' },
  { value: 'Bermuda', label: 'Bermuda (Cynodon dactylon)', grupo: 'Cynodon' },
  // Andropogon
  { value: 'Andropogon gayanus', label: 'Andropogon (Colonião)', grupo: 'Andropogon' },
  // Outros
  {
    value: 'Napier / Elefante',
    label: 'Napier / Elefante (Pennisetum purpureum)',
    grupo: 'Outros',
  },
  { value: 'Sorgo Forrageiro', label: 'Sorgo Forrageiro', grupo: 'Outros' },
  { value: 'Cana-de-açúcar', label: 'Cana-de-açúcar (corte)', grupo: 'Outros' },
  { value: 'Milheto', label: 'Milheto (Pennisetum americanum)', grupo: 'Outros' },
];

/** Opções simples para SearchableSelect */
export const FORRAGEIRAS_OPTIONS = FORRAGEIRAS.map((f) => ({
  value: f.value,
  label: f.label,
}));

/** Lista de nomes apenas — usada nos chips do FilterModal */
export const FORRAGEIRAS_NOMES = FORRAGEIRAS.map((f) => f.value);

// ---------------------------------------------------------------------------
// Sistemas de Pastejo
// ---------------------------------------------------------------------------

export const SISTEMAS_PASTEJO = [
  { value: 'Contínuo', label: 'Contínuo' },
  { value: 'Rotacionado', label: 'Rotacionado' },
  { value: 'Diferido', label: 'Diferido' },
  { value: 'Semiextensivo', label: 'Semiextensivo' },
];

// ---------------------------------------------------------------------------
// Topografia
// ---------------------------------------------------------------------------

export const TOPOGRAFIA_OPTIONS = [
  { value: 'Plano', label: 'Plano (< 3% de declive)' },
  { value: 'Levemente Ondulado', label: 'Levemente Ondulado (3–8%)' },
  { value: 'Ondulado', label: 'Ondulado (8–20%)' },
  { value: 'Fortemente Ondulado', label: 'Fortemente Ondulado (20–45%)' },
  { value: 'Montanhoso', label: 'Montanhoso (> 45%)' },
];

// ---------------------------------------------------------------------------
// Tipo de Solo
// ---------------------------------------------------------------------------

export const TIPO_SOLO_OPTIONS = [
  { value: 'Latossolo', label: 'Latossolo (Oxissol)' },
  { value: 'Argiloso', label: 'Argiloso' },
  { value: 'Arenoso', label: 'Arenoso' },
  { value: 'Misto', label: 'Misto (Argilo-Arenoso)' },
  { value: 'Neossolo', label: 'Neossolo Flúvico' },
];

// ---------------------------------------------------------------------------
// Recursos Hídricos
// ---------------------------------------------------------------------------

export const AGUA_OPTIONS = [
  { value: 'Natural (Rios/Nascentes)', label: 'Natural — Rios / Nascentes' },
  { value: 'Bebedouro Australiano', label: 'Bebedouro Australiano' },
  { value: 'Represa', label: 'Represa / Açude' },
  { value: 'Poço Artesiano', label: 'Poço Artesiano' },
  { value: 'Sem Acesso', label: 'Sem Acesso a Água' },
];

// ---------------------------------------------------------------------------
// Estado da Cerca
// ---------------------------------------------------------------------------

export const ESTADO_CERCA_OPTIONS = [
  { value: 'Bom', label: 'Bom — Sem reparos' },
  { value: 'Regular', label: 'Regular — Manutenção preventiva' },
  { value: 'Necessita Reparo', label: 'Necessita Reparo' },
  { value: 'Ruim', label: 'Ruim — Risco de fuga' },
];

// ---------------------------------------------------------------------------
// Sombreamento
// ---------------------------------------------------------------------------

export const SOMBREAMENTO_OPTIONS = [
  { value: 'Natural (Árvores)', label: 'Natural — Árvores' },
  { value: 'Artificial (Coberturas)', label: 'Artificial — Coberturas' },
  { value: 'Misto', label: 'Misto (Natural + Artificial)' },
  { value: 'Inexistente', label: 'Inexistente' },
];

// ---------------------------------------------------------------------------
// Plantas Daninhas / Invasoras
// ---------------------------------------------------------------------------

export const PLANTAS_DANINHAS_OPTIONS = [
  { value: 'Livre', label: 'Livre de invasoras' },
  { value: 'Baixa Infestação', label: 'Baixa Infestação (< 10%)' },
  { value: 'Média Infestação', label: 'Média Infestação (10–30%)' },
  { value: 'Alta Infestação', label: 'Alta Infestação (> 30%)' },
];

// ---------------------------------------------------------------------------
// Período de Carência Química (dias após fertilização)
// ---------------------------------------------------------------------------

// REB-33: adubo químico comum não tem carência de 30 dias (isso é de bula de defensivo): padrão 3 dias,
// configurável em Configurações > Rebanho; a carência de produto (bula) vai em carencia_ate.
export const CARENCIA_QUIMICA_DIAS = 3;
export const CARENCIA_ATENCAO_DIAS = 90; // dias para alerta de re-adubação
/** Limite de segurança para a carência informada de um produto (bula). */
export const CARENCIA_PRODUTO_MAX_DIAS = 365;

const MS_DIA = 86_400_000;

/** 'YYYY-MM-DD' (ou ISO) → meia-noite LOCAL daquele dia (evita o desvio de fuso do `new Date('YYYY-MM-DD')`). */
function diaLocal(value: unknown): Date | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(String(value ?? ''));
  if (!m) {
    return null;
  }
  return new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3]));
}

/** Dias inteiros desde uma data (YYYY-MM-DD, fuso local); null se a data for inválida. */
export function diasDesdeData(value: unknown, hoje: Date = new Date()): number | null {
  const d = diaLocal(value);
  if (!d) {
    return null;
  }
  const hoje0 = new Date(hoje.getFullYear(), hoje.getMonth(), hoje.getDate());
  return Math.round((hoje0.getTime() - d.getTime()) / MS_DIA);
}

export interface CarenciaPasto {
  ativa: boolean;
  /** Dias que faltam para a liberação (0 quando não há carência). */
  diasRestantes: number;
  /** Data (local) em que a carência termina; null sem carência registrada. */
  ate: Date | null;
  /** 'adubação' | 'produto (herbicida/defensivo)' — o que mantém a carência. */
  origem: string;
}

/**
 * Carência de um pasto — fonte única para card, Associar, Remanejar e servidor.
 * Vale a que termina por último entre: (1) última adubação + diasAdubacao (padrão 3) e
 * (2) `carencia_ate`, informada no Manejo conforme a bula do produto.
 */
export function carenciaDoPasto(
  pasto:
    | {
        data_ultima_fertilizacao?: unknown;
        carencia_ate?: unknown;
        adubacao_carencia_dias?: unknown;
      }
    | null
    | undefined,
  hoje: Date = new Date(),
  diasAdubacao: number = CARENCIA_QUIMICA_DIAS
): CarenciaPasto {
  const hoje0 = new Date(hoje.getFullYear(), hoje.getMonth(), hoje.getDate());
  const candidatas: { ate: Date; origem: string }[] = [];

  const fert = diaLocal(pasto?.data_ultima_fertilizacao);
  // Prazo informado na última adubação (0 a 180) vale no lugar do padrão da empresa.
  const diasDoManejo = Number(pasto?.adubacao_carencia_dias);
  const dias =
    pasto?.adubacao_carencia_dias != null && Number.isFinite(diasDoManejo)
      ? diasDoManejo
      : diasAdubacao;
  if (fert) {
    candidatas.push({
      ate: new Date(fert.getTime() + dias * MS_DIA),
      origem: 'adubação',
    });
  }
  const prod = diaLocal(pasto?.carencia_ate);
  if (prod) {
    candidatas.push({ ate: prod, origem: 'produto (herbicida/defensivo)' });
  }
  if (candidatas.length === 0) {
    return { ativa: false, diasRestantes: 0, ate: null, origem: '' };
  }

  const maior = candidatas.reduce((a, b) => (b.ate.getTime() > a.ate.getTime() ? b : a));
  const diasRestantes = Math.round((maior.ate.getTime() - hoje0.getTime()) / MS_DIA);
  return {
    ativa: diasRestantes > 0,
    diasRestantes: Math.max(0, diasRestantes),
    ate: maior.ate,
    origem: maior.origem,
  };
}

// ---------------------------------------------------------------------------
// Pressão de pastejo (ocupação = UA alocada ÷ capacidade total) — faixas únicas
// ---------------------------------------------------------------------------
export const PRESSAO_IDEAL_MIN_PCT = 50;
export const PRESSAO_ATENCAO_PCT = 80;
export const PRESSAO_LIMITE_PCT = 100;

export type PressaoNivel = 'subutilizada' | 'ideal' | 'atencao' | 'superlotada';

export function pressaoNivel(pct: number): { nivel: PressaoNivel; label: string } {
  if (pct > PRESSAO_LIMITE_PCT) {
    return { nivel: 'superlotada', label: 'Superlotação!' };
  }
  if (pct > PRESSAO_ATENCAO_PCT) {
    return { nivel: 'atencao', label: 'Pressão Alta' };
  }
  if (pct >= PRESSAO_IDEAL_MIN_PCT) {
    return { nivel: 'ideal', label: 'Pressão Ideal' };
  }
  return { nivel: 'subutilizada', label: 'Subutilizada' };
}

// ---------------------------------------------------------------------------
// Status do Animal (normalizados — evitar strings triplicadas no código)
// ---------------------------------------------------------------------------

/** Array para .in('status', ANIMAL_STATUS_ATIVO) — cobre variações históricas */
export const ANIMAL_STATUS_ATIVO = ['ATIVO', 'Ativo', 'ativo'] as const;

/** O que a tela mostra quando o animal não tem raça informada. Nunca inventar uma raça no lugar. */
export const SEM_RACA = 'Sem raça';

// ---------------------------------------------------------------------------
// Constantes zootécnicas — fonte única (não redefinir nos componentes)
// ---------------------------------------------------------------------------

/** 1 arroba = 15 kg de CARCAÇA (unidade oficial do mercado de boi gordo). */
export const KG_POR_ARROBA = 15;

/** Rendimento de carcaça padrão (%) p/ converter peso vivo em carcaça. Zebuíno terminado: 50–54%. */
export const RENDIMENTO_CARCACA_PADRAO = 52;

/** 1 UA (Unidade Animal) = 450 kg de peso vivo. */
export const UA_KG = 450;

/** UA de um animal pelo peso vivo; sem peso, pela categoria (mesmos valores do servidor) ou 1 UA. */
export function uaFromPeso(peso: unknown, categoria?: string | null): number {
  const p = typeof peso === 'number' ? peso : parseFloat(String(peso ?? ''));
  if (Number.isFinite(p) && p > 0) {
    return p / UA_KG;
  }
  const c = (categoria || '').toLowerCase();
  if (c.startsWith('bezerr')) {
    return 0.3;
  }
  if (c.startsWith('garrote') || c.startsWith('novilh')) {
    return 0.6;
  }
  return c.startsWith('touro') ? 1.25 : 1;
}

/** Capacidade de suporte total do pasto (UA) = área × UA/ha (padrão se não informado). */
export function capacidadeTotalUA(area: unknown, capacidadeUaHa: unknown): number {
  const a = parseFloat(String(area ?? ''));
  const c = parseFloat(String(capacidadeUaHa ?? ''));
  if (!Number.isFinite(a) || a <= 0) {
    return 0;
  }
  return a * (Number.isFinite(c) && c > 0 ? c : CAPACIDADE_UA_HA_PADRAO);
}

/**
 * Capacidade de suporte assumida (UA/ha) quando o pasto não tem valor
 * informado. 1,0 é conservador e próximo da média nacional; o valor 2,5
 * usado antes só é atingível com pasto bem adubado/rotacionado na águas.
 */
export const CAPACIDADE_UA_HA_PADRAO = 1.0;

/** Texto pt-BR do padrão de capacidade (ex.: "1,0") para avisos na tela. */
export const CAPACIDADE_UA_HA_PADRAO_TXT = CAPACIDADE_UA_HA_PADRAO.toLocaleString('pt-BR', {
  minimumFractionDigits: 1,
});

/** Gestação média bovina: 283 d (taurinos) a ~290 d (zebuínos). */
export const GESTACAO_DIAS_PADRAO = 285;

// ---------------------------------------------------------------------------
// Parâmetros zootécnicos configuráveis (Configurações > Rebanho)
// Guardados em fazendas.configuracoes.pecuaria; valores ausentes/inválidos
// caem nestes padrões.
// ---------------------------------------------------------------------------

/** Quebra de peso (jejum + transporte) padrão entre a balança da fazenda e a entrega, em %. */
export const QUEBRA_EMBARQUE_PADRAO = 3;

/** Faixas de conversão alimentar (kg MS / kg ganho). Ajustáveis ao padrão da fazenda. */
export const CA_LIMITES_PADRAO = { excelente: 6, adequado: 7.5, alto: 9 } as const;

export type CaLimites = { excelente: number; adequado: number; alto: number };

/**
 * Gestação média por raça (dias) — valores de REFERÊNCIA da literatura,
 * editáveis em Configurações > Rebanho. Zebuínos gestam mais que taurinos.
 */
export const RACAS_GESTACAO: { raca: string; dias: number; grupo: string }[] = [
  { raca: 'Nelore', dias: 290, grupo: 'Zebuíno' },
  { raca: 'Gir', dias: 289, grupo: 'Zebuíno' },
  { raca: 'Guzerá', dias: 289, grupo: 'Zebuíno' },
  { raca: 'Brahman', dias: 292, grupo: 'Zebuíno' },
  { raca: 'Tabapuã', dias: 289, grupo: 'Zebuíno' },
  { raca: 'Indubrasil', dias: 290, grupo: 'Zebuíno' },
  { raca: 'Sindi', dias: 288, grupo: 'Zebuíno' },
  { raca: 'Angus', dias: 283, grupo: 'Taurino de corte' },
  { raca: 'Hereford', dias: 285, grupo: 'Taurino de corte' },
  { raca: 'Charolês', dias: 287, grupo: 'Taurino de corte' },
  { raca: 'Limousin', dias: 289, grupo: 'Taurino de corte' },
  { raca: 'Simental', dias: 287, grupo: 'Taurino de corte' },
  { raca: 'Senepol', dias: 285, grupo: 'Taurino de corte' },
  { raca: 'Brangus', dias: 287, grupo: 'Composto' },
  { raca: 'Braford', dias: 288, grupo: 'Composto' },
  { raca: 'Santa Gertrudis', dias: 289, grupo: 'Composto' },
  { raca: 'Cruzado (corte)', dias: 286, grupo: 'Composto' },
  { raca: 'Girolando', dias: 281, grupo: 'Leiteiro' },
  { raca: 'Holandês', dias: 279, grupo: 'Leiteiro' },
  { raca: 'Jersey', dias: 279, grupo: 'Leiteiro' },
  { raca: 'Pardo-Suíço', dias: 284, grupo: 'Leiteiro' },
];

/** Categoria de estoque do sêmen: o produto guarda a raça do touro doador (produtos.raca_semen). */
export const CATEGORIAS_SEMEN = /s[eê]men(?!t)/i;

const semAcento = (s: string) => s.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().trim();

/** Dias de gestação para a raça: valor editado pela fazenda > referência da raça > padrão geral. */
export function diasGestacaoPorRaca(
  raca?: string | null,
  overrides?: Record<string, number | string> | null
): number {
  if (raca) {
    const alvo = semAcento(raca);
    if (overrides) {
      for (const [k, v] of Object.entries(overrides)) {
        const n = Number(v);
        if (semAcento(k) === alvo && n >= 250 && n <= 320) {
          return n;
        }
      }
    }
    const ref = RACAS_GESTACAO.find((r) => semAcento(r.raca) === alvo);
    if (ref) {
      return ref.dias;
    }
  }
  return GESTACAO_DIAS_PADRAO;
}

export interface ParametrosPecuaria {
  rendimentoCarcacaPct: number;
  quebraEmbarquePct: number;
  caLimites: CaLimites;
  gestacaoPorRaca: Record<string, number | string>;
  /** Limites da classificação automática de categoria (Configurações > Rebanho). */
  pesoBoiGordo: number;
  pesoVaca: number;
  idadeVaca: number;
  /** Período de seca (meses 1–12, inclusive; pode virar o ano, ex.: 11 a 2). */
  mesSecaInicio: number;
  mesSecaFim: number;
  /** % da capacidade das águas que o pasto sustenta na seca. */
  capacidadeSecaPct: number;
  /** Dias de carência após adubar (o servidor lê o mesmo valor em fn_carencia_adubacao_dias). */
  carenciaAdubacaoDias: number;
  /** Quanto o próximo trato sobe ou desce conforme a nota do cocho. */
  ajusteCocho: AjusteCocho;
  /** Fêmeas por touro na monta natural acima das quais a estação de monta avisa. */
  relacaoTouroVaca: number;
  /** Janela do GMD em dias (o servidor lê o mesmo valor em fn_gmd_animais). */
  gmdJanelaDias: number;
  /** Intervalo mínimo entre duas pesagens para o GMD valer, em dias. */
  gmdIntervaloMinimoDias: number;
  /** PCT-31 (REB-34): quebra de jejum (%) para comparar peso cheio com peso em jejum no GMD. */
  quebraJejumPct: number;
  /** Período de espera pós-parto (dias): o servidor lê o mesmo valor em fn_matrizes_inaptas_cobertura. */
  diasMinimosPosParto: number;
  /** Idade mínima (meses) para cobertura; a monta natural só avisa (REP-18). */
  idadeMinimaCoberturaMeses: number;
  /** Peso mínimo (kg) para cobertura; 0 = não exige. */
  pesoMinimoCoberturaKg: number;
  /**
   * Venda de animal vivo em carência de abate (D-05): false = avisar, pedir confirmação e registrar (padrão);
   * true = bloquear. O abate é sempre bloqueado. O servidor lê o mesmo valor (vendaVivaCarenciaBloqueia 0/1).
   */
  vendaVivaCarenciaBloqueia: boolean;
  /** REP-13: limites dos alertas de manejo (o servidor lê os mesmos em reproducao_painel). */
  diasAlertaPartoProximo: number;
  diasAlertaDiagnosticoPendente: number;
  diasAlertaVaziaSemCobertura: number;
  diasAlertaPosPartoSemCobertura: number;
  /** REP-13: dias mínimos desde a cobertura para um toque prenha, por método (o servidor recusa antes disso). */
  diasMinDiagnosticoUltrassom: number;
  diasMinDiagnosticoPalpacao: number;
  /** CONF-05: dias de adaptação do confinamento e % do ciclo a partir do qual o lote está em terminação. */
  diasAdaptacao: number;
  pctTerminacao: number;
}

export const GMD_JANELA_DIAS_PADRAO = 120;

/** Peso cheio x peso em jejum difere 4–6% (REB-34): padrão 4%. */
export const QUEBRA_JEJUM_PCT_PADRAO = 4;

/** Mesmo padrão do servidor (fn_pecuaria_parametro 'diasMinimosPosParto'). */
export const DIAS_MINIMOS_POS_PARTO_PADRAO = 30;

/** Touro adulto a campo cobre bem 25 a 30 fêmeas; acima disso a chance de falha aumenta. */
export const RELACAO_TOURO_VACA_PADRAO = 30;

/** Seca no Brasil Central: abril a setembro; o pasto sustenta ~60% da capacidade das águas. */
export const MES_SECA_INICIO_PADRAO = 4;
export const MES_SECA_FIM_PADRAO = 9;
export const CAPACIDADE_SECA_PCT_PADRAO = 60;

/** O mês (1–12) cai no período de seca? Aceita período que vira o ano (início > fim). */
export function mesEmSeca(mes: number, inicio: number, fim: number): boolean {
  return inicio <= fim ? mes >= inicio && mes <= fim : mes >= inicio || mes <= fim;
}

const numEntre = (v: unknown, min: number, max: number, padrao: number) => {
  const n = Number(v);
  return Number.isFinite(n) && n >= min && n <= max ? n : padrao;
};

/** Mescla o JSON salvo em configuracoes.pecuaria com os padrões, descartando valores inválidos. */
export function resolverParametrosPecuaria(raw?: Record<string, any> | null): ParametrosPecuaria {
  const c = raw || {};
  const excelente = numEntre(c.caExcelenteAte, 2, 20, CA_LIMITES_PADRAO.excelente);
  const adequado = numEntre(c.caAdequadoAte, 2, 20, CA_LIMITES_PADRAO.adequado);
  const alto = numEntre(c.caAltoAte, 2, 25, CA_LIMITES_PADRAO.alto);
  const faixasOk = excelente < adequado && adequado < alto;
  return {
    rendimentoCarcacaPct: numEntre(c.rendimentoCarcaca, 40, 65, RENDIMENTO_CARCACA_PADRAO),
    quebraEmbarquePct: numEntre(c.quebraEmbarquePct, 0, 10, QUEBRA_EMBARQUE_PADRAO),
    caLimites: faixasOk ? { excelente, adequado, alto } : { ...CA_LIMITES_PADRAO },
    gestacaoPorRaca: (c.gestacaoPorRaca && typeof c.gestacaoPorRaca === 'object'
      ? c.gestacaoPorRaca
      : {}) as Record<string, number | string>,
    pesoBoiGordo: numEntre(c.pesoBoiGordo, 200, 1500, 500),
    pesoVaca: numEntre(c.pesoVaca, 200, 1200, 450),
    idadeVaca: numEntre(c.idadeVaca, 6, 120, 36),
    mesSecaInicio: Math.round(numEntre(c.mesSecaInicio, 1, 12, MES_SECA_INICIO_PADRAO)),
    mesSecaFim: Math.round(numEntre(c.mesSecaFim, 1, 12, MES_SECA_FIM_PADRAO)),
    capacidadeSecaPct: numEntre(c.capacidadeSecaPct, 20, 100, CAPACIDADE_SECA_PCT_PADRAO),
    carenciaAdubacaoDias: Math.round(
      numEntre(c.carenciaAdubacaoDias, 0, 180, CARENCIA_QUIMICA_DIAS)
    ),
    ajusteCocho: {
      aumentoPct: numEntre(c.cochoAumentoPct, 0, 20, AJUSTE_COCHO_PADRAO.aumentoPct),
      reducaoLevePct: numEntre(c.cochoReducaoLevePct, 0, 20, AJUSTE_COCHO_PADRAO.reducaoLevePct),
      reducaoAltaPct: numEntre(c.cochoReducaoAltaPct, 0, 30, AJUSTE_COCHO_PADRAO.reducaoAltaPct),
    },
    relacaoTouroVaca: numEntre(c.relacaoTouroVaca, 5, 100, RELACAO_TOURO_VACA_PADRAO),
    gmdJanelaDias: Math.round(numEntre(c.gmdJanelaDias, 30, 365, GMD_JANELA_DIAS_PADRAO)),
    gmdIntervaloMinimoDias: Math.round(numEntre(c.gmdIntervaloMinimoDias, 1, 60, 21)),
    quebraJejumPct: numEntre(c.quebraJejumPct, 0, 15, QUEBRA_JEJUM_PCT_PADRAO),
    diasMinimosPosParto: Math.round(
      numEntre(c.diasMinimosPosParto, 0, 120, DIAS_MINIMOS_POS_PARTO_PADRAO)
    ),
    idadeMinimaCoberturaMeses: Math.round(numEntre(c.idadeMinimaCoberturaMeses, 0, 48, 14)),
    pesoMinimoCoberturaKg: numEntre(c.pesoMinimoCoberturaKg, 0, 700, 0),
    vendaVivaCarenciaBloqueia: Math.round(numEntre(c.vendaVivaCarenciaBloqueia, 0, 1, 0)) === 1,
    diasMinDiagnosticoUltrassom: Math.round(numEntre(c.diasMinDiagnosticoUltrassom, 14, 60, 28)),
    diasMinDiagnosticoPalpacao: Math.round(numEntre(c.diasMinDiagnosticoPalpacao, 30, 90, 45)),
    diasAdaptacao: Math.round(numEntre(c.diasAdaptacao, 7, 30, 15)),
    pctTerminacao: Math.round(numEntre(c.pctTerminacao, 50, 99, 90)),
    diasAlertaPartoProximo: Math.round(numEntre(c.diasAlertaPartoProximo, 1, 60, 15)),
    diasAlertaDiagnosticoPendente: Math.round(
      numEntre(c.diasAlertaDiagnosticoPendente, 15, 90, 30)
    ),
    diasAlertaVaziaSemCobertura: Math.round(numEntre(c.diasAlertaVaziaSemCobertura, 7, 120, 21)),
    diasAlertaPosPartoSemCobertura: Math.round(
      numEntre(c.diasAlertaPosPartoSemCobertura, 15, 180, 60)
    ),
  };
}

/**
 * Converte peso vivo (kg) em arrobas.
 *  - 'viva'    → convenção de mercado "@ viva" = 30 kg de peso vivo (≈ 50% de rendimento)
 *  - 'carcaca' → peso vivo × rendimento ÷ 15 kg (rendimento em %, padrão 52)
 */
export function pesoVivoParaArrobas(
  pesoVivoKg: number,
  base: 'viva' | 'carcaca' = 'carcaca',
  rendimentoCarcacaPct: number = RENDIMENTO_CARCACA_PADRAO
): number {
  if (!Number.isFinite(pesoVivoKg) || pesoVivoKg <= 0) {
    return 0;
  }
  if (base === 'viva') {
    return pesoVivoKg / (KG_POR_ARROBA * 2);
  }
  const rend = rendimentoCarcacaPct > 0 ? rendimentoCarcacaPct : RENDIMENTO_CARCACA_PADRAO;
  return (pesoVivoKg * (rend / 100)) / KG_POR_ARROBA;
}

// ---------------------------------------------------------------------------
// Motivos de Remanejamento de Pasto
// Fonte única de verdade — compartilhada entre PastureRelocateForm e AssignToPastoForm
// ---------------------------------------------------------------------------

export const MOTIVOS_REMANEJAMENTO = [
  'Rotação de Pastejo',
  'Vazio Sanitário (Descanso)',
  'Separação por Categoria',
  'Separação por Sexo',
  'Superlotação',
  'Reagrupamento de Lote',
  'Transferência entre Fazendas',
  'Outro',
] as const;

export type MotivoRemanejamento = (typeof MOTIVOS_REMANEJAMENTO)[number];

/** Situação reprodutiva da fêmea (animais.situacao_reprodutiva, mantida por recalcular_fase_reprodutiva). */
export const SITUACOES_REPRODUTIVAS: Record<string, string> = {
  NAO_EXPOSTA: 'Não exposta',
  EM_PROTOCOLO: 'Em protocolo',
  COBERTA: 'Coberta',
  PRENHA: 'Prenha',
  PARIDA: 'Parida',
  VAZIA: 'Vazia',
  DESCARTE: 'Descarte',
};

/** Nulípara (0 partos), primípara (1) ou multípara (2 ou mais), a partir de animais.numero_partos. */
export function ordemDeParto(numeroPartos?: number | null): 'Nulípara' | 'Primípara' | 'Multípara' {
  const n = Number(numeroPartos ?? 0);
  if (n >= 2) {
    return 'Multípara';
  }
  return n === 1 ? 'Primípara' : 'Nulípara';
}
