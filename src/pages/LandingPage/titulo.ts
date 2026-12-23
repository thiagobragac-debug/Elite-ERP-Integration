/** Separa o título em começo e final: as últimas palavras ganham o grifo de marca-texto. */
export const partirTitulo = (titulo: string): [string, string] => {
  const palavras = titulo.trim().split(/\s+/);
  if (palavras.length < 3) {
    return ['', titulo];
  }
  const destaque = Math.max(1, Math.round(palavras.length / 2.5));
  return [palavras.slice(0, -destaque).join(' '), palavras.slice(-destaque).join(' ')];
};
