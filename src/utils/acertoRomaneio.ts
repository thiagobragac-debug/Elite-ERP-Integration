/**
 * Cálculo do acerto de venda/abate do romaneio.
 *
 * Espelha public.registrar_acerto_romaneio (migração 20261210140000): a tela usa estas contas só
 * para mostrar a prévia; quem grava e decide o valor é o servidor.
 */
import { arrobasVivas, vendePorArroba, vendePorKgDeCarcaca } from '../constants/especies';
import { ARROBA_CARCACA_KG } from './zootecnia';

export type BaseAcerto = 'CARCACA' | 'PESO_VIVO' | 'CABECA' | 'VALOR' | 'CATEGORIA' | 'ANIMAL';

/** Base do Funrural no acerto de venda (Configuração fiscal; padrão provisório até o contador confirmar). */
type BaseFunrural = 'BRUTO' | 'BRUTO_BONIF' | 'BRUTO_BONIF_DESC';

export const BASE_FUNRURAL_LABEL: Record<BaseFunrural, string> = {
  BRUTO: 'valor bruto',
  BRUTO_BONIF: 'bruto + bonificações',
  BRUTO_BONIF_DESC: 'bruto + bonificações − descontos',
};

/** Valor sobre o qual o Funrural/Senar é calculado, conforme a base escolhida na Configuração fiscal. */
export function baseDoFunrural(
  bruto: number,
  bonificacoes: number,
  descontos: number,
  base: BaseFunrural = 'BRUTO_BONIF'
): number {
  const v =
    bruto + (base === 'BRUTO' ? 0 : bonificacoes) - (base === 'BRUTO_BONIF_DESC' ? descontos : 0);
  return Math.max(Math.round((v + Number.EPSILON) * 100) / 100, 0);
}

export const BASE_ACERTO_LABEL: Record<BaseAcerto, string> = {
  CARCACA: '@ de carcaça (total do lote)',
  CATEGORIA: 'Por categoria',
  ANIMAL: 'Por animal',
  PESO_VIVO: 'Kg vivo',
  CABECA: 'Por cabeça',
  VALOR: 'Valor fechado',
};

/** Rótulo do campo de preço conforme a forma de apuração. */
export const PRECO_ACERTO_LABEL: Record<BaseAcerto, string> = {
  CARCACA: 'Preço da arroba (R$/@)',
  CATEGORIA: 'Preço da arroba por categoria',
  ANIMAL: 'Preço da arroba por animal',
  PESO_VIVO: 'Preço por kg vivo (R$/kg)',
  CABECA: 'Preço por cabeça (R$)',
  VALOR: 'Valor bruto (R$)',
};

/** Ovinos e caprinos: a carcaça é paga por quilo, sem passar por arroba. */
export const nomeDaBase = (base: BaseAcerto, especieId?: string | null): string =>
  base === 'CARCACA' && vendePorKgDeCarcaca(especieId)
    ? 'Kg de carcaça (total do lote)'
    : BASE_ACERTO_LABEL[base];

export const nomeDoPreco = (base: BaseAcerto, especieId?: string | null): string =>
  base === 'CARCACA' && vendePorKgDeCarcaca(especieId)
    ? 'Preço por kg de carcaça (R$/kg)'
    : PRECO_ACERTO_LABEL[base];

/** Faixa de rendimento de carcaça aceita pelo servidor (%). Fora dela é erro de digitação. */
const RENDIMENTO_PLAUSIVEL = { min: 35, max: 70 } as const;

/** Formas de acerto que o banco aceita. Sem arroba, só a carcaça total do lote, e onde há abate. */
export const basesDoAcerto = (especieId?: string | null): BaseAcerto[] =>
  vendePorArroba(especieId)
    ? ['CARCACA', 'CATEGORIA', 'ANIMAL', 'PESO_VIVO', 'CABECA', 'VALOR']
    : [
        ...(vendePorKgDeCarcaca(especieId) ? (['CARCACA'] as const) : []),
        'PESO_VIVO',
        'CABECA',
        'VALOR',
      ];

interface EntradaAcerto {
  base: BaseAcerto;
  especieId?: string | null;
  /** Animais que chegaram vivos (vendidos/abatidos). */
  animais: number;
  /** Soma do peso de embarque dos animais vivos (kg). 0 quando o romaneio não tem peso por animal. */
  pesoEmbarqueKg: number;
  pesoCarcacaKg?: number | null;
  pesoVivoKg?: number | null;
  /** R$/@, R$/kg (vivo ou de carcaça) ou R$/cabeça, conforme a base e a espécie. */
  preco?: number | null;
  /** Só para a base VALOR. */
  valorBruto?: number | null;
  bonificacoes?: number | null;
  descontos?: number | null;
  /** Funrural/Senar retido pelo comprador, em R$. */
  funrural?: number | null;
  /** Base CATEGORIA: uma linha por categoria. */
  categorias?: LinhaCategoria[];
  /** Base ANIMAL: uma linha por animal que chegou vivo. */
  linhasAnimal?: LinhaAnimal[];
}

interface LinhaCategoria {
  categoria: string;
  cabecas: number;
  pesoCarcacaKg: number | null;
  precoArroba: number | null;
}

interface LinhaAnimal {
  pesoEmbarqueKg: number;
  pesoCarcacaKg: number | null;
  precoArroba: number | null;
  descontoProprio?: number | null;
}

interface ResultadoAcerto {
  arrobas: number | null;
  /** Peso de carcaça ÷ peso de embarque × 100 (só na base CARCACA com peso de embarque). */
  rendimentoPct: number | null;
  bruto: number;
  bonificacoes: number;
  descontos: number;
  funrural: number;
  liquido: number;
  /** Cabeças informadas nas linhas (CATEGORIA) ou nos animais (ANIMAL); null nas demais bases. */
  cabecasInformadas: number | null;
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
  let descontos = centavos(n(e.descontos));
  let cabecasInformadas: number | null = null;
  const funrural = centavos(n(e.funrural));
  const preco = n(e.preco);
  let arrobas: number | null = null;
  let rendimentoPct: number | null = null;
  let bruto = 0;
  let erro: string | null = null;

  if (e.base === 'CARCACA') {
    const porQuilo = vendePorKgDeCarcaca(e.especieId);
    const carcaca = n(e.pesoCarcacaKg);
    if (carcaca <= 0) {
      erro = 'Informe o peso de carcaça total do lote (kg).';
    } else if (preco <= 0) {
      erro = porQuilo
        ? 'Informe o preço do quilo de carcaça.'
        : 'Informe o preço da arroba no acerto.';
    }
    if (carcaca > 0) {
      arrobas = porQuilo ? null : carcaca / ARROBA_CARCACA_KG;
      bruto = centavos((arrobas ?? carcaca) * preco);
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
      arrobas = arrobasVivas(vivo, e.especieId);
      bruto = centavos(vivo * preco);
    }
  } else if (e.base === 'CATEGORIA') {
    const linhas = e.categorias || [];
    let carcaca = 0;
    cabecasInformadas = 0;
    for (const l of linhas) {
      const kg = n(l.pesoCarcacaKg);
      const p = n(l.precoArroba);
      if (!erro && (kg <= 0 || p <= 0 || n(l.cabecas) <= 0)) {
        erro = `Informe cabeças, kg de carcaça e preço da arroba da categoria ${l.categoria}.`;
      }
      bruto += centavos((kg / ARROBA_CARCACA_KG) * p);
      carcaca += kg;
      cabecasInformadas += n(l.cabecas);
    }
    if (linhas.length === 0) {
      erro = 'Informe ao menos uma categoria.';
    }
    if (carcaca > 0) {
      arrobas = carcaca / ARROBA_CARCACA_KG;
      if (e.pesoEmbarqueKg > 0) {
        rendimentoPct = centavos((carcaca / e.pesoEmbarqueKg) * 100);
        if (
          !erro &&
          (rendimentoPct < RENDIMENTO_PLAUSIVEL.min || rendimentoPct > RENDIMENTO_PLAUSIVEL.max)
        ) {
          erro = `Rendimento de ${rendimentoPct.toLocaleString('pt-BR')}% fora do plausível (${RENDIMENTO_PLAUSIVEL.min} a ${RENDIMENTO_PLAUSIVEL.max}%).`;
        }
      }
    }
  } else if (e.base === 'ANIMAL') {
    const linhas = e.linhasAnimal || [];
    let carcaca = 0;
    let desc = 0;
    cabecasInformadas = linhas.length;
    linhas.forEach((l, i) => {
      const kg = n(l.pesoCarcacaKg);
      const p = n(l.precoArroba);
      if (!erro && (kg <= 0 || p <= 0)) {
        erro = `Informe o peso de carcaça e o preço da arroba do animal ${i + 1}.`;
      }
      if (!erro && l.pesoEmbarqueKg > 0 && kg > 0) {
        const r = (kg / l.pesoEmbarqueKg) * 100;
        if (r < RENDIMENTO_PLAUSIVEL.min || r > RENDIMENTO_PLAUSIVEL.max) {
          erro = `Animal ${i + 1}: rendimento de ${centavos(r).toLocaleString('pt-BR')}% fora do plausível (${RENDIMENTO_PLAUSIVEL.min} a ${RENDIMENTO_PLAUSIVEL.max}%).`;
        }
      }
      bruto += centavos((kg / ARROBA_CARCACA_KG) * p);
      carcaca += kg;
      desc += n(l.descontoProprio);
    });
    descontos = centavos(descontos + desc);
    if (linhas.length === 0) {
      erro = 'Não há animais para acertar.';
    }
    if (carcaca > 0) {
      arrobas = carcaca / ARROBA_CARCACA_KG;
      const emb = linhas.reduce((s, l) => s + l.pesoEmbarqueKg, 0);
      if (emb > 0) {
        rendimentoPct = centavos((carcaca / emb) * 100);
      }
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

  return {
    arrobas,
    rendimentoPct,
    bruto,
    bonificacoes,
    descontos,
    funrural,
    liquido,
    cabecasInformadas,
    erro,
  };
}
