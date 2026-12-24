/**
 * Acerta singular e plural de frases montadas com número (V-17): "1 animal(is) importado(s)" vira
 * "1 animal importado" e "2 pesagem(ns)" vira "2 pesagens". Vale o número mais próximo antes da palavra.
 */
const VERBOS_NO_SINGULAR: Record<string, string> = {
  são: 'é',
  serão: 'será',
  foram: 'foi',
  estão: 'está',
  estavam: 'estava',
  ficaram: 'ficou',
  ficam: 'fica',
  têm: 'tem',
  tinham: 'tinha',
  tiveram: 'teve',
  saíram: 'saiu',
  voltaram: 'voltou',
  receberão: 'receberá',
  receberam: 'recebeu',
  divergem: 'diverge',
  falharam: 'falhou',
  continuam: 'continua',
  podem: 'pode',
  passaram: 'passou',
  precisam: 'precisa',
  vão: 'vai',
  vencem: 'vence',
  faltam: 'falta',
  existem: 'existe',
};

const PALAVRA = /([\p{L}-]+)\((s|es|is|ns|ões|ães)\)/gu;

function noPlural(raiz: string, fim: string): string {
  if (fim === 's') {
    return `${raiz}s`;
  }
  if (fim === 'es') {
    // mês → meses
    return `${raiz.replace(/ês$/, 'es')}es`;
  }
  if (fim === 'ões' || fim === 'ães') {
    return raiz.replace(/ão$/, '') + fim;
  }
  // animal(is) → animais, perfil(is) → perfis, item(ns) → itens
  return raiz.slice(0, -1).replace(fim === 'is' ? /i$/ : /$^/, '') + fim;
}

/** Trecho que concorda com um número: do número até o próximo número ou o fim da frase. */
const TRECHO = /(?<![\p{L}\d/-]|\d[.,])(\d{1,3}(?:\.\d{3})+|\d+)(?![\d%/]|[.,]\d)([^\d]*)/gu;

export function concordar(texto: string): string {
  const acertado = texto.replace(TRECHO, (tudo, numero: string, resto: string) => {
    if (!resto.match(PALAVRA)) {
      return tudo;
    }
    const um = numero === '1';
    let achou = false;
    const novo = resto
      .split(/(?<=[.!?;:])\s/)
      .map((frase) => {
        let f = frase.replace(PALAVRA, (_, raiz: string, fim: string) => {
          achou = true;
          return um ? raiz : noPlural(raiz, fim);
        });
        if (um && f !== frase) {
          f = f
            .replace(/\p{L}+/gu, (p) => VERBOS_NO_SINGULAR[p] ?? p)
            .replace(/(?<=\b(?:foi|está|ficou|é|será) )(\p{L}+[ao])s(?!\p{L})/gu, '$1');
        }
        return f;
      })
      .join(' ');
    return achou ? numero + novo : tudo;
  });
  // sem número antes: fica no plural, que é como se fala
  return acertado.replace(PALAVRA, (_, raiz: string, fim: string) => noPlural(raiz, fim));
}

/** "1 animal", "2 animais", "1.250 animais" (V-17). Aceita número já formatado. */
export function quantos(n: number | string | null | undefined, um: string, varios: string): string {
  const texto = typeof n === 'number' ? n.toLocaleString('pt-BR') : String(n ?? 0);
  return `${texto} ${texto === '1' ? um : varios}`;
}
