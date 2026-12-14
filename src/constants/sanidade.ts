/** Natureza do manejo sanitário (valor gravado em minúsculas em `sanidade.tipo`). */
export const TIPOS_MANEJO = [
  { value: 'vacina', label: 'Vacina' },
  { value: 'vermifugo', label: 'Vermífugo / antiparasitário' },
  { value: 'medicamento', label: 'Medicamento (tratamento)' },
  { value: 'exame', label: 'Exame' },
  { value: 'cirurgia', label: 'Cirurgia / procedimento' },
  { value: 'outro', label: 'Outro' },
] as const;

export type TipoManejo = (typeof TIPOS_MANEJO)[number]['value'];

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
