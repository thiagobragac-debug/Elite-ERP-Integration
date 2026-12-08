/**
 * Cálculo do acerto de venda/abate do romaneio.
 *
 * Espelha public.registrar_acerto_romaneio (migração 20261210140000): a tela usa estas contas só
 * para mostrar a prévia; quem grava e decide o valor é o servidor.
 */
import { ARROBA_CARCACA_KG } from './zootecnia';

export type BaseAcerto = 'CARCACA' | 'PESO_VIVO' | 'CABECA' | 'VALOR';

export const BASE_ACERTO_LABEL: Record<BaseAcerto, string> = {
  CARCACA: '@ de carcaça',
  PESO_VIVO: 'Kg vivo',
  CABECA: 'Por cabeça',
  VALOR: 'Valor fechado',
};

/** Rótulo do campo de preço conforme a forma de apuração. */
export const PRECO_ACERTO_LABEL: Record<BaseAcerto, string> = {
  CARCACA: 'Preço da arroba (R$/@)',
  PESO_VIVO: 'Preço por kg vivo (R$/kg)',
  CABECA: 'Preço por cabeça (R$)',
  VALOR: 'Valor bruto (R$)',
};

/** Faixa de rendimento de carcaça aceita pelo servidor (%). Fora dela é erro de digitação. */
export const RENDIMENTO_PLAUSIVEL = { min: 35, max: 70 } as const;

/** "@ viva" de mercado: 30 kg de peso vivo. */
const ARROBA_VIVA_KG = ARROBA_CARCACA_KG * 2;

export interface EntradaAcerto {
  base: BaseAcerto;
  /** Animais que chegaram vivos (vendidos/abatidos). */
  animais: number;
  /** Soma do peso de embarque dos animais vivos (kg). 0 quando o romaneio não tem peso por animal. */
  pesoEmbarqueKg: number;
  pesoCarcacaKg?: number | null;
  pesoVivoKg?: number | null;
  /** R$/@, R$/kg ou R$/cabeça, conforme a base. */
  preco?: number | null;
  /** Só para a base VALOR. */
  valorBruto?: number | null;
  bonificacoes?: number | null;
  descontos?: number | null;
  /** Funrural/Senar retido pelo comprador, em R$. */
  funrural?: number | null;
}

export interface ResultadoAcerto {
  arrobas: number | null;
  /** Peso de carcaça ÷ peso de embarque × 100 (só na base CARCACA com peso de embarque). */
  rendimentoPct: number | null;
  bruto: number;
  bonificacoes: number;
  descontos: number;
  funrural: number;
  liquido: number;
  /** Primeiro problema encontrado; null quando o acerto pode ser enviado. */
  erro: string | null;
}

const n = (v: number | null | undefined): number => {
  const x = Number(v);
  return Number.isFinite(x) ? x : 0;
};

const centavos = (v: number): number => Math.round((v + Number.EPSILON) * 100) / 100;

/** Converte "1.234,56", "1234,56" ou "1234.56" em número; vazio vira null. */
export function parseValorBR(raw: string | number | null | undefined): number | null {
  if (typeof raw === 'number') {
    return Number.isFinite(raw) ? raw : null;
  }
  const txt = String(raw ?? '').trim();
  if (txt === '') {
    return null;
  }
  // Com vírgula: ponto é milhar. Sem vírgula: "14.400" e "1.234.567" são milhar (o brasileiro
  // digita assim); "11.5" e "1234.5" são decimais.
  const soMilhar = /^[1-9]\d{0,2}(\.\d{3})+$/.test(txt);
  const normalizado =
    txt.includes(',') || soMilhar ? txt.replace(/\./g, '').replace(',', '.') : txt;
  const v = Number(normalizado);
  return Number.isFinite(v) ? v : null;
}

/** Funrural/Senar em R$ a partir do percentual sobre o bruto (com bonificações). */
export function funruralDoPercentual(baseCalculo: number, pct: number | null | undefined): number {
  const p = n(pct);
  if (p <= 0 || baseCalculo <= 0) {
    return 0;
  }
  return centavos((baseCalculo * p) / 100);
}

export function calcularAcerto(e: EntradaAcerto): ResultadoAcerto {
  const bonificacoes = centavos(n(e.bonificacoes));
  const descontos = centavos(n(e.descontos));
  const funrural = centavos(n(e.funrural));
  const preco = n(e.preco);
  let arrobas: number | null = null;
  let rendimentoPct: number | null = null;
  let bruto = 0;
  let erro: string | null = null;

  if (e.base === 'CARCACA') {
    const carcaca = n(e.pesoCarcacaKg);
    if (carcaca <= 0) {
      erro = 'Informe o peso de carcaça total do lote (kg).';
    } else if (preco <= 0) {
      erro = 'Informe o preço da arroba no acerto.';
    }
    if (carcaca > 0) {
      arrobas = carcaca / ARROBA_CARCACA_KG;
      bruto = centavos(arrobas * preco);
      if (e.pesoEmbarqueKg > 0) {
        rendimentoPct = centavos((carcaca / e.pesoEmbarqueKg) * 100);
        if (
          !erro &&
          (rendimentoPct < RENDIMENTO_PLAUSIVEL.min || rendimentoPct > RENDIMENTO_PLAUSIVEL.max)
        ) {
          erro = `Rendimento de ${rendimentoPct.toLocaleString('pt-BR')}% fora do plausível (${RENDIMENTO_PLAUSIVEL.min} a ${RENDIMENTO_PLAUSIVEL.max}%). Informe o peso de carcaça total do lote, em kg.`;
        }
      }
    }
  } else if (e.base === 'PESO_VIVO') {
    const vivo = n(e.pesoVivoKg);
    if (vivo <= 0) {
      erro = 'Informe o peso vivo total de balança (kg).';
    } else if (preco <= 0) {
      erro = 'Informe o preço por kg vivo.';
    } else if (e.animais > 0 && vivo > 1500 * e.animais) {
      erro = 'Peso vivo incompatível com a quantidade de animais.';
    }
    if (vivo > 0) {
      arrobas = vivo / ARROBA_VIVA_KG;
      bruto = centavos(vivo * preco);
    }
  } else if (e.base === 'CABECA') {
    if (preco <= 0) {
      erro = 'Informe o preço por cabeça.';
    }
    bruto = centavos(preco * Math.max(e.animais, 0));
  } else {
    bruto = centavos(n(e.valorBruto));
    if (bruto <= 0) {
      erro = 'Informe o valor bruto do acerto.';
    }
  }

  if (!erro && (bonificacoes < 0 || descontos < 0 || funrural < 0)) {
    erro = 'Bonificações, descontos e Funrural não podem ser negativos.';
  }

  const liquido = centavos(bruto + bonificacoes - descontos - funrural);
  if (!erro && liquido <= 0) {
    erro = 'O valor líquido precisa ser maior que zero.';
  }

  return { arrobas, rendimentoPct, bruto, bonificacoes, descontos, funrural, liquido, erro };
}
