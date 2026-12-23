/** Municípios do IBGE ("Nome-UF"), em public/municipios-ibge.json. Fonte: servicodados.ibge.gov.br. */
const semAcento = (s: string) =>
  s
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .trim();

/** Até `limite` municípios que começam com o que foi digitado (ignora acento). */
export function sugerirMunicipios(
  lista: string[],
  termo: string,
  uf?: string | null,
  limite = 20
): string[] {
  const t = semAcento(termo);
  if (t.length < 3) {
    return [];
  }
  const sigla = uf?.trim().toUpperCase();
  const out: string[] = [];
  for (const m of lista) {
    if ((!sigla || m.endsWith(`-${sigla}`)) && semAcento(m).startsWith(t)) {
      out.push(m);
      if (out.length >= limite) {
        break;
      }
    }
  }
  return out;
}

let cache: Promise<string[]> | null = null;
export function carregarMunicipios(): Promise<string[]> {
  cache ??= fetch('/municipios-ibge.json')
    .then((r) => (r.ok ? (r.json() as Promise<string[]>) : []))
    .catch(() => {
      cache = null;
      return [];
    });
  return cache;
}
