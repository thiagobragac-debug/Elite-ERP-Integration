import { readFileSync } from 'node:fs';
import ts from 'typescript';
import { describe, expect, it } from 'vitest';
import { arquivosDoCodigo } from '../arquivosDoCodigo';
import { CARTOES_DA_TELA } from '../../constants/cartoesDaTela';
import { cartoesFixos } from '../../components/Cards/cartaoSemDados';

/**
 * Padrão dos cartões de indicador (docs/padrao-indicadores.md): toda tela que mostra indicadores
 * mostra 4, com a mesma largura e a mesma altura. A medida mora só em src/styles/indicadores.css.
 */
const UNICO_CSS = 'src/styles/indicadores.css';
const ler = (a: string) => readFileSync(a, 'utf8').replace(/\r\n/g, '\n');
const abrir = (a: string, texto = ler(a)) =>
  ts.createSourceFile(a, texto, ts.ScriptTarget.Latest, true, ts.ScriptKind.TSX);
const visitar = (no: ts.Node, fn: (n: ts.Node) => void) => {
  fn(no);
  ts.forEachChild(no, (f) => visitar(f, fn));
};
const linha = (n: ts.Node) =>
  n.getSourceFile().getLineAndCharacterOfPosition(n.getStart()).line + 1;

/** Listas de cartões escritas no código: objetos com rótulo e valor, mais cor ou minigráfico. */
const listasDeCartoes = (fonte: ts.SourceFile) => {
  const achadas: { linha: number; total: number }[] = [];
  const nomes = (o: ts.ObjectLiteralExpression) => o.properties.map((p) => p.name?.getText());
  const ehCartao = (e: ts.Node) =>
    ts.isObjectLiteralExpression(e) &&
    ['label', 'value'].every((k) => nomes(e).includes(k)) &&
    nomes(e).some((k) => k === 'color' || k === 'sparkline');
  visitar(fonte, (n) => {
    if (ts.isArrayLiteralExpression(n) && n.elements.filter(ehCartao).length > 1) {
      achadas.push({ linha: linha(n), total: n.elements.length });
    }
  });
  return achadas;
};

/** Grades com os cartões escritos um a um, sem lista. */
const gradesEscritas = (fonte: ts.SourceFile) => {
  const achadas: { linha: number; total: number }[] = [];
  visitar(fonte, (n) => {
    if (
      ts.isJsxElement(n) &&
      /className="next-gen-kpi-grid"/.test(n.openingElement.getText()) &&
      n.children.every((c) => ts.isJsxText(c) || ts.isJsxSelfClosingElement(c))
    ) {
      achadas.push({ linha: linha(n), total: n.children.filter((c) => !ts.isJsxText(c)).length });
    }
  });
  return achadas;
};

// Listas que não são a linha de cartões de uma tela: resumo dentro de formulário, gaveta ou janela,
// e o painel do rebanho, que junta custo e margem numa lista e corta em 4 na própria tela.
const FORA_DA_REGRA =
  /^src\/components\/(Forms|Modals)\/|SystemAuditDrawer|Bovinocultura\/LivestockDashboard\.tsx$/;

const telas = arquivosDoCodigo('src').filter((a) => !FORA_DA_REGRA.test(a));

describe('os 4 cartões ficam fixos, com ou sem dados', () => {
  const handlers = arquivosDoCodigo('src/hooks/report-handlers')
    .filter((a) => !a.includes('.test.'))
    .map(ler)
    .join('\n');
  const relatorios = telas.flatMap((a) =>
    [...ler(a).matchAll(/useReportData\(\s*'([\w-]+)'/g)].map((m) => m[1])
  );

  it('toda tela com relatório tem os 4 rótulos fixos, iguais aos do handler', () => {
    expect(relatorios.length).toBeGreaterThan(10);
    for (const id of relatorios) {
      const rotulos = (CARTOES_DA_TELA[id] ?? []).map((c) => c.label);
      expect(rotulos, id).toHaveLength(4);
      expect(new Set(rotulos).size, id).toBe(4);
      rotulos.forEach((r) => expect(handlers, `${id}: ${r}`).toContain(`'${r}'`));
    }
  });

  it('sem dados ou com falha os cartões continuam na tela, com "---"', () => {
    for (const falhou of [false, true]) {
      const cartoes = cartoesFixos<Record<string, unknown>>('animais', [], falhou);
      expect(cartoes.map((c) => c.value)).toEqual(['---', '---', '---', '---']);
      expect(cartoes[0].change).toBe(falhou ? 'Não foi possível carregar' : 'Sem dados');
    }
    const comNumero = [{ label: 'Total Rebanho', value: 508 }];
    expect(cartoesFixos('animais', comNumero, false)).toBe(comNumero);
  });

  it('nenhuma tela começa com a lista de cartões vazia', () => {
    const errados = telas.filter((a) =>
      /\[\w*[sS]tats, set\w*[sS]tats\] = useState(?:<[^=]*>)?\(\[\]\)/.test(ler(a))
    );
    expect(errados).toEqual([]);
  });

  it('a grade só depende dos dados quando a linha vazia ocupa o lugar', () => {
    const errados = telas.filter((a) => {
      const texto = ler(a);
      const condicional =
        /\{(?:[^{}\n]*&& \()\n\s*(?:<>\s*)?(?:\{[^{}]*\}\s*)?<div className="next-gen-kpi-grid"/.test(
          texto
        );
      return condicional && !texto.includes('<CartoesSemDados');
    });
    expect(errados).toEqual([]);
  });
});

describe('padrão dos cartões de indicador', () => {
  it('a trava enxerga listas e grades com mais ou menos de 4', () => {
    const c = "{ label: 'A', value: 1, color: 'x' }";
    expect(listasDeCartoes(abrir('a.tsx', `const s = [${c}, ${c}, ${c}, ${c}, f()];`))).toEqual([
      { linha: 1, total: 5 },
    ]);
    const grade = '<div className="next-gen-kpi-grid"><A /><A /><A /></div>';
    expect(gradesEscritas(abrir('a.tsx', `const g = ${grade};`))).toEqual([{ linha: 1, total: 3 }]);
  });

  it('toda tela com indicadores mostra exatamente 4', () => {
    const errados = telas.flatMap((a) => {
      const texto = ler(a);
      // só abre o arquivo que pode ter cartão: ler o sistema inteiro pela árvore leva vários segundos
      const temLista =
        /\blabel:/.test(texto) && /\bvalue:/.test(texto) && /\b(color|sparkline):/.test(texto);
      if (!temLista && !texto.includes('next-gen-kpi-grid')) {
        return [];
      }
      const fonte = abrir(a, texto);
      return [...listasDeCartoes(fonte), ...gradesEscritas(fonte)]
        .filter((l) => l.total !== 4)
        .map((l) => `${a}:${l.linha} tem ${l.total}`);
    });
    expect(errados).toEqual([]);
  }, 20_000);

  it('o painel do rebanho corta em 4', () => {
    const fonte = ler('src/pages/Bovinocultura/LivestockDashboard.tsx');
    expect(fonte).toContain('.slice(0, 4)');
    expect(fonte).toContain('cartoesDeCusto.slice(0, custosNoTopo)');
  });

  it('cartão de indicador só aparece dentro da grade padrão', () => {
    const errados = telas.filter((a) => {
      const texto = ler(a);
      return (
        /<TauzeStatCard\b/.test(texto) &&
        !texto.includes('className="next-gen-kpi-grid"') &&
        !a.endsWith('CartaoDeUso.tsx')
      );
    });
    expect(errados).toEqual([]);
  });

  it('nenhuma página muda a grade nem o tamanho do cartão', () => {
    const tamanho =
      /(^|[;\s])(grid-template-columns|grid-auto-rows|display|gap|margin(-\w+)?|(min-|max-)?(height|width)|padding|border-radius)\s*:/;
    const regra = /([^{}]*\.(?:next-gen-kpi-grid|tauze-kpi-card)\b[^{}]*)\{([^}]*)\}/g;
    const errados = arquivosDoCodigo('src', /\.(css|tsx)$/)
      .filter((a) => a !== UNICO_CSS)
      .flatMap((a) => {
        const texto = ler(a);
        if (!/next-gen-kpi-grid|tauze-kpi-card/.test(texto)) {
          return [];
        }
        const redefinidas = [...texto.matchAll(regra)]
          .filter(([, , corpo]) => tamanho.test(corpo))
          .map(([, seletor]) => `${a} ${seletor.trim().split('\n').pop()}`);
        const noLugar = /className="next-gen-kpi-grid"\s+style=/.test(texto) ? [`${a} style`] : [];
        return [...redefinidas, ...noLugar];
      });
    expect(errados).toEqual([]);
  }, 20_000);

  it('o apoio de cada cartão cabe: texto fixo com até 50 letras e sem símbolo', () => {
    const errados = telas.flatMap((a) => {
      const texto = ler(a);
      if (!/\bchange[:=]/.test(texto)) {
        return [];
      }
      const achados: string[] = [];
      visitar(abrir(a, texto), (n) => {
        const ehApoio =
          (ts.isPropertyAssignment(n) || ts.isJsxAttribute(n)) && n.name.getText() === 'change';
        if (!ehApoio || !n.initializer) {
          return;
        }
        visitar(n.initializer, (f) => {
          if (
            ts.isStringLiteral(f) &&
            (f.text.length > 50 || /\p{Extended_Pictographic}|!$/u.test(f.text))
          ) {
            achados.push(`${a}:${linha(f)} ${f.text}`);
          }
        });
      });
      return achados;
    });
    expect(errados, 'encurte: o detalhe vai no subtitle, que aparece ao passar o mouse').toEqual(
      []
    );
  }, 20_000);

  it('todo painel diz de que módulo é, e o caminho usa o nome do menu', () => {
    const errados = telas.filter((a) => {
      const texto = ler(a);
      return (
        /className="page-title">\s*Painel\s*</.test(texto) ||
        (a.startsWith('src/pages/') &&
          /label: '(Estoque & Insumos|Financeiro & Banco|Venda & CRM|Frota & Máquinas|Máquina & Frota)', href/.test(
            texto
          ))
      );
    });
    expect(errados).toEqual([]);
  });

  it('nenhum quadro de números fica acima dos 4 cartões', () => {
    const errados = telas.filter((a) => {
      const texto = ler(a);
      const cartoes = texto.indexOf('className="next-gen-kpi-grid"');
      const apoio = texto.search(/<(NumerosDeApoio|\w+PainelResumo)\b/);
      return cartoes > 0 && apoio > 0 && apoio < cartoes;
    });
    expect(errados).toEqual([]);
  });

  it('o ícone do cartão tem um desenho só, sem anel de progresso', () => {
    expect(ler('src/components/Cards/TauzeStatCard.tsx')).not.toMatch(/ring-fill|<svg/);
  });

  it('o apoio não repete o nome do cartão', () => {
    const raizes = (s: string) =>
      s
        .normalize('NFD')
        .replace(/[\u0300-\u036f]/g, '')
        .toLowerCase()
        .split(/[^a-z]+/)
        .filter((w) => w.length > 3)
        .map((w) => w.slice(0, Math.max(4, w.length - 2)));
    const textos = (n: ts.Node): string[] => {
      if (ts.isStringLiteralLike(n)) {
        return [n.text];
      }
      if (ts.isConditionalExpression(n)) {
        return [...textos(n.whenTrue), ...textos(n.whenFalse)];
      }
      return (ts.isParenthesizedExpression(n) || ts.isJsxExpression(n)) && n.expression
        ? textos(n.expression)
        : [];
    };
    // "Sem pesagens" num cartão vazio diz o que falta: não é repetição.
    const DIZ_O_QUE_FALTA = /^(sem|nenhum|nada|ainda|não)/i;
    const errados = telas.flatMap((a) => {
      const texto = ler(a);
      if (!/\bchange[:=]/.test(texto)) {
        return [];
      }
      const achados: string[] = [];
      visitar(abrir(a, texto), (n) => {
        if (!ts.isObjectLiteralExpression(n) && !ts.isJsxAttributes(n)) {
          return;
        }
        const campo = (nome: string) => {
          const p = [...n.properties].find((x) => x.name?.getText() === nome);
          return p && (ts.isPropertyAssignment(p) || ts.isJsxAttribute(p)) ? p.initializer : null;
        };
        const [nome, apoio] = [campo('label'), campo('change')];
        if (!nome || !apoio) {
          return;
        }
        for (const rotulo of textos(nome)) {
          for (const frase of textos(apoio)) {
            const doNome = raizes(rotulo);
            const daFrase = raizes(frase);
            const repete = daFrase.every((x) =>
              doNome.some((y) => x.startsWith(y) || y.startsWith(x))
            );
            if (daFrase.length > 0 && repete && !DIZ_O_QUE_FALTA.test(frase)) {
              achados.push(`${a}:${linha(apoio)} ${rotulo} | ${frase}`);
            }
          }
        }
      });
      return achados;
    });
    expect(errados, 'diga algo que o nome do cartão não diz').toEqual([]);
  }, 20_000);

  it('a medida única é 4 colunas iguais e altura fixa', () => {
    const css = ler(UNICO_CSS);
    expect(css).toMatch(/\.next-gen-kpi-grid \{[^}]*repeat\(4, minmax\(0, 1fr\)\)/);
    expect(css).toMatch(/\.next-gen-kpi-grid \{[^}]*grid-auto-rows: var\(--kpi-altura\)/);
    expect(css).toMatch(/\.tauze-kpi-card \{[^}]*\n {2}height: var\(--kpi-altura\)/);
  });

  it('o apoio fica à frente do número, e o número cede letra para ele caber', () => {
    expect(ler(UNICO_CSS)).toMatch(/\.kpi-value-tauze \{[^}]*var\(--kpi-apoio, 0px\)/);
    expect(ler(UNICO_CSS)).toMatch(
      /\.kpi-text-info \{[^}]*flex-wrap: wrap;[^}]*align-items: center;/
    );
    const cartao = ler('src/components/Cards/TauzeStatCard.tsx');
    const meio = cartao.slice(
      cartao.indexOf('"kpi-text-info"'),
      cartao.indexOf('kpi-custom-content')
    );
    expect(meio).toMatch(/kpi-value-tauze[\s\S]*kpi-unidade[\s\S]*kpi-fatos[\s\S]*kpi-apoio/);
  });

  it('ícone, número, apoio na linha de baixo e barras cabem na altura do cartão', () => {
    const css = ler(UNICO_CSS);
    const regra = (seletor: string) =>
      css.match(new RegExp(`\\n\\${seletor} \\{([^}]*)\\}`))?.[1] ?? '';
    const medida = (seletor: string, nome: string) =>
      Number(regra(seletor).match(new RegExp(`(?:^|\\n) *${nome}: ([\\d.]+)`))?.[1]);

    const cartao =
      2 + 2 * medida('.tauze-kpi-card', 'padding') + 2 * medida('.tauze-kpi-card', 'gap');
    // Pior caso no cartão estreito: o apoio não cabe à frente e desce, em até 2 linhas.
    const frase = 2 * medida('.kpi-apoio', 'font-size') * medida('.kpi-apoio', 'line-height');
    const colunas =
      medida('.kpi-fatos b', 'font-size') * medida('.kpi-fatos b', 'line-height') +
      medida('.kpi-fatos small', 'font-size') * medida('.kpi-fatos small', 'line-height');
    // 1rem do sistema: a porcentagem do html sobre 16 px
    const rem =
      (Number(/html \{\s*font-size: ([\d.]+)%/.exec(ler('src/index.css'))?.[1]) * 16) / 100;
    expect(rem).toBeGreaterThan(10);
    const conteudo = (letraDoValor: number) =>
      cartao +
      medida('.kpi-icone', 'height') +
      letraDoValor * rem * medida('.kpi-value-tauze', 'line-height') +
      medida('.kpi-text-info', 'gap') +
      Math.max(frase, colunas) +
      medida('.kpi-footer-tauze', 'min-height');

    const alturas = [...css.matchAll(/--kpi-altura: (\d+)px/g)].map((m) => Number(m[1]));
    const letras = [...css.matchAll(/--kpi-fonte-valor: ([\d.]+)rem/g)].map((m) => Number(m[1]));
    expect(alturas).toHaveLength(2);
    alturas.forEach((altura, i) => expect(conteudo(letras[i])).toBeLessThanOrEqual(altura + 0.5));

    // As barras crescem com a sobra: altura fixa traria de volta o vão embaixo do número.
    expect(regra('.kpi-footer-tauze')).toMatch(/flex: 1 0 auto/);
    expect(ler('src/components/Cards/TauzeStatCard.tsx')).toContain('className="kpi-barras"');
  });
});
