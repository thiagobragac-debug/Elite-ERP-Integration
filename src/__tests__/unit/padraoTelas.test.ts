import { existsSync, readFileSync } from 'node:fs';
import { posix } from 'node:path';
import ts from 'typescript';
import { describe, expect, it } from 'vitest';
import { arquivosDoCodigo } from '../arquivosDoCodigo';

/**
 * Padrão das telas (docs/padrao-telas.md): cabeçalho, barra de filtros, cartão de lista e paginação têm um
 * desenho só. O CSS de uma página continua valendo depois que se sai dela, então uma redefinição local
 * muda o formato das outras telas conforme a ordem em que são abertas.
 */
const UNICO_CSS = 'src/styles/telas.css';
const CELULAR = 'src/styles/mobile.css';
const ler = (a: string) => readFileSync(a, 'utf8').replace(/\r\n/g, '\n');

const CLASSES = [
  'page-header',
  'page-title',
  'page-subtitle',
  'page-actions',
  'management-content',
  'tauze-controls-row',
  'tauze-tab-group',
  'tauze-tab-item',
  'tauze-search-wrapper',
  'tauze-search-input',
  'tauze-filter-group',
  'view-mode-toggle',
  'view-btn',
  'icon-btn-secondary',
  'cartoes-lista',
  'cartao-lista',
  'cartao-novo',
  'card-left-section',
  'card-main-content',
  'card-bottom-actions',
  'card-header-info',
  'action-icon-btn',
  'action-dot',
  'modern-actions',
  'status-pill',
  'meta-item',
];
/** Contextos próprios: modo TV, janela, impressão e o quadro interno do fluxo de caixa. */
const CONTEXTO = /\.tv-mode|tauze-modal-header|cash-flow-page \.management-content/;

/** Seletores que começam regra em um CSS ou nos blocos <style> de um componente. */
const seletoresDe = (arquivo: string, texto = ler(arquivo)) => {
  const css = arquivo.endsWith('.css')
    ? texto
    : [...texto.matchAll(/<style[^>]*>\{`([\s\S]*?)`\}<\/style>/g)].map((m) => m[1]).join('\n');
  return [...css.replace(/\/\*[\s\S]*?\*\//g, '').matchAll(/(?:^|[{};])\s*([^{};@]+)\{/g)].flatMap(
    (m) => m[1].split(',').map((s) => s.trim().replace(/\s+/g, ' '))
  );
};
const redefine = (seletor: string) =>
  !CONTEXTO.test(seletor) && CLASSES.some((c) => new RegExp(`\\.${c}(?![\\w-])`).test(seletor));

const css = arquivosDoCodigo('src', /\.css$/);
const telas = arquivosDoCodigo('src', /\.tsx$/).filter((a) => !/\.test\.tsx$/.test(a));

describe('padrão das telas', () => {
  it('a leitura dos seletores reconhece as formas usadas no projeto', () => {
    expect(seletoresDe('x.css', '@media (max-width: 9px) { .a, .b .c { gap: 1px } }')).toEqual([
      '.a',
      '.b .c',
    ]);
    expect(seletoresDe('x.tsx', '<style>{`.status-pill.x { color: red }`}</style>')).toEqual([
      '.status-pill.x',
    ]);
    expect(redefine('.fuel-page .page-title')).toBe(true);
    expect(redefine('.page-title-extra')).toBe(false);
  });

  it('só telas.css (e o ajuste de celular) define a moldura', () => {
    expect(css.length).toBeGreaterThan(10);
    const fora = [...css, ...telas]
      .map((a) => a.replace(/\\/g, '/'))
      .filter((a) => a !== UNICO_CSS && a !== CELULAR)
      .flatMap((a) =>
        seletoresDe(a)
          .filter(redefine)
          .map((s) => `${a}: ${s}`)
      );
    expect(fora, 'use as classes de src/styles/telas.css sem redefinir').toEqual([]);
  });

  it('todo cartão de lista usa a mesma classe e a mesma medida', () => {
    const problemas = telas.flatMap((a) => {
      const t = ler(a);
      const achados: string[] = [];
      // quadros que não são cartão de lista: preço de plano, alerta, anomalia, cota
      // nomes antigos, um por tela, e grade ou cartão com medida própria
      if (
        /["'`\s](?!(pricing|alert|remediation|item|anomaly|quota)-)[a-z]+-(cards-grid|card-premium)(?![\w-])/.test(
          t
        )
      ) {
        achados.push('nome próprio de grade ou de cartão');
      }
      for (const [tag] of t.matchAll(
        /<(?:div|button|motion\.div)\b(?:[^>{]|\{(?:[^{}]|\{[^{}]*\})*\})*>/g
      )) {
        if (
          /(cartoes-lista|cartao-lista|cartao-novo)(?![\w-])/.test(tag) &&
          /\b(width|height|minHeight|maxWidth|padding|gridTemplateColumns|gap)\s*:/.test(tag)
        ) {
          achados.push('medida em style');
        }
      }
      return achados.map((p) => `${a}: ${p}`);
    });
    expect(problemas).toEqual([]);
    expect(ler(UNICO_CSS)).toMatch(/--cartao-altura: 226px/);
  });

  it('o cartão de lista cresce com o conteúdo: altura fixa cortava situação, avisos e rodapé', () => {
    const css = ler(UNICO_CSS);
    expect(css).toMatch(/\.cartoes-lista \{[^}]*grid-auto-rows: 1fr;/);
    expect(css).toMatch(/\.cartao-lista \{[^}]*min-height: var\(--cartao-altura\)/);
    const regra =
      /([^{}]*\.(?:cartoes-lista|cartao-lista|card-main-content|cartao-novo)(?:[.:][^\s{}]*)?\s*)\{([^}]*)\}/g;
    const fixas = arquivosDoCodigo('src', /\.(css|tsx)$/).flatMap((a) => {
      const texto = ler(a);
      if (!/cartoes-lista|cartao-lista|card-main-content|cartao-novo/.test(texto)) {
        return [];
      }
      return [...texto.replace(/\/\*[\s\S]*?\*\//g, '').matchAll(regra)]
        .filter(([, , corpo]) =>
          /(^|[;\s])((max-)?height|grid-auto-rows)\s*:\s*(var|\d+(\.\d+)?(px|rem|em|vh))/.test(
            corpo
          )
        )
        .map(([, seletor]) => `${a}: ${seletor.trim()}`);
    });
    expect(fixas).toEqual([]);
  });

  it('o nome do cartão fica em uma linha: quebrar deixava um cartão mais alto que os outros', () => {
    const css = ler(UNICO_CSS);
    expect(css).toMatch(
      /\.cartao-lista h3 \{[^}]*text-overflow: ellipsis;[^}]*white-space: nowrap;/
    );
    expect(css).not.toMatch(/\.card-header-info \{[^}]*flex-wrap/);
    // nome cortado precisa aparecer inteiro ao passar o mouse
    const semTitulo = telas.filter((a) => {
      const t = ler(a);
      return (
        /cartao-lista/.test(t) &&
        [
          ...t.matchAll(
            /<h3((?:[^>{]|\{(?:[^{}]|\{[^{}]*\})*\})*)>\s*\{[\w.]+(?: \|\| [\w.]+)*\}\s*<\/h3>/g
          ),
        ].some(([tag, atributos]) => !/title=/.test(atributos) && !/\{vazio/.test(tag))
      );
    });
    expect(semTitulo).toEqual([]);
  });

  it('a paginação é sempre o componente Paginacao', () => {
    const proprias = telas.filter(
      (a) => !/Paginacao\.tsx$/.test(a) && /className="(table-pagination|page-btn)/.test(ler(a))
    );
    expect(proprias).toEqual([]);
  });

  /**
   * Filtro é o campo que muda o que a tela mostra: busca, data, escolha ou marcação ligada a um estado
   * simples. Fica fora: formulário, janela, tabela, campo de cadastro e telas de configuração e de campo.
   */
  it('nenhum filtro fica fora da barra de filtros', () => {
    const FORA =
      /Modal|Form|Campo|Settings|Config|Onboarding|Profile|Perfil|Auth|Login|Public|Reports|Branding|ContabilidadeExport|SaldoInicial|EtapaCondicao|MarketB3Calculator|Reset|Register|Convite|Import|Wizard|Integra/;
    // campos de lançamento escritos na própria tela, sem <form>
    const LANCAMENTO =
      /(EstoqueParametrosTab|PeriodManagementTab|RequisicoesMateriais|AlcadaModelos|DieselReceiptPanel|MachineLubricants|MachineOccurrences|PlannedOperations|HedgePosicoes|NotaDocumentoModais|FonteCotacoesCard)\.tsx$/;
    const DENTRO = /tauze-controls-row/;
    const EXCETO = /modal|overlay|drawer|cartao-lista|form-/;
    const soltos = telas
      .map((a) => a.replace(/\\/g, '/'))
      .filter((a) => a.startsWith('src/pages/') && !FORA.test(a) && !LANCAMENTO.test(a))
      .flatMap((a) => {
        const texto = ler(a);
        if (!/<select|<DateInput|type="(?:date|checkbox)"|tauze-search-input/.test(texto)) {
          return [];
        }
        const fonte = ts.createSourceFile(
          a,
          texto,
          ts.ScriptTarget.Latest,
          true,
          ts.ScriptKind.TSX
        );
        const achados: string[] = [];
        const andar = (n: ts.Node, coberto: boolean) => {
          let dentro = coberto;
          const abertura = ts.isJsxElement(n)
            ? n.openingElement
            : ts.isJsxSelfClosingElement(n)
              ? n
              : null;
          if (abertura) {
            const tag = abertura.tagName.getText();
            const fonteDaTag = abertura.getText();
            const classe = fonteDaTag.match(/className=(?:"[^"]*"|\{`[^`]*`)/)?.[0] ?? '';
            dentro ||=
              DENTRO.test(classe) ||
              EXCETO.test(classe) ||
              /^(form|table)$|Modal|Panel$|Drawer|Dialog|Table$/.test(tag);
            const campo =
              tag === 'select' ||
              tag === 'DateInput' ||
              /type="(?:date|checkbox)"/.test(fonteDaTag) ||
              /tauze-search-input/.test(classe);
            // estado simples: onChange={(e) => setAlgo(e.target.value)}
            if (
              campo &&
              !dentro &&
              /=>\s*\{?\s*set\w+\(\s*(?:Number\()?e\.target/.test(fonteDaTag)
            ) {
              const { line } = fonte.getLineAndCharacterOfPosition(n.getStart());
              achados.push(`${a}:${line + 1}`);
            }
          }
          ts.forEachChild(n, (f) => andar(f, dentro));
        };
        andar(fonte, false);
        return achados;
      });
    expect(soltos, 'coloque o filtro dentro de <div className="tauze-controls-row">').toEqual([]);
  }, 20_000);

  /**
   * Toda tela aberta pelo menu começa igual: caminho, título e barra. Fica fora o que não é tela de gestão:
   * campo, entrada no sistema, textos legais, Início e a tela de erro de teste.
   */
  it('toda tela do menu tem o cabeçalho padrão, sem margem própria', () => {
    const FORA =
      /ModoCampo|CampoFrota|\/(Auth|Legal|Onboarding|Inicio|Public)\/|SentryErrorTest|SaaSLayout/;
    const abertas = new Set(
      [...arquivosDoCodigo('src/routes', /\.tsx$/), 'src/App.tsx'].flatMap((r) => {
        const rota = r.replace(/\\/g, '/');
        return [...ler(rota).matchAll(/import\(\s*'([^']+)'/g)].flatMap((m) => {
          const base = posix.join(posix.dirname(rota), m[1]);
          return [`${base}.tsx`, `${base}/index.tsx`].filter((a) => existsSync(a)).slice(0, 1);
        });
      })
    );
    expect(abertas.size).toBeGreaterThan(50);
    const problemas = [...abertas]
      .filter((a) => !FORA.test(a))
      .flatMap((a) => {
        let texto = ler(a);
        // arquivo de poucas linhas que só repassa para a pasta da tela
        const pasta = a.replace(/\.tsx$/, '');
        const repassada = [`${pasta}/index.tsx`, `${pasta}/${posix.basename(pasta)}.tsx`];
        if (texto.split('\n').length < 15) {
          texto = ler(repassada.find((p) => existsSync(p)) ?? a);
        }
        const falta: string[] = [];
        if (!/<Breadcrumb/.test(texto)) {
          falta.push('caminho no alto (Breadcrumb)');
        }
        if (!/className="page-header"/.test(texto) || !/className="page-title"/.test(texto)) {
          falta.push('page-header com page-title');
        }
        if (
          /className="page-header"\s+style=|animate-slide-up"\s+style=\{\{[^}]*padding/.test(texto)
        ) {
          falta.push('margem própria');
        }
        return falta.map((p) => `${a}: ${p}`);
      });
    expect(problemas).toEqual([]);
  });

  it('exportar é um botão só, com os formatos no menu', () => {
    const soltos = telas.filter((a) =>
      /title="Exportar (CSV|Excel|PDF)"|\/> (CSV|Excel)\n/.test(ler(a))
    );
    expect(soltos, 'use o componente BotaoExportar').toEqual([]);
  });

  it('nenhum link usa o endereço antigo do Rebanho', () => {
    const antigos = telas
      .map((a) => a.replace(/\\/g, '/'))
      .concat(arquivosDoCodigo('src', /\.ts$/).filter((a) => !/\.test\.ts$/.test(a)))
      .filter((a) => !/routes\/BovinoculturaRoutes\.tsx$/.test(a))
      .filter((a) => /['"`]\/bovinocultura/.test(ler(a)));
    expect(antigos, 'o endereço é /rebanho/...').toEqual([]);
  });

  it('os indicadores vêm antes da barra de filtros', () => {
    const invertidas = telas.filter((a) => {
      const t = ler(a);
      // o último return é o da tela; antes dele pode haver pedaços guardados em variáveis
      const tela = t.slice(t.lastIndexOf('className="page-header"'));
      const cartoes = tela.search(/next-gen-kpi-grid|<CartoesSemDados|\{cartoes\}/);
      const barra = tela.search(/className="tauze-controls-row"|\{seletorAba\}/);
      return t.includes('className="page-header"') && cartoes > 0 && barra > 0 && barra < cartoes;
    });
    expect(invertidas).toEqual([]);
  });

  it('toda tabela usa o desenho do sistema', () => {
    // lançamento em grade, comparação de versões da auditoria, site, textos legais e impressão
    const PROPRIAS = /InsumoEntryTable|AuditLog|\/Inicio\/|\/Legal\/|Invoices/;
    const cruas = telas
      .map((a) => a.replace(/\\/g, '/'))
      .filter((a) => !PROPRIAS.test(a))
      .filter((a) =>
        [...ler(a).matchAll(/<table(?=[\s>])[^>]*>/g)].some(
          ([tag]) => !/modern-table|tabela-quadro/.test(tag)
        )
      );
    expect(cruas, 'use ModernTable, TabelaResumo ou className="tabela-quadro"').toEqual([]);
  });

  it('a coluna Ações da lista tem um desenho só e não cobre a coluna do lado', () => {
    const UNICO = 'src/components/DataTable/ModernTable.css';
    const outros = arquivosDoCodigo('src', /\.(css|tsx)$/)
      .map((a) => a.replace(/\\/g, '/'))
      .filter((a) => a !== UNICO && a !== UNICO_CSS)
      .filter((a) => /\.(actions-cell|actions-th|actions-wrapper)\b[^{}]*\{/.test(ler(a)));
    expect(outros, 'a coluna de ações só é desenhada em ModernTable.css e telas.css').toEqual([]);
    const css = ler(UNICO_CSS);
    // seis botões de 34 px com 8 px entre eles ocupavam 284 px e passavam por cima de "Status"
    expect(css).toMatch(
      /\.actions-wrapper :is\(\.action-dot, \.action-icon-btn\) \{\s*width: 30px;/
    );
    expect(css).toMatch(/@container tabela \(max-width: 1100px\)/);
    expect(ler(UNICO)).toContain('container: tabela / inline-size');
    expect(ler('src/components/DataTable/ModernTable.tsx')).toContain('mobileCards = true');
  });

  it('a coluna Ações tem a mesma cor do resto da linha, no título e no corpo', () => {
    const tabela = ler('src/components/DataTable/ModernTable.css');
    const fundo = (seletor: string) =>
      tabela.split(`\n${seletor} {`)[1]?.match(/background: ([^;]+);/)?.[1];
    expect(fundo('.modern-table th')).toBeTruthy();
    expect(fundo('.modern-table th.actions-th')).toBe(fundo('.modern-table th'));
    expect(fundo('.modern-table tbody tr:hover td.actions-cell')).toBe('hsl(var(--bg-main))');
  });

  it('clicar na linha abre o registro: a tabela tem a regra e o botão de editar tem nome', () => {
    expect(ler('src/components/DataTable/ModernTable.tsx')).toContain(': cliqueNaLinha)');
    const semNome = telas
      .filter((a) => /<ModernTable|tabela-quadro/.test(ler(a)))
      .flatMap((a) =>
        [...ler(a).matchAll(/<button\b((?:(?!<button)[\s\S])*?)<\/button>/g)]
          .map((m) => m[1])
          .filter((b) => /<(Edit\d?|Pencil|Eye|SquarePen|PenLine)\b[^>]*\/>\s*$/.test(b))
          .filter((b) => !/title=|aria-label=/.test(b))
          .map(() => a)
      );
    expect(semNome, 'sem title ou aria-label o clique na linha não acha o que abrir').toEqual([]);
    // tabela escrita à mão com botão de editar na linha
    const semRegra = telas.filter((a) =>
      [...ler(a).matchAll(/<table\b([^>]*)>([\s\S]*?)<\/table>/g)].some(
        ([, tag, corpo]) =>
          /tabela-quadro/.test(tag) &&
          /(title|aria-label)=("|\{`)(Editar|Detalhes|Dossiê|Ver )/.test(corpo) &&
          !tag.includes('cliqueNaLinha')
      )
    );
    expect(semRegra, 'espalhe {...cliqueNaLinha} na <table>').toEqual([]);
  });

  it('itens marcados: a barra é sempre a BarraDeSelecao, e só ela tem o desenho', () => {
    const UNICO = 'src/components/DataTable/BarraDeSelecao.';
    const norm = (a: string) => a.replace(/\\/g, '/');
    const outros = arquivosDoCodigo('src', /\.(css|tsx)$/)
      .map(norm)
      .filter((a) => !a.startsWith(UNICO) && !/\.test\.tsx$/.test(a))
      .filter((a) => /barra-selecao|batch-actions-bar/.test(ler(a)));
    expect(outros, 'use <BarraDeSelecao>').toEqual([]);
    // lista que deixa marcar linhas tem de oferecer o que fazer com elas
    const semBarra = telas
      .map(norm)
      .filter((a) => /<ModernTable[\s\S]*?\bselectable\b/.test(ler(a)))
      // a tabela de Contas a Pagar fica em arquivo separado da barra
      .filter((a) => !a.endsWith('AccountsPayable/AccountsTable.tsx'))
      .filter((a) => !ler(a).includes('<BarraDeSelecao'));
    expect(semBarra).toEqual([]);
    expect(ler('src/pages/Finance/AccountsPayable/PaymentModal.tsx')).toContain('<BarraDeSelecao');
  });

  it('painel em etapas usa 220 px na coluna dos passos: é a largura que o celular sabe empilhar', () => {
    const erradas = arquivosDoCodigo('src/components/Forms').filter((a) =>
      [
        ...ler(a).matchAll(
          /width: '(\d+)px',\s*flexShrink: 0,\s*display: 'flex',\s*flexDirection: 'column'/g
        ),
      ].some((m) => m[1] !== '220')
    );
    expect(erradas).toEqual([]);
    expect(ler(CELULAR)).toContain("[style*='width: 220px'][style*='flex-shrink: 0']");
  });

  it('enquanto o módulo abre, a rota mostra a moldura padrão, sem colunas inventadas', () => {
    const rotas = [
      ...arquivosDoCodigo('src/routes', /\.tsx$/),
      ...arquivosDoCodigo('src/components/Guards', /\.tsx$/),
      'src/App.tsx',
    ].filter((a) => /<LoadingSkeleton(\s*\/>|[^>]*variant="(table|chart)")/.test(ler(a)));
    expect(rotas).toEqual([]);
    expect(ler('src/components/Feedback/EsperaDaTela.tsx')).not.toMatch(
      /gridTemplateColumns|<t[hd]\b/
    );
  });
});
