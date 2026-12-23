/**
 * Consumo de combustível da frota — UMA regra só (PCT-11 · FRO-02).
 *
 * O consumo só vale de tanque cheio a tanque cheio: cada trecho vai do tanque cheio anterior até
 * este, soma os litros de todos os abastecimentos depois do cheio anterior (parciais incluídos) e
 * divide pela distância entre as duas leituras do medidor.
 *   · máquina de horímetro  → L/h  (litros ÷ horas; maior = pior)
 *   · veículo de hodômetro  → km/L (km ÷ litros; menor = pior)
 * A média da máquina é Σ litros ÷ Σ distância dos trechos, nunca a média das médias.
 *
 * Referência: a meta do cadastro (`consumo_estimado`); sem meta, a mediana dos trechos anteriores
 * (é preciso ter pelo menos 3). O desvio "pior" é classificado pelas faixas da máquina
 * (padrão: até 10% dentro do esperado, até 20% atenção, acima disso consumo alto).
 */
import { usaKm as medidorEmKm } from '../../../utils/manutencaoFrota';

export const FAIXA_ATENCAO_PADRAO = 10;
export const FAIXA_ALTO_PADRAO = 20;
/** Quantos trechos anteriores são necessários para usar a mediana como referência (sem meta). */
export const MIN_TRECHOS_MEDIANA = 3;

export type StatusConsumo = 'NORMAL' | 'ATENCAO' | 'ALTO' | 'BAIXO' | 'SEM_BASE';

export const ROTULO_STATUS_CONSUMO: Record<StatusConsumo, string> = {
  NORMAL: 'Dentro do esperado',
  ATENCAO: 'Atenção',
  ALTO: 'Consumo alto',
  BAIXO: 'Abaixo da meta (econômico)',
  SEM_BASE: 'Sem base para comparar',
};

export interface LancamentoConsumo {
  id?: string | null;
  data: string;
  valor_medidor?: number | string | null;
  litros?: number | string | null;
  tanque_cheio?: boolean | null;
  created_at?: string | null;
  responsavel?: string | null;
}

export interface FaixasConsumo {
  atencao: number;
  alto: number;
}

export interface TrechoConsumo {
  /** id do abastecimento que fechou o trecho (o tanque cheio de chegada) */
  fimId: string | null;
  dataIni: string;
  dataFim: string;
  litros: number;
  distancia: number;
  /** L/h (horímetro) ou km/L (hodômetro) */
  consumo: number;
  responsavel: string | null;
}

export interface TrechoAvaliado extends TrechoConsumo {
  referencia: number | null;
  origemReferencia: 'META' | 'MEDIANA' | null;
  /** % pior que a referência (positivo = gasta mais; negativo = gasta menos) */
  desvio: number | null;
  status: StatusConsumo;
}

export interface MaquinaConsumo {
  consumo_estimado?: number | string | null;
  tipo_medidor?: string | null;
  consumo_alerta_atencao_pct?: number | string | null;
  consumo_alerta_alto_pct?: number | string | null;
}

export interface AnaliseConsumo {
  usaKm: boolean;
  /** 'L/h' ou 'km/L' */
  unidade: string;
  trechos: TrechoAvaliado[];
  litros: number;
  distancia: number;
  /** média ponderada da máquina (null sem trecho fechado) */
  media: number | null;
  meta: number | null;
  referencia: number | null;
  origemReferencia: 'META' | 'MEDIANA' | null;
  desvio: number | null;
  status: StatusConsumo;
  faixas: FaixasConsumo;
}

const num = (v: unknown): number => {
  const n = typeof v === 'number' ? v : parseFloat(String(v ?? '').replace(',', '.'));
  return Number.isFinite(n) ? n : 0;
};

export function unidadeConsumo(usaKm: boolean): string {
  return usaKm ? 'km/L' : 'L/h';
}

export function faixasDaMaquina(maquina?: MaquinaConsumo | null): FaixasConsumo {
  const atencao = num(maquina?.consumo_alerta_atencao_pct);
  const alto = num(maquina?.consumo_alerta_alto_pct);
  const a =
    maquina?.consumo_alerta_atencao_pct != null && atencao >= 0 ? atencao : FAIXA_ATENCAO_PADRAO;
  const b =
    maquina?.consumo_alerta_alto_pct != null && alto >= a ? alto : Math.max(FAIXA_ALTO_PADRAO, a);
  return { atencao: a, alto: b };
}

/** Ordem do servidor: data, leitura do medidor, criação. Lançamento sem leitura vem antes do dia. */
function comparar(a: LancamentoConsumo, b: LancamentoConsumo): number {
  if (a.data !== b.data) {
    return a.data < b.data ? -1 : 1;
  }
  const ma = a.valor_medidor == null || a.valor_medidor === '' ? -Infinity : num(a.valor_medidor);
  const mb = b.valor_medidor == null || b.valor_medidor === '' ? -Infinity : num(b.valor_medidor);
  if (ma !== mb) {
    return ma < mb ? -1 : 1;
  }
  const ca = a.created_at || '';
  const cb = b.created_at || '';
  if (ca === cb) {
    return 0;
  }
  return ca < cb ? -1 : 1;
}

/**
 * Trechos de consumo de UMA máquina (tanque cheio → tanque cheio). Trecho com distância ou litros
 * zero (ou leitura que andou para trás) é descartado, mas o tanque cheio dele vira o novo ponto
 * de partida.
 */
export function trechosDeConsumo(
  lancamentos: LancamentoConsumo[],
  usaKm: boolean
): TrechoConsumo[] {
  const ordenados = [...lancamentos].sort(comparar);
  const trechos: TrechoConsumo[] = [];
  let cheioAnterior: LancamentoConsumo | null = null;
  let litrosDesdeCheio = 0;

  for (const l of ordenados) {
    if (cheioAnterior) {
      litrosDesdeCheio += num(l.litros);
    }
    const temLeitura = l.valor_medidor != null && l.valor_medidor !== '';
    if (l.tanque_cheio && temLeitura) {
      if (cheioAnterior) {
        const distancia = num(l.valor_medidor) - num(cheioAnterior.valor_medidor);
        if (distancia > 0 && litrosDesdeCheio > 0) {
          trechos.push({
            fimId: l.id ?? null,
            dataIni: cheioAnterior.data,
            dataFim: l.data,
            litros: litrosDesdeCheio,
            distancia,
            consumo: usaKm ? distancia / litrosDesdeCheio : litrosDesdeCheio / distancia,
            responsavel: l.responsavel ?? null,
          });
        }
      }
      cheioAnterior = l;
      litrosDesdeCheio = 0;
    }
  }
  return trechos;
}

/** Média da máquina: Σ litros ÷ Σ distância (L/h) ou o inverso (km/L). */
export function consumoMedio(trechos: TrechoConsumo[], usaKm: boolean): number | null {
  const litros = trechos.reduce((s, t) => s + t.litros, 0);
  const distancia = trechos.reduce((s, t) => s + t.distancia, 0);
  if (litros <= 0 || distancia <= 0) {
    return null;
  }
  return usaKm ? distancia / litros : litros / distancia;
}

export function mediana(valores: number[]): number | null {
  if (valores.length === 0) {
    return null;
  }
  const v = [...valores].sort((a, b) => a - b);
  const meio = Math.floor(v.length / 2);
  return v.length % 2 ? v[meio] : (v[meio - 1] + v[meio]) / 2;
}

/** % pior que a referência: L/h acima ou km/L abaixo = positivo. */
export function desvioConsumo(real: number, referencia: number, usaKm: boolean): number {
  const bruto = usaKm ? (referencia - real) / referencia : (real - referencia) / referencia;
  return Math.round(bruto * 10000) / 100;
}

export function classificarConsumo(desvio: number | null, faixas: FaixasConsumo): StatusConsumo {
  if (desvio === null || !Number.isFinite(desvio)) {
    return 'SEM_BASE';
  }
  if (desvio > faixas.alto) {
    return 'ALTO';
  }
  if (desvio > faixas.atencao) {
    return 'ATENCAO';
  }
  if (desvio < -faixas.alto) {
    return 'BAIXO';
  }
  return 'NORMAL';
}

/** Análise completa de uma máquina a partir dos abastecimentos dela. */
export function analisarConsumo(
  lancamentos: LancamentoConsumo[],
  maquina?: MaquinaConsumo | null
): AnaliseConsumo {
  const km = medidorEmKm(maquina?.tipo_medidor);
  const faixas = faixasDaMaquina(maquina);
  const metaCad = num(maquina?.consumo_estimado);
  const meta = metaCad > 0 ? metaCad : null;
  const brutos = trechosDeConsumo(lancamentos, km);

  const trechos: TrechoAvaliado[] = brutos.map((t, i) => {
    let referencia: number | null = null;
    let origem: 'META' | 'MEDIANA' | null = null;
    if (meta !== null) {
      referencia = meta;
      origem = 'META';
    } else if (i >= MIN_TRECHOS_MEDIANA) {
      referencia = mediana(brutos.slice(0, i).map((x) => x.consumo));
      origem = referencia !== null ? 'MEDIANA' : null;
    }
    const desvio = referencia ? desvioConsumo(t.consumo, referencia, km) : null;
    return {
      ...t,
      referencia,
      origemReferencia: origem,
      desvio,
      status: classificarConsumo(desvio, faixas),
    };
  });

  const media = consumoMedio(brutos, km);
  let referencia: number | null = null;
  let origemReferencia: 'META' | 'MEDIANA' | null = null;
  if (meta !== null) {
    referencia = meta;
    origemReferencia = 'META';
  } else if (brutos.length >= MIN_TRECHOS_MEDIANA) {
    referencia = mediana(brutos.map((x) => x.consumo));
    origemReferencia = referencia !== null ? 'MEDIANA' : null;
  }
  const desvio = media !== null && referencia ? desvioConsumo(media, referencia, km) : null;

  return {
    usaKm: km,
    unidade: unidadeConsumo(km),
    trechos,
    litros: brutos.reduce((s, t) => s + t.litros, 0),
    distancia: brutos.reduce((s, t) => s + t.distancia, 0),
    media,
    meta,
    referencia,
    origemReferencia,
    desvio,
    status: classificarConsumo(desvio, faixas),
    faixas,
  };
}

export interface AbastecimentoComMaquina extends LancamentoConsumo {
  maquina_id?: string | null;
  maquinas?: (MaquinaConsumo & { nome?: string | null }) | null;
}

/** Análise de todas as máquinas de uma lista de abastecimentos (chave = maquina_id). */
export function analisarFrota(logs: AbastecimentoComMaquina[]): Map<string, AnaliseConsumo> {
  const porMaquina = new Map<string, AbastecimentoComMaquina[]>();
  for (const l of logs) {
    if (!l.maquina_id) {
      continue;
    }
    const lista = porMaquina.get(l.maquina_id) || [];
    lista.push(l);
    porMaquina.set(l.maquina_id, lista);
  }
  const out = new Map<string, AnaliseConsumo>();
  porMaquina.forEach((lista, id) => {
    out.set(id, analisarConsumo(lista, lista[0]?.maquinas));
  });
  return out;
}

/** Trecho que cada abastecimento FECHOU (id do abastecimento → trecho avaliado). */
export function trechoPorAbastecimento(
  analises: Map<string, AnaliseConsumo>
): Map<string, TrechoAvaliado> {
  const out = new Map<string, TrechoAvaliado>();
  analises.forEach((a) => {
    a.trechos.forEach((t) => {
      if (t.fimId) {
        out.set(t.fimId, t);
      }
    });
  });
  return out;
}

/** Texto curto do trecho para dica de tela: "2,20 km/L (meta 3,00 km/L, +26,7% pior)". */
export function descreverConsumo(
  consumo: number,
  referencia: number | null,
  desvio: number | null,
  unidade: string
): string {
  const f = (v: number, d = 2) =>
    v.toLocaleString('pt-BR', { minimumFractionDigits: d, maximumFractionDigits: d });
  if (referencia === null || desvio === null) {
    return `${f(consumo)} ${unidade}`;
  }
  const lado = desvio > 0 ? 'pior' : 'melhor';
  return `${f(consumo)} ${unidade} (referência ${f(referencia)} ${unidade}, ${f(Math.abs(desvio), 1)}% ${lado})`;
}

/** Classe visual do selo (`status-pill`) de cada situação. */
export function classePillConsumo(status: StatusConsumo): 'active' | 'pending' | 'stopped' {
  if (status === 'NORMAL') {
    return 'active';
  }
  if (status === 'ALTO') {
    return 'stopped';
  }
  return 'pending';
}

export interface PreviaConsumo {
  /** trecho que este abastecimento fecharia (null quando não dá para medir) */
  trecho: TrechoAvaliado | null;
  unidade: string;
  /** por que não dá para medir: não é tanque cheio, falta a leitura ou não há tanque cheio anterior */
  motivo: 'SEM_CHEIO' | 'SEM_LEITURA' | 'SEM_TRECHO' | null;
}

const ID_PREVIA = '__previa__';

/**
 * Prévia do consumo ao lançar um abastecimento: a MESMA regra da tela de Abastecimentos
 * (tanque cheio a tanque cheio, litros dos parciais do intervalo incluídos, referência e faixas
 * da máquina), aplicada ao histórico da máquina mais o lançamento que está sendo digitado.
 */
export function previaConsumo(
  historico: LancamentoConsumo[],
  novo: LancamentoConsumo,
  maquina?: MaquinaConsumo | null
): PreviaConsumo {
  const unidade = unidadeConsumo(medidorEmKm(maquina?.tipo_medidor));
  if (!novo.tanque_cheio) {
    return { trecho: null, unidade, motivo: 'SEM_CHEIO' };
  }
  if (novo.valor_medidor == null || novo.valor_medidor === '') {
    return { trecho: null, unidade, motivo: 'SEM_LEITURA' };
  }
  const analise = analisarConsumo(
    [...historico.filter((h) => h.id !== novo.id), { ...novo, id: ID_PREVIA }],
    maquina
  );
  const trecho = analise.trechos.find((t) => t.fimId === ID_PREVIA) ?? null;
  return { trecho, unidade, motivo: trecho ? null : 'SEM_TRECHO' };
}

/**
 * F-02: sem tanque cheio, estimativa do intervalo entre duas leituras seguidas (litros deste abastecimento ÷
 * uso desde o anterior). Só orienta: não entra em média, alerta nem referência.
 */
export function estimativasPorAbastecimento(logs: AbastecimentoComMaquina[]): Map<string, number> {
  const out = new Map<string, number>();
  const porMaquina = new Map<string, AbastecimentoComMaquina[]>();
  for (const l of logs) {
    if (l.maquina_id && l.valor_medidor != null && l.valor_medidor !== '') {
      porMaquina.set(l.maquina_id, [...(porMaquina.get(l.maquina_id) ?? []), l]);
    }
  }
  porMaquina.forEach((lista) => {
    const ordenados = [...lista].sort(comparar);
    const km = medidorEmKm(ordenados[0]?.maquinas?.tipo_medidor);
    for (let i = 1; i < ordenados.length; i++) {
      const atual = ordenados[i];
      const distancia = num(atual.valor_medidor) - num(ordenados[i - 1].valor_medidor);
      const litros = num(atual.litros);
      if (atual.id && distancia > 0 && litros > 0) {
        out.set(atual.id, km ? distancia / litros : litros / distancia);
      }
    }
  });
  return out;
}
