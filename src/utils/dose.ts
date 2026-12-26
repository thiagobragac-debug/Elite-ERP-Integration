import { concordar } from '../lib/concordar';
/**
 * Leitura da dose digitada, com as mesmas regras do servidor (fn_dose_normaliza e fn_dose_para_estoque): serve para
 * mostrar na tela, antes de salvar, o que será aplicado por animal e quanto sai do estoque.
 */
export interface DoseLida {
  valor: number;
  /** unidade digitada ("ml"), ou vazio */
  unidade: string;
  /** dose por peso: a cada quantos kg; null = dose fixa por animal */
  porKg: number | null;
}

const normalizar = (dose: string): string =>
  dose
    .replace(/,/g, '.')
    .toLowerCase()
    .trim()
    .replace(/kg\s*(?:de\s+)?(?:peso vivo|peso|p\.?v\.?)(?![a-z])/g, 'kg')
    .replace(
      /\s*(?:\ba cada\b|\bpara cada\b|\bpor cada\b|\bcada\b|\bpara\b|\bpor\b|\bp\/)\s*/g,
      '/'
    )
    .replace(/\s*\/[\s/]*/g, '/')
    .replace(/\/(?:animal|animais|cabe[cç]as?|cab|cb[cç])(?![a-zç]).*$/, '')
    .replace(/\/(kg|g)(?![a-z])/g, '/1 $1')
    .trim();

/** null = sem número; 'invalida' = fala em kg, mas não dá para ler a conta (o servidor também recusa). */
export const lerDose = (dose: unknown): DoseLida | null | 'invalida' => {
  const t = normalizar(String(dose ?? ''));
  const peso = /(\d+(?:\.\d+)?)\s*([a-zµ]*)\s*\/\s*(\d+(?:\.\d+)?)\s*(kg|g)(?![a-z])/.exec(t);
  if (peso) {
    const porKg = Number(peso[3]) * (peso[4] === 'g' ? 0.001 : 1);
    return porKg > 0 ? { valor: Number(peso[1]), unidade: peso[2], porKg } : 'invalida';
  }
  if (/\d\s*[a-zµ]+(?![a-zµ]).*[^a-z]kg(?![a-z])/.test(t)) {
    return 'invalida';
  }
  const fixa = /(\d+(?:\.\d+)?)\s*([a-zµ]*)/.exec(t);
  return fixa ? { valor: Number(fixa[1]), unidade: fixa[2], porKg: null } : null;
};

/** Unidades de embalagem: "5" sem unidade viraria 5 frascos em cada animal. */
const EMBALAGENS = [
  'un',
  'und',
  'unid',
  'unidade',
  'frasco',
  'fr',
  'cx',
  'caixa',
  'saco',
  'pct',
  'balde',
];

const fmt = (n: number) => n.toLocaleString('pt-BR', { maximumFractionDigits: 2 });

export const EXEMPLO_DOSE = 'Por animal: 5 ml. Por peso: 1 ml/50 kg.';

/** Motivo para não aceitar a dose, ou null. */
export const erroDaDose = (dose: unknown, unidadeEstoque?: string | null): string | null => {
  if (/^\s*[-−]\s*\d/.test(String(dose ?? ''))) {
    return `A dose não pode ser negativa. ${EXEMPLO_DOSE}`;
  }
  const d = lerDose(dose);
  if (d === null || (d !== 'invalida' && d.valor <= 0)) {
    return `Informe a dose. ${EXEMPLO_DOSE}`;
  }
  if (d === 'invalida') {
    return `Não entendi a dose "${String(dose).trim()}". ${EXEMPLO_DOSE}`;
  }
  const estoque = String(unidadeEstoque ?? '')
    .trim()
    .toLowerCase();
  if (!d.unidade && EMBALAGENS.includes(estoque)) {
    return `Escreva a unidade da dose (ex.: ${fmt(d.valor)} ml). Só "${fmt(d.valor)}" seria lido como ${fmt(d.valor)} ${estoque} em cada animal.`;
  }
  return null;
};

/** Frase com o que será aplicado: por animal e no total, com o peso de cada um quando a dose é por peso. */
export const resumoDaDose = (
  dose: unknown,
  pesos: (number | null | undefined)[],
  unidadeEstoque?: string | null
): string | null => {
  const d = lerDose(dose);
  if (d === null || d === 'invalida' || pesos.length === 0) {
    return null;
  }
  const un = d.unidade || String(unidadeEstoque ?? '').trim();
  if (d.porKg === null) {
    return pesos.length === 1
      ? `${fmt(d.valor)} ${un} no animal.`
      : `${fmt(d.valor)} ${un} por animal × ${pesos.length} = ${fmt(d.valor * pesos.length)} ${un}.`;
  }
  const semPeso = pesos.filter((p) => !(Number(p) > 0)).length;
  if (semPeso > 0) {
    return concordar(
      `Dose por peso, mas ${semPeso} animal(is) sem peso registrado: pese antes de aplicar.`
    );
  }
  const { porKg } = d;
  const doses = pesos.map((p) => (d.valor * Number(p)) / porKg);
  const total = doses.reduce((s, x) => s + x, 0);
  return pesos.length === 1
    ? `${fmt(total)} ${un} para ${fmt(Number(pesos[0]))} kg.`
    : `De ${fmt(Math.min(...doses))} a ${fmt(Math.max(...doses))} ${un} por animal, conforme o peso. Total: ${fmt(total)} ${un}.`;
};
