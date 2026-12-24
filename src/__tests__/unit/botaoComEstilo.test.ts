import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { arquivosDoCodigo } from '../arquivosDoCodigo';

const folhas = (pasta: string): string[] =>
  readdirSync(pasta, { withFileTypes: true }).flatMap((e) => {
    const caminho = join(pasta, e.name);
    if (e.isDirectory()) {
      return folhas(caminho);
    }
    return e.name.endsWith('.css') ? [caminho] : [];
  });

/**
 * "Aceitar" e "Recusar" do convite usavam `btn-primary`, que não existe no estilo do sistema: o botão saía sem
 * fundo e com o texto da cor da página. Um botão cujas classes não existem em lugar nenhum reprova aqui.
 */
describe('botão com estilo', () => {
  it('todo botão tem ao menos uma classe que existe', () => {
    const telas = arquivosDoCodigo('src').filter(
      (a) => a.endsWith('.tsx') && !a.includes('.test.')
    );
    const textos = telas.map((a) => [a, readFileSync(a, 'utf8')] as const);
    const estilos = [
      ...folhas('src').map((a) => readFileSync(a, 'utf8')),
      // estilo escrito dentro da própria tela (<style>{`...`}</style>)
      ...textos.map(([, t]) => t),
    ].join('\n');
    const existentes = new Set(
      [...estilos.matchAll(/\.([a-zA-Z][\w-]*)(?=[\s,:.{[>+~)])/g)].map((m) => m[1])
    );
    const erradas = textos.flatMap(([a, t]) =>
      [...t.matchAll(/<button\b[^>]*?className="([^"]+)"(?![^>]*style=)/g)]
        .filter(
          ([, classes]) =>
            classes !== 'pendencias-envio-abrir' &&
            !classes.split(/\s+/).some((c) => existentes.has(c))
        )
        .map(([, classes]) => `${a.replace(/\\/g, '/')}: ${classes}`)
    );
    expect([...new Set(erradas)]).toEqual([]);
  });
});
