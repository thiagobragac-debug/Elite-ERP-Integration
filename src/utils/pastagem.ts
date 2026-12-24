/**
 * Regras puras de manejo de pastagem (sem React, sem banco): capacidade por forrageira e estação,
 * calendário de rotação, escala de degradação, situação operacional, custo por ha e KML/polígono.
 */
import {
  CAPACIDADE_SECA_PCT_PADRAO,
  MES_SECA_FIM_PADRAO,
  MES_SECA_INICIO_PADRAO,
  PASTURE_STATUS,
  PRESSAO_ATENCAO_PCT,
  PRESSAO_IDEAL_MIN_PCT,
  PRESSAO_LIMITE_PCT,
  capacidadeTotalUA,
  mesEmSeca,
  normalizePastureStatus,
} from '../constants/livestock';

const MS_DIA = 86_400_000;

/** 'YYYY-MM-DD' (ou ISO) → meia-noite local; null se inválido. */
function diaLocal(value: unknown): Date | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(String(value ?? ''));
  if (!m) {
    return null;
  }
  const d = new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3]));
  return Number.isNaN(d.getTime()) ? null : d;
}

function meiaNoite(d: Date): Date {
  return new Date(d.getFullYear(), d.getMonth(), d.getDate());
}

// ---------------------------------------------------------------------------
// Capacidade por forrageira e estação
// ---------------------------------------------------------------------------

/** Lotação de referência (UA/ha) nas águas por forrageira. Valores de partida — o produtor ajusta no pasto. */
const CAPACIDADE_UA_HA_FORRAGEIRA: Record<string, number> = {
  brachiaria: 1.5,
  braquiaria: 1.5,
  brizantha: 1.5,
  marandu: 1.5,
  humidicola: 1.2,
  decumbens: 1.2,
  mombaca: 3,
  mombaça: 3,
  tanzania: 3,
  tanzânia: 3,
  panicum: 3,
  massai: 2.2,
  tifton: 4,
  cynodon: 4,
  capim_elefante: 4,
  elefante: 4,
  andropogon: 1.2,
};

/** Chaves que são só o gênero: servem de último recurso quando não há espécie/cultivar conhecida. */
const GENEROS_GENERICOS = new Set(['brachiaria', 'braquiaria', 'panicum', 'cynodon']);

/** Fração da capacidade das águas que o pasto sustenta na seca (abr–set no Brasil Central). */
export const FATOR_CAPACIDADE_SECA = CAPACIDADE_SECA_PCT_PADRAO / 100;

type EstacaoPasto = 'aguas' | 'seca';

/** Período e fator de seca configurados em Configurações > Bovinocultura (padrão: abr–set, 60%). */
export interface ParametrosSeca {
  mesSecaInicio?: number;
  mesSecaFim?: number;
  capacidadeSecaPct?: number;
}

/** Seca no período configurado (padrão abril a setembro); fora dele, águas. */
export function estacaoDoAno(hoje: Date = new Date(), seca: ParametrosSeca = {}): EstacaoPasto {
  const mes = hoje.getMonth() + 1;
  return mesEmSeca(
    mes,
    seca.mesSecaInicio ?? MES_SECA_INICIO_PADRAO,
    seca.mesSecaFim ?? MES_SECA_FIM_PADRAO
  )
    ? 'seca'
    : 'aguas';
}

/** Fator (0–1) aplicado à capacidade na seca, a partir do % configurado. */
export function fatorSeca(seca: ParametrosSeca = {}): number {
  return (seca.capacidadeSecaPct ?? CAPACIDADE_SECA_PCT_PADRAO) / 100;
}

function normalizaForrageira(tipo: unknown): string {
  return String(tipo ?? '')
    .toLowerCase()
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .replace(/[^a-z]+/g, '_')
    .replace(/^_|_$/g, '');
}

/** Lotação sugerida (UA/ha) para a forrageira, ou null se não houver referência. */
export function capacidadeSugeridaUaHa(tipoCapim: unknown): number | null {
  const chave = normalizaForrageira(tipoCapim);
  if (!chave) {
    return null;
  }
  if (CAPACIDADE_UA_HA_FORRAGEIRA[chave] !== undefined) {
    return CAPACIDADE_UA_HA_FORRAGEIRA[chave];
  }
  // Espécie/cultivar vence o gênero: 'Brachiaria decumbens' é decumbens (1,2), não o genérico brachiaria.
  const achadas = Object.keys(CAPACIDADE_UA_HA_FORRAGEIRA).filter((k) => chave.includes(k));
  const parcial = achadas.find((k) => !GENEROS_GENERICOS.has(k)) ?? achadas[0];
  return parcial ? CAPACIDADE_UA_HA_FORRAGEIRA[parcial] : null;
}

/** Capacidade total (UA) do pasto na estação informada: nas águas = total; na seca = total × fator. */
export function capacidadeNaEstacaoUA(
  pasto: { area?: unknown; capacidade_ua?: unknown },
  estacao: EstacaoPasto,
  seca: ParametrosSeca = {}
): number {
  const total = capacidadeTotalUA(pasto.area, pasto.capacidade_ua);
  return estacao === 'seca' ? total * fatorSeca(seca) : total;
}

/**
 * PNL-01: capacidade que vale HOJE para um conjunto de pastos (a do cadastro é a das águas). Conta única do Painel e
 * do painel da Bovinocultura: na seca os dois precisam mostrar o mesmo percentual.
 */
export function capacidadeEfetiva(
  capacidadeTotal: unknown,
  seca: ParametrosSeca = {},
  hoje: Date = new Date()
): { capacidade: number; seca: boolean } {
  const total = Number(capacidadeTotal) || 0;
  const naSeca = estacaoDoAno(hoje, seca) === 'seca';
  return { capacidade: naSeca ? total * fatorSeca(seca) : total, seca: naSeca };
}

/** Percentual da capacidade em uso, com o nome da faixa e a cor do cartão. */
export function pressaoDePastejo(ua: number, capacidade: number) {
  const pct = capacidade > 0 ? (ua / capacidade) * 100 : 0;
  const [faixa, cor] =
    pct < PRESSAO_IDEAL_MIN_PCT
      ? ['subutilizado', '#3b82f6']
      : pct <= PRESSAO_ATENCAO_PCT
        ? ['pressão adequada', '#10b981']
        : pct <= PRESSAO_LIMITE_PCT
          ? ['atenção', '#f59e0b']
          : ['sobrelotado', '#ef4444'];
  return { pct, faixa, cor, sobrelotado: pct > PRESSAO_LIMITE_PCT };
}

/** Capacidade (UA) do pasto HOJE: já considera se o mês está na seca configurada. */
export function capacidadeDoMomentoUA(
  pasto: { area?: unknown; capacidade_ua?: unknown },
  seca: ParametrosSeca = {},
  hoje: Date = new Date()
): number {
  return capacidadeNaEstacaoUA(pasto, estacaoDoAno(hoje, seca), seca);
}

// ---------------------------------------------------------------------------
// Calendário de rotação (piquetes)
// ---------------------------------------------------------------------------

interface CalendarioRotacao {
  /** Piquete ocupado hoje (1..N). */
  piqueteAtual: number;
  totalPiquetes: number;
  /** Dias já ocupados no piquete atual (0 no dia da entrada). */
  diaNoPiquete: number;
  /** Dias até a troca para o próximo piquete (1 = última noite no piquete atual). */
  diasParaTroca: number;
  proximaTroca: Date;
  /** Dias de ciclo completo (piquetes × dias de ocupação). */
  cicloDias: number;
  /** Descanso real de cada piquete = (N − 1) × ocupação. */
  descansoPorPiqueteDias: number;
}

/**
 * Calendário de um pasto rotacionado a partir da data de início da rotação (piquete 1 no dia 0).
 * Retorna null se não for rotacionado, faltar dado ou a data de início estiver no futuro.
 */
export function calendarioRotacao(
  pasto: {
    sistema_pastejo?: unknown;
    num_piquetes?: unknown;
    dias_ocupacao?: unknown;
    data_inicio_rotacao?: unknown;
  },
  hoje: Date = new Date()
): CalendarioRotacao | null {
  if (pasto.sistema_pastejo !== 'Rotacionado') {
    return null;
  }
  const n = parseInt(String(pasto.num_piquetes ?? ''), 10);
  const ocup = parseInt(String(pasto.dias_ocupacao ?? ''), 10);
  const inicio = diaLocal(pasto.data_inicio_rotacao);
  if (!(n >= 2) || !(ocup >= 1) || !inicio) {
    return null;
  }
  const hoje0 = meiaNoite(hoje);
  const decorridos = Math.round((hoje0.getTime() - inicio.getTime()) / MS_DIA);
  if (decorridos < 0) {
    return null;
  }
  const cicloDias = n * ocup;
  const noCiclo = decorridos % cicloDias;
  const piqueteAtual = Math.floor(noCiclo / ocup) + 1;
  const diaNoPiquete = noCiclo % ocup;
  const diasParaTroca = ocup - diaNoPiquete;
  return {
    piqueteAtual,
    totalPiquetes: n,
    diaNoPiquete,
    diasParaTroca,
    proximaTroca: new Date(hoje0.getTime() + diasParaTroca * MS_DIA),
    cicloDias,
    descansoPorPiqueteDias: (n - 1) * ocup,
  };
}

// ---------------------------------------------------------------------------
// Altura de manejo e ocupação/descanso medidos (REB-19)
// ---------------------------------------------------------------------------

/** Altura de referência (cm) de entrada e saída do gado por forrageira. Ponto de partida: o produtor ajusta no pasto. */
const ALTURA_MANEJO_CM: Record<string, { entrada: number; saida: number }> = {
  marandu: { entrada: 30, saida: 15 },
  brizantha: { entrada: 30, saida: 15 },
  brachiaria: { entrada: 25, saida: 12 },
  braquiaria: { entrada: 25, saida: 12 },
  decumbens: { entrada: 25, saida: 12 },
  humidicola: { entrada: 20, saida: 10 },
  mombaca: { entrada: 90, saida: 45 },
  tanzania: { entrada: 70, saida: 35 },
  panicum: { entrada: 70, saida: 35 },
  massai: { entrada: 50, saida: 25 },
  tifton: { entrada: 25, saida: 10 },
  cynodon: { entrada: 25, saida: 10 },
  capim_elefante: { entrada: 100, saida: 50 },
  elefante: { entrada: 100, saida: 50 },
};

/** Alturas sugeridas (entrada/saída, cm) para a forrageira, ou null se não houver referência. */
export function alturaManejoSugerida(
  tipoCapim: unknown
): { entrada: number; saida: number } | null {
  const chave = normalizaForrageira(tipoCapim);
  if (!chave) {
    return null;
  }
  if (ALTURA_MANEJO_CM[chave]) {
    return ALTURA_MANEJO_CM[chave];
  }
  const achadas = Object.keys(ALTURA_MANEJO_CM).filter((k) => chave.includes(k));
  const parcial = achadas.find((k) => !GENEROS_GENERICOS.has(k)) ?? achadas[0];
  return parcial ? ALTURA_MANEJO_CM[parcial] : null;
}

type SituacaoOcupacao =
  | 'ocupado' // há animais e existe registro de quando entraram
  | 'descanso' // sem animais e com a data da última saída
  | 'sem_registro'; // sem movimentação registrada: nada a medir

interface OcupacaoReal {
  situacao: SituacaoOcupacao;
  /** Dias de ocupação (ocupado) ou de descanso (descanso). */
  dias: number;
  /** Alvo configurado no pasto (dias_ocupacao_alvo ou dias_descanso_alvo); null se não houver. */
  alvo: number | null;
  /** Ocupado além do alvo. */
  passouDoAlvo: boolean;
  /** Em descanso e já cumpriu o alvo: pode receber o gado. */
  prontoParaEntrar: boolean;
  /** Texto curto para o card, ex.: "Ocupado há 5 dias (alvo 7)". */
  texto: string;
}

function diasTxt(n: number): string {
  return `${n} ${n === 1 ? 'dia' : 'dias'}`;
}

/**
 * Ocupação e descanso MEDIDOS (de vw_pasto_ocupacao: dias_ocupado/dias_descanso vêm das datas reais de entrada e
 * saída dos animais). Sem nenhuma movimentação registrada devolve 'sem_registro' e quem chama pode cair no
 * calendário teórico.
 */
export function ocupacaoReal(p: {
  cabecas?: unknown;
  dias_ocupado?: unknown;
  dias_descanso?: unknown;
  dias_ocupacao_alvo?: unknown;
  dias_descanso_alvo?: unknown;
}): OcupacaoReal {
  const cab = Number(p.cabecas) || 0;
  const ocupado = numeroOuNull(p.dias_ocupado);
  const descanso = numeroOuNull(p.dias_descanso);
  const alvoOcup = numeroOuNull(p.dias_ocupacao_alvo);
  const alvoDesc = numeroOuNull(p.dias_descanso_alvo);
  if (cab > 0 && ocupado !== null) {
    const alvo = alvoOcup && alvoOcup > 0 ? alvoOcup : null;
    return {
      situacao: 'ocupado',
      dias: ocupado,
      alvo,
      passouDoAlvo: alvo !== null && ocupado > alvo,
      prontoParaEntrar: false,
      texto: `Ocupado há ${diasTxt(ocupado)}${alvo !== null ? ` (alvo ${alvo})` : ''}`,
    };
  }
  if (cab === 0 && descanso !== null) {
    const alvo = alvoDesc && alvoDesc > 0 ? alvoDesc : null;
    const pronto = alvo !== null && descanso >= alvo;
    return {
      situacao: 'descanso',
      dias: descanso,
      alvo,
      passouDoAlvo: false,
      prontoParaEntrar: pronto,
      texto: `Em descanso há ${diasTxt(descanso)}${alvo !== null ? ` (alvo ${alvo})` : ''}${pronto ? ' — pronto para entrar' : ''}`,
    };
  }
  return {
    situacao: 'sem_registro',
    dias: 0,
    alvo: null,
    passouDoAlvo: false,
    prontoParaEntrar: false,
    texto: '',
  };
}

// ---------------------------------------------------------------------------
// Escala de degradação
// ---------------------------------------------------------------------------

export const DEGRADACAO_NIVEIS = [
  { valor: 1, label: 'Sem sinais', cor: '#16a34a' },
  { valor: 2, label: 'Leve', cor: '#ca8a04' },
  { valor: 3, label: 'Moderada', cor: '#ea580c' },
  { valor: 4, label: 'Severa', cor: '#dc2626' },
] as const;

export function degradacaoInfo(
  nivel: unknown
): { valor: number; label: string; cor: string } | null {
  const n = Number(nivel);
  return DEGRADACAO_NIVEIS.find((d) => d.valor === n) ?? null;
}

/** Degradação moderada ou severa pede intervenção (reforma, descanso, adubação). */
export function degradacaoPedeIntervencao(nivel: unknown): boolean {
  return Number(nivel) >= 3;
}

// ---------------------------------------------------------------------------
// Situação operacional derivada (o que o pasto É, independente do status digitado)
// ---------------------------------------------------------------------------

type SituacaoOperacional = 'reforma' | 'degradado' | 'em_uso' | 'descanso' | 'vazio';

export const SITUACAO_LABEL: Record<SituacaoOperacional, string> = {
  reforma: 'Em reforma',
  degradado: 'Degradado',
  em_uso: 'Em uso',
  descanso: 'Em descanso',
  vazio: 'Vago',
};

/**
 * Deriva a situação a partir de fatos: reforma (status), degradação avaliada ≥ 3,
 * animais dentro (em uso) e, sem animais, descanso (rotação/diferimento/descanso declarado) ou vago.
 */
export function situacaoOperacional(pasto: {
  status?: unknown;
  cabecas_alocadas?: unknown;
  nivel_degradacao?: unknown;
  sistema_pastejo?: unknown;
}): SituacaoOperacional {
  const status = normalizePastureStatus(String(pasto.status ?? ''));
  if (status === PASTURE_STATUS.RENOVATION) {
    return 'reforma';
  }
  if (degradacaoPedeIntervencao(pasto.nivel_degradacao) || status === PASTURE_STATUS.DEGRADED) {
    return 'degradado';
  }
  if ((Number(pasto.cabecas_alocadas) || 0) > 0) {
    return 'em_uso';
  }
  if (status === PASTURE_STATUS.RESTING || pasto.sistema_pastejo === 'Diferido') {
    return 'descanso';
  }
  return 'vazio';
}

/** Situação derivada que contradiz o status gravado (ex.: gravado "descanso" mas com gado dentro). */
export function statusInconsistente(
  pasto: Parameters<typeof situacaoOperacional>[0]
): string | null {
  const status = normalizePastureStatus(String(pasto.status ?? ''));
  const situacao = situacaoOperacional(pasto);
  if (status === PASTURE_STATUS.RESTING && situacao === 'em_uso') {
    return 'Marcado como descanso, mas há animais dentro';
  }
  if (status === PASTURE_STATUS.GRAZING && situacao === 'vazio') {
    return 'Marcado como em pastejo, mas está vago';
  }
  return null;
}

// ---------------------------------------------------------------------------
// Custo por hectare / por UA
// ---------------------------------------------------------------------------

interface CustoPasto {
  /** R$/ha/ano de manutenção; null se não informado. */
  manutencaoHaAno: number | null;
  /** R$/ha de formação; null se não informado. */
  formacaoHa: number | null;
  /** R$/ano de manutenção do pasto inteiro; null sem área ou custo. */
  manutencaoAno: number | null;
  /** R$/UA/ano de manutenção sobre a UA alocada; null sem animais. */
  manutencaoUaAno: number | null;
  /** R$ realmente lançados em manejos (estoque + máquina) nos últimos 12 meses; null se nenhum. */
  manutencaoRealizada12m: number | null;
  /** R$/ha dos manejos dos últimos 12 meses; null sem área ou sem manejo. */
  manutencaoRealizadaHa12m: number | null;
}

function numeroOuNull(v: unknown): number | null {
  if (v === null || v === undefined || v === '') {
    return null;
  }
  // parseFloat tolera texto formatado vindo da tela (ex.: '10.00 ha')
  const n = typeof v === 'number' ? v : parseFloat(String(v));
  return Number.isFinite(n) && n >= 0 ? n : null;
}

export function custoDoPasto(pasto: {
  area?: unknown;
  ua_alocada?: unknown;
  custo_formacao_ha?: unknown;
  custo_manutencao_ha_ano?: unknown;
  /** Soma de pasto_manejos.custo_total dos últimos 12 meses (REB-16). */
  manutencao_realizada_12m?: unknown;
}): CustoPasto {
  const area = numeroOuNull(pasto.area);
  const manHa = numeroOuNull(pasto.custo_manutencao_ha_ano);
  const ua = numeroOuNull(pasto.ua_alocada);
  const realizada = numeroOuNull(pasto.manutencao_realizada_12m);
  const manutencaoAno = area && area > 0 && manHa !== null ? area * manHa : null;
  return {
    manutencaoHaAno: manHa,
    formacaoHa: numeroOuNull(pasto.custo_formacao_ha),
    manutencaoAno,
    manutencaoUaAno: manutencaoAno !== null && ua && ua > 0 ? manutencaoAno / ua : null,
    manutencaoRealizada12m: realizada !== null && realizada > 0 ? realizada : null,
    manutencaoRealizadaHa12m:
      realizada !== null && realizada > 0 && area && area > 0 ? realizada / area : null,
  };
}

// ---------------------------------------------------------------------------
// KML / polígono
// ---------------------------------------------------------------------------

type PontoLatLng = [number, number];

/**
 * Extrai o primeiro polígono de um KML (`<coordinates>` com "lng,lat[,alt]" separados por espaço).
 * Remove o ponto de fechamento repetido. Retorna null se houver menos de 3 pontos válidos.
 */
export function parseKmlPoligono(kml: string): PontoLatLng[] | null {
  const bloco = /<coordinates[^>]*>([\s\S]*?)<\/coordinates>/i.exec(kml ?? '');
  if (!bloco) {
    return null;
  }
  const pontos: PontoLatLng[] = [];
  for (const trio of bloco[1].trim().split(/\s+/)) {
    const [lngS, latS] = trio.split(',');
    const lng = Number(lngS);
    const lat = Number(latS);
    if (
      lngS === undefined ||
      latS === undefined ||
      !Number.isFinite(lat) ||
      !Number.isFinite(lng) ||
      Math.abs(lat) > 90 ||
      Math.abs(lng) > 180
    ) {
      return null;
    }
    pontos.push([lat, lng]);
  }
  if (pontos.length > 1) {
    const [a, b] = [pontos[0], pontos[pontos.length - 1]];
    if (a[0] === b[0] && a[1] === b[1]) {
      pontos.pop();
    }
  }
  return pontos.length >= 3 ? pontos : null;
}

/** Área em hectares (projeção equiretangular local — erro desprezível para áreas de fazenda). */
export function areaHectares(pontos: PontoLatLng[]): number {
  if (pontos.length < 3) {
    return 0;
  }
  const lat0 = pontos.reduce((s, p) => s + p[0], 0) / pontos.length;
  const R = 6_371_008.8;
  const kx = (Math.PI / 180) * R * Math.cos((lat0 * Math.PI) / 180);
  const ky = (Math.PI / 180) * R;
  let soma = 0;
  for (let i = 0; i < pontos.length; i++) {
    const [lat1, lng1] = pontos[i];
    const [lat2, lng2] = pontos[(i + 1) % pontos.length];
    soma += lng1 * kx * (lat2 * ky) - lng2 * kx * (lat1 * ky);
  }
  return Math.abs(soma) / 2 / 10_000;
}

/** Centro do polígono (média dos vértices) no formato "lat, lng" usado no campo Coordenadas. */
export function centroideTexto(pontos: PontoLatLng[]): string {
  const lat = pontos.reduce((s, p) => s + p[0], 0) / pontos.length;
  const lng = pontos.reduce((s, p) => s + p[1], 0) / pontos.length;
  return `${lat.toFixed(6)}, ${lng.toFixed(6)}`;
}

// ---------------------------------------------------------------------------
// PCT-19b: assistente de piquetes. Rotação: cada piquete fica ocupado D dias e descansa (N − 1) × D dias,
// então para um descanso desejado R e ocupação D precisam de N = ⌈R / D⌉ + 1 piquetes.
// ---------------------------------------------------------------------------
interface SugestaoPiquetes {
  piquetes: number;
  areaPorPiqueteHa: number | null;
  descansoReal: number;
  cabecasPorPiquete?: number;
}

export function sugerirPiquetes(p: {
  areaHa?: unknown;
  diasOcupacao?: unknown;
  diasDescanso?: unknown;
}): SugestaoPiquetes | null {
  const ocup = numeroOuNull(p.diasOcupacao);
  const desc = numeroOuNull(p.diasDescanso);
  if (!ocup || ocup <= 0 || !desc || desc <= 0) {
    return null;
  }
  const n = Math.ceil(desc / ocup) + 1;
  const area = numeroOuNull(p.areaHa);
  return {
    piquetes: n,
    areaPorPiqueteHa: area && area > 0 ? Math.round((area / n) * 100) / 100 : null,
    descansoReal: (n - 1) * ocup,
  };
}
