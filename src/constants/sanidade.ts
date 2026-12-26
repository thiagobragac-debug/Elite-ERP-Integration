/** Natureza do manejo sanitário (valor gravado em minúsculas em `sanidade.tipo`). */
export const TIPOS_MANEJO = [
  { value: 'vacina', label: 'Vacina' },
  { value: 'vermifugo', label: 'Vermífugo / antiparasitário' },
  { value: 'medicamento', label: 'Medicamento (tratamento)' },
  { value: 'exame', label: 'Exame' },
  { value: 'cirurgia', label: 'Cirurgia / procedimento' },
  { value: 'casco', label: 'Casqueamento / ferrageamento' },
  { value: 'dentes', label: 'Dentes' },
  { value: 'outro', label: 'Outro' },
] as const;

/** Manejos que só fazem sentido na tropa: não aparecem para quem está no gado. */
const SO_DA_TROPA: readonly string[] = ['casco', 'dentes'];

export const soDaTropa = (tipo: string): boolean => SO_DA_TROPA.includes(tipo);

export const tiposDeManejo = (especieId?: string | null) =>
  TIPOS_MANEJO.filter((t) => especieId === 'equino' || !soDaTropa(t.value));

/** Serviço feito no animal, sem carrinho de insumos: o formulário pede a descrição e o custo. */
export const ehProcedimento = (tipo?: string | null): boolean =>
  ['cirurgia', 'casco', 'dentes'].includes(String(tipo ?? '').toLowerCase());

type TipoManejo = (typeof TIPOS_MANEJO)[number]['value'];

/** Natureza padrão de uma etapa pela categoria do protocolo (VACINAÇÃO → vacina; VERMIFUGAÇÃO → vermífugo). */
export function tipoPadraoDaCategoria(categoria?: string | null): TipoManejo {
  const c = String(categoria || '')
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .toUpperCase();
  if (c.startsWith('VACIN')) {
    return 'vacina';
  }
  if (c.startsWith('VERMIF')) {
    return 'vermifugo';
  }
  return 'medicamento';
}

export const rotuloTipoManejo = (valor?: string | null): string =>
  TIPOS_MANEJO.find((t) => t.value === String(valor || '').toLowerCase())?.label ?? (valor || '—');

/** Naturezas que o formulário de registro aceita (exame e "outro" não têm carrinho de insumos). */
export const TIPOS_MANEJO_FORM = TIPOS_MANEJO.filter((t) =>
  ['vacina', 'vermifugo', 'medicamento', 'cirurgia'].includes(t.value)
);

export const tiposDeManejoForm = (especieId?: string | null) =>
  tiposDeManejo(especieId).filter(
    (t) => TIPOS_MANEJO_FORM.includes(t) || (especieId === 'equino' && ehProcedimento(t.value))
  );

/**
 * Valores antigos que o banco ainda guarda para a mesma natureza (SAN-11).
 * 'tratamento' e 'curativo' são medicamento; o resto é comparado sem diferenciar caixa.
 */
const SINONIMOS: Record<string, TipoManejo> = {
  tratamento: 'medicamento',
  curativo: 'medicamento',
};

/** Natureza canônica (minúsculas) de um valor vindo do banco, de um filtro ou de um formulário antigo. */
export function normalizarTipoManejo(valor?: string | null): string {
  const v = String(valor || '')
    .trim()
    .toLowerCase();
  return SINONIMOS[v] ?? v;
}

/**
 * Quando os dias de reforço criam mesmo um reforço na agenda (G19): vacina REALIZADA, em registro novo ou na
 * confirmação de um agendado. Fora disso o campo não aparece: na edição de um manejo já feito ele não gravava nada.
 */
export const criaReforco = (
  tipo: string | null | undefined,
  status: string | null | undefined,
  statusAnterior?: string | null
): boolean =>
  normalizarTipoManejo(tipo) === 'vacina' &&
  status === 'REALIZADO' &&
  (!statusAnterior || statusAnterior === 'PENDENTE');

/** Valores do banco que um filtro de natureza deve casar (ex.: medicamento inclui tratamento e curativo). */
export function valoresDoTipo(valor?: string | null): string[] {
  const canonico = normalizarTipoManejo(valor);
  if (!canonico) {
    return [];
  }
  return [canonico, ...Object.keys(SINONIMOS).filter((k) => SINONIMOS[k] === canonico)];
}
