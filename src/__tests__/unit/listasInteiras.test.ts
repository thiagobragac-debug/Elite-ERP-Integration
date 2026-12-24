import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { arquivosDoCodigo } from '../arquivosDoCodigo';

/**
 * UX-21: o servidor entrega no máximo 1.000 linhas por consulta e não avisa. Lista de escolha de produtos ou de
 * parceiros sem `lerTudo` some com o cadastro 1.001 em diante, e a pessoa cadastra de novo.
 */
const leituraCurta =
  /\.(single|maybeSingle|limit|range|ilike|or|textSearch|insert|update|upsert|delete)\(|head: true|\.eq\(\s*'id'|\.in\(\s*'(?:id|nome)'/;

const leituras = (texto: string) => {
  const achados: string[] = [];
  const re = /\.from\('(?:produtos|parceiros)'(?: as any)?\)/g;
  for (let m = re.exec(texto); m; m = re.exec(texto)) {
    const antes = texto.slice(Math.max(0, m.index - 160), m.index);
    const trecho = texto.slice(m.index, m.index + 700).split(/;\r?\n/)[0];
    // `let query = supabase.from(...)` que mais abaixo é lida por `lerTudo(query...)`
    const variavel = /(?:let|const) (\w+) = supabase\s*$/.exec(antes)?.[1];
    const lidaDepois =
      !!variavel &&
      new RegExp(`lerTudo(?:<any>)?\\(\\s*${variavel}\\b`).test(
        texto.slice(m.index, m.index + 2500)
      );
    if (!/lerTudo|lerPorIds|fetchAll/.test(antes) && !lidaDepois && !leituraCurta.test(trecho)) {
      achados.push(trecho.replace(/\s+/g, ' ').slice(0, 140));
    }
  }
  return achados;
};

describe('listas de produtos e parceiros (UX-21)', () => {
  it('nenhuma leitura fica cortada em 1.000 linhas', () => {
    const erradas = arquivosDoCodigo('src')
      .filter((a) => /\.tsx?$/.test(a) && !a.includes('.test.'))
      .flatMap((a) => leituras(readFileSync(a, 'utf8')).map((l) => `${a}: ${l}`));
    expect(erradas).toEqual([]);
  });
});
