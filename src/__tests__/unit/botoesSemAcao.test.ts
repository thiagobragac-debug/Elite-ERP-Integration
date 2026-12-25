import { globSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import ts from 'typescript';
import { describe, expect, it } from 'vitest';

/**
 * Botão que não faz nada: `<button>` sem ação, fora de formulário e sem repasse de propriedades.
 * Três ficaram anos no painel de Compras porque nenhum teste clicava neles.
 */
const RAIZ = resolve(__dirname, '../../..');
const ACOES = /^(on(Click|MouseDown|PointerDown|TouchStart|KeyDown)|form|popoverTarget)$/;

function botoesMortos(arquivo: string): string[] {
  const texto = readFileSync(resolve(RAIZ, arquivo), 'utf8');
  const fonte = ts.createSourceFile(
    arquivo,
    texto,
    ts.ScriptTarget.Latest,
    true,
    ts.ScriptKind.TSX
  );
  const achados: string[] = [];
  const visita = (no: ts.Node, emForm: boolean) => {
    let dentro = emForm;
    if (ts.isJsxElement(no) || ts.isJsxSelfClosingElement(no)) {
      const abre = ts.isJsxElement(no) ? no.openingElement : no;
      const nome = abre.tagName.getText();
      dentro = emForm || nome === 'form';
      if (nome === 'button') {
        const props = abre.attributes.properties;
        const repassa = props.some((p) => ts.isJsxSpreadAttribute(p));
        const age = props.some((p) => ts.isJsxAttribute(p) && ACOES.test(p.name.getText()));
        const tipo = props.find((p) => ts.isJsxAttribute(p) && p.name.getText() === 'type');
        const envia = tipo ? /submit|reset/.test(tipo.getText()) : emForm;
        const desligado = props.some(
          (p) => ts.isJsxAttribute(p) && p.name.getText() === 'disabled' && !p.initializer
        );
        if (!repassa && !age && !envia && !desligado) {
          const linha = fonte.getLineAndCharacterOfPosition(no.getStart()).line + 1;
          achados.push(`${arquivo.replace(/\\/g, '/')}:${linha}`);
        }
      }
    }
    ts.forEachChild(no, (f) => visita(f, dentro));
  };
  visita(fonte, false);
  return achados;
}

describe('botões do sistema', () => {
  it('todo botão faz alguma coisa', { timeout: 60_000 }, () => {
    const arquivos = globSync('src/**/*.tsx', { cwd: RAIZ }).filter((a) => !/\.test\.tsx$/.test(a));
    expect(arquivos.length).toBeGreaterThan(200);
    expect(arquivos.flatMap(botoesMortos)).toEqual([]);
  });
});
