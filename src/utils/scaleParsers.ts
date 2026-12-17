/**
 * Interpretador das linhas que o indicador de peso (balança) manda pelo Bluetooth/serial.
 * Módulo puro (sem navegador) para poder ser testado.
 *
 * ATENÇÃO: os formatos por marca foram escritos a partir de documentação, NÃO de captura em
 * aparelho real (ver docs/balancas-homologadas.md). Para marca desconhecida use "Outro" com a
 * expressão configurável, e o diagnóstico da tela de balança para ver o que o indicador manda.
 */

export type ScaleBrand = 'TRUTEST' | 'GALLAGHER' | 'COIMMA' | 'DIGISTAR' | 'OUTRO';

/** Faixa aceita: 5 kg (neonato) a 1500 kg (touro adulto). */
export const PESO_MIN_KG = 5;
export const PESO_MAX_KG = 1500;

export type CustomUnit = 'KG' | 'G' | 'LB';

/**
 * Expressão configurável da marca "Outro".
 *  - separador: texto que divide a linha em campos (ex.: "," ou ";" ou " "). Vazio = a linha toda
 *    é um campo só e o peso é o primeiro número encontrado nela.
 *  - posicao: qual campo tem o peso (1 = primeiro).
 *  - unidade: unidade em que o indicador manda o número (convertida para kg).
 */
export interface CustomScaleExpr {
  separador: string;
  posicao: number;
  unidade: CustomUnit;
}

export const CUSTOM_EXPR_PADRAO: CustomScaleExpr = { separador: ',', posicao: 2, unidade: 'KG' };

const FATOR_PARA_KG: Record<CustomUnit, number> = { KG: 1, G: 0.001, LB: 0.45359237 };

/** Remove bytes de controle (STX, ETX, CR, LF, NUL...) trocando por espaço. */
export function limparControle(raw: string): string {
  // eslint-disable-next-line no-control-regex -- intencional: remove bytes de controle vindos da balança
  return raw.replace(/[\x00-\x1F\x7F]/g, ' ').trim();
}

/** Mostra a linha crua de forma legível: bytes de controle viram \xNN (CR/LF viram ↵). */
export function linhaVisivel(raw: string): string {
  return raw.replace(/[\r\n]/g, '↵').replace(
    // eslint-disable-next-line no-control-regex -- intencional: torna visíveis os bytes de controle
    /[\x00-\x1F\x7F]/g,
    (c) => `\\x${c.charCodeAt(0).toString(16).toUpperCase().padStart(2, '0')}`
  );
}

function dentroDaFaixa(peso: number): number | null {
  if (Number.isFinite(peso) && peso >= PESO_MIN_KG && peso <= PESO_MAX_KG) {
    return Math.round(peso * 10) / 10;
  }
  return null;
}

/** Lê um número de texto como "0342.7", "342,7" ou "342.7KG" (primeiro número do trecho). */
function numeroDe(trecho: string): number | null {
  const m = trecho.replace(',', '.').match(/\d+(?:\.\d+)?/);
  return m ? parseFloat(m[0]) : null;
}

/** Interpreta a linha pela expressão configurada. Devolve kg ou null. */
export function parseWithCustomExpr(raw: string, expr: CustomScaleExpr): number | null {
  const s = limparControle(raw);
  if (!s) {
    return null;
  }
  const sep = expr.separador;
  let trecho: string | undefined;
  if (sep === '') {
    trecho = s;
  } else {
    const campos = s
      .split(sep === ' ' ? /\s+/ : sep)
      .map((c) => c.trim())
      .filter((c) => c !== '');
    trecho = campos[Math.max(1, Math.floor(expr.posicao)) - 1];
  }
  if (trecho === undefined) {
    return null;
  }
  // Com separador decimal vírgula e separador de campo vírgula não dá para distinguir: use outro separador.
  const n = numeroDe(trecho);
  if (n === null) {
    return null;
  }
  return dentroDaFaixa(n * FATOR_PARA_KG[expr.unidade]);
}

/**
 * Interpreta uma linha crua e devolve o peso em kg (ou null se não for uma leitura de peso).
 * Formatos por marca (a partir de documentação, sem aparelho real):
 *  TRUTEST   "RW,0342.7,KG" / "WI,0342.7,KG" / "RW0342.7KG" / com STX/ETX
 *  GALLAGHER "$W,342.7,kg"
 *  COIMMA    "WT:342.7KG" ou número puro
 *  DIGISTAR  "P:342.7" ou número puro
 *  OUTRO     expressão configurável (`custom`); sem configuração, qualquer número de 2 a 4 dígitos
 */
export function parseWeightString(
  raw: string,
  brand: ScaleBrand,
  custom?: CustomScaleExpr | null
): number | null {
  const s = limparControle(raw);
  let match: RegExpMatchArray | null;

  switch (brand) {
    case 'TRUTEST':
      match =
        s.match(/(?:RW|WI)[,\s]+0*(\d+\.?\d*)[,\s]+KG/i) ??
        s.match(/(?:RW|WI)0*(\d{2,4}\.?\d*)\s*KG/i);
      break;

    case 'GALLAGHER':
      match = s.match(/\$W[,\s]+(\d+\.?\d*)[,\s]+KG?/i);
      break;

    case 'COIMMA':
      match = s.match(/WT[:\s]+(\d+\.?\d*)\s*KG?/i) ?? s.match(/^(\d{2,4}\.?\d*)$/);
      break;

    case 'DIGISTAR':
      match = s.match(/P[:\s]+(\d+\.?\d*)/i) ?? s.match(/^(\d{2,4}\.?\d*)$/);
      break;

    default:
      if (custom) {
        return parseWithCustomExpr(raw, custom);
      }
      match = s.match(/\b(\d{2,4}\.?\d*)\b/);
  }

  return match?.[1] ? dentroDaFaixa(parseFloat(match[1])) : null;
}

// ─── Suporte do navegador ────────────────────────────────────────────────────

/** Texto de aviso quando o navegador não oferece o recurso; null se está tudo disponível. */
export function avisoSuporteNavegador(sup: { bluetooth: boolean; serial: boolean }): string | null {
  if (!sup.bluetooth && !sup.serial) {
    return 'Este navegador não consegue se ligar à balança. Use Chrome ou Edge no computador ou Android (em endereço seguro, https). Firefox e iPhone/iPad não funcionam.';
  }
  if (!sup.bluetooth) {
    return 'Este navegador não tem Bluetooth. Use Chrome ou Edge no computador ou Android para ligar por Bluetooth.';
  }
  if (!sup.serial) {
    return 'Este navegador não tem ligação por cabo USB. Para USB, use Chrome ou Edge no computador.';
  }
  return null;
}

// ─── Configuração "Outro" guardada por aparelho ──────────────────────────────

export const CUSTOM_EXPR_KEY = 'tauze_scale_custom_expr';
/** Chave usada quando ainda não há aparelho conectado (valor padrão da marca "Outro"). */
export const CUSTOM_EXPR_PADRAO_CHAVE = '*';

type MapaCustom = Record<string, CustomScaleExpr>;

type Armazem = Pick<Storage, 'getItem' | 'setItem'>;

function ehExpr(x: unknown): x is CustomScaleExpr {
  const e = x as CustomScaleExpr;
  return (
    !!e &&
    typeof e.separador === 'string' &&
    typeof e.posicao === 'number' &&
    e.posicao >= 1 &&
    (e.unidade === 'KG' || e.unidade === 'G' || e.unidade === 'LB')
  );
}

function lerMapa(st: Armazem): MapaCustom {
  try {
    const bruto = JSON.parse(st.getItem(CUSTOM_EXPR_KEY) || '{}') as Record<string, unknown>;
    const out: MapaCustom = {};
    Object.entries(bruto).forEach(([k, v]) => {
      if (ehExpr(v)) {
        out[k] = v;
      }
    });
    return out;
  } catch {
    return {};
  }
}

/** Expressão do aparelho; se não houver, a padrão ('*'); se não houver, null. */
export function lerExprCustom(st: Armazem, aparelho: string | null): CustomScaleExpr | null {
  const m = lerMapa(st);
  return (aparelho && m[aparelho]) || m[CUSTOM_EXPR_PADRAO_CHAVE] || null;
}

export function salvarExprCustom(
  st: Armazem,
  aparelho: string | null,
  expr: CustomScaleExpr
): void {
  const m = lerMapa(st);
  m[aparelho || CUSTOM_EXPR_PADRAO_CHAVE] = expr;
  st.setItem(CUSTOM_EXPR_KEY, JSON.stringify(m));
}

// ─── Diagnóstico ─────────────────────────────────────────────────────────────

export interface DiagLinha {
  hora: string;
  crua: string;
  /** Peso interpretado (kg) ou null se a linha não foi entendida. */
  peso: number | null;
}

export const DIAG_MAX = 20;

/** Texto para o botão "Copiar para o suporte". */
export function montarTextoSuporte(info: {
  marca: string;
  conexao: string;
  aparelho: string | null;
  navegador: string;
  expr: CustomScaleExpr | null;
  linhas: DiagLinha[];
}): string {
  const cab = [
    'Diagnóstico de balança — Tauze',
    `Marca escolhida: ${info.marca}`,
    `Conexão: ${info.conexao}`,
    `Aparelho: ${info.aparelho ?? '(nenhum)'}`,
    `Navegador: ${info.navegador}`,
  ];
  if (info.marca === 'OUTRO') {
    cab.push(
      info.expr
        ? `Expressão: separador "${info.expr.separador}", campo ${info.expr.posicao}, unidade ${info.expr.unidade}`
        : 'Expressão: (nenhuma — usa o primeiro número da linha)'
    );
  }
  cab.push(
    '',
    `Últimas ${info.linhas.length} linhas recebidas (hora | linha crua | peso entendido):`
  );
  const corpo = info.linhas.length
    ? info.linhas.map(
        (l) => `${l.hora} | ${l.crua} | ${l.peso === null ? 'não entendido' : `${l.peso} kg`}`
      )
    : ['(nenhuma linha recebida)'];
  return [...cab, ...corpo].join('\n');
}
