export interface LinhaPlanilha {
  provisorio: string | null;
  brinco: string;
  rfid: string;
  sexo: string;
  peso: string;
}

const normSexo = (s: string): string => {
  const v = s.trim().toUpperCase();
  if (v.startsWith('M')) {
    return 'M';
  }
  if (v.startsWith('F')) {
    return 'F';
  }
  return '';
};

/**
 * CPA-10: lê o texto colado de uma planilha/CSV (separador tab, ; ou ,).
 * Colunas: [provisório opcional, quando começa com COMPRA-] brinco, chip, sexo, peso.
 * Cabeçalho (primeira linha sem dígitos) é ignorado.
 */
export function lerPlanilhaIdentificacao(texto: string): LinhaPlanilha[] {
  const linhas = texto
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter(Boolean);
  const out: LinhaPlanilha[] = [];
  linhas.forEach((linha, i) => {
    const sep = linha.includes('\t') ? '\t' : linha.includes(';') ? ';' : ',';
    const cols = linha.split(sep).map((c) => c.trim());
    if (i === 0 && !/\d/.test(linha)) {
      return;
    }
    const temProv = /^COMPRA-/i.test(cols[0] ?? '');
    const base = temProv ? 1 : 0;
    const brinco = cols[base] ?? '';
    if (!brinco) {
      return;
    }
    out.push({
      provisorio: temProv ? cols[0].toUpperCase() : null,
      brinco,
      rfid: (cols[base + 1] ?? '').replace(/\D/g, ''),
      sexo: normSexo(cols[base + 2] ?? ''),
      peso: (cols[base + 3] ?? '').replace(',', '.'),
    });
  });
  return out;
}

/** Casa as linhas com os animais provisórios: pelo código provisório quando existe, senão pela ordem. */
export function casarComProvisorios<T extends { id: string; brinco: string }>(
  linhas: LinhaPlanilha[],
  animais: T[]
): { casados: { animal: T; linha: LinhaPlanilha }[]; sobras: number } {
  const casados: { animal: T; linha: LinhaPlanilha }[] = [];
  const usados = new Set<string>();
  const porCodigo = new Map(animais.map((a) => [a.brinco.toUpperCase(), a]));
  const semCodigo: LinhaPlanilha[] = [];
  for (const l of linhas) {
    if (l.provisorio) {
      const a = porCodigo.get(l.provisorio);
      if (a && !usados.has(a.id)) {
        usados.add(a.id);
        casados.push({ animal: a, linha: l });
      }
    } else {
      semCodigo.push(l);
    }
  }
  const livres = animais.filter((a) => !usados.has(a.id));
  semCodigo
    .slice(0, livres.length)
    .forEach((l, i) => casados.push({ animal: livres[i], linha: l }));
  return { casados, sobras: Math.max(0, semCodigo.length - livres.length) };
}
