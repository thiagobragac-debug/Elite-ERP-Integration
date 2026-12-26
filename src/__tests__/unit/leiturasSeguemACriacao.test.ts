import { readdirSync, readFileSync } from 'node:fs';
import { join, relative } from 'node:path';
import ts from 'typescript';
import { describe, expect, it } from 'vitest';

/**
 * Trava: tela, janela ou relatório do Rebanho que lê animais ou lotes sem passar pela criação aberta mistura boi com
 * ovelha na lista e na média. Quem lê um registro já escolhido (pelo id, pelo lote, pelo animal) não precisa.
 */
const TABELAS = new Set([
  'animais',
  'lotes',
  'pesagens',
  'confinamento',
  'eventos_reprodutivos',
  'romaneios',
  'vw_animais_metricas_dashboard',
]);
const PASTAS = [
  'src/pages/Bovinocultura',
  'src/components/Forms',
  'src/components/Modals',
  'src/hooks/report-handlers',
];
const SEGUE =
  /soDaEspecie|daMesmaEspecie|idsDaEspecie|especie_id\.eq|'especie_id', ESPECIE_DO_CADASTRO/;
const JA_ESCOLHIDO =
  /\.(eq|in)\(\s*'(id|lote_id|animal_id|pasto_id|dieta_id|lote_compra_id|parto_evento_id|animais\.lote_id|brinco)'/;
const GRAVA = /\.(insert|update|upsert|delete)\(/;

/** Leituras que são de todas as criações de propósito. O número trava também uma leitura nova no mesmo arquivo. */
const DE_TODAS: Record<string, { quantas: number; porque: string }> = {
  'pages/Bovinocultura/AnimalDetail.tsx': { quantas: 1, porque: 'crias da matriz aberta' },
  'pages/Bovinocultura/ConfinementManagement.tsx': {
    quantas: 1,
    porque: 'nome de curral repetido',
  },
  'pages/Bovinocultura/ModoCampo.tsx': { quantas: 2, porque: 'o campo procura em toda a fazenda' },
  'pages/Bovinocultura/PurchaseManagement/components/PurchaseForm.tsx': {
    quantas: 2,
    porque: 'brinco repetido; os lotes são filtrados na lista exibida',
  },
  'components/Forms/AnimalForm.tsx': { quantas: 1, porque: 'brinco repetido' },
  'components/Forms/AssignToPastoForm.tsx': { quantas: 1, porque: 'o pasto mistura criações' },
  'components/Forms/BatchFeedForm.tsx': { quantas: 2, porque: 'mapa de apoio, lido pelo lote' },
  'components/Forms/LotForm.tsx': { quantas: 1, porque: 'nome de lote repetido' },
  'components/Forms/MovementForm.tsx': { quantas: 2, porque: 'estoque é da fazenda inteira' },
  'components/Forms/OutputInvoiceForm.tsx': { quantas: 1, porque: 'nota fiscal é da empresa' },
  'components/Forms/TransactionForm.tsx': { quantas: 1, porque: 'financeiro é da fazenda inteira' },
  'components/Modals/AnimalListModal.tsx': { quantas: 1, porque: 'animais de um lote ou pasto' },
  'hooks/report-handlers/livestockOverview.ts': {
    quantas: 2,
    porque: 'contagem com .eq próprio; reprodutivos filtrados depois de lidos',
  },
};

const arquivos = (pasta: string): string[] =>
  readdirSync(pasta, { withFileTypes: true }).flatMap((e) => {
    const caminho = join(pasta, e.name);
    if (e.isDirectory()) {
      return arquivos(caminho);
    }
    return /\.tsx?$/.test(e.name) && !/\.test\./.test(e.name) ? [caminho] : [];
  });

/** Leituras do arquivo que não passam pela criação: "linha tabela". */
export const leiturasSemCriacao = (texto: string): string[] => {
  const fonte = ts.createSourceFile(
    'x.tsx',
    texto,
    ts.ScriptTarget.Latest,
    true,
    ts.ScriptKind.TSX
  );
  const achadas: string[] = [];
  const visitar = (no: ts.Node) => {
    if (
      ts.isCallExpression(no) &&
      ts.isPropertyAccessExpression(no.expression) &&
      no.expression.name.text === 'from' &&
      no.arguments.length === 1 &&
      ts.isStringLiteral(no.arguments[0]) &&
      TABELAS.has(no.arguments[0].text)
    ) {
      let consulta: ts.Node = no;
      while (
        ts.isPropertyAccessExpression(consulta.parent) ||
        (ts.isCallExpression(consulta.parent) && consulta.parent.expression === consulta)
      ) {
        consulta = consulta.parent;
      }
      let funcao: ts.Node = no;
      while (
        funcao.parent &&
        !(
          ts.isFunctionLike(funcao) &&
          'body' in funcao &&
          funcao.body &&
          ts.isBlock(funcao.body as ts.Node)
        )
      ) {
        funcao = funcao.parent;
      }
      const cadeia = consulta.getText(fonte);
      if (!GRAVA.test(cadeia) && !JA_ESCOLHIDO.test(cadeia) && !SEGUE.test(funcao.getText(fonte))) {
        const linha = fonte.getLineAndCharacterOfPosition(no.getStart(fonte)).line + 1;
        achadas.push(`${linha} ${no.arguments[0].text}`);
      }
    }
    ts.forEachChild(no, visitar);
  };
  visitar(fonte);
  return achadas;
};

describe('leituras do Rebanho seguem a criação aberta', () => {
  it('nenhuma tela nova lê animais ou lotes de todas as criações sem dizer por quê', () => {
    const fora = PASTAS.flatMap((p) => arquivos(p)).flatMap((caminho) => {
      const achadas = leiturasSemCriacao(readFileSync(caminho, 'utf8'));
      const nome = relative('src', caminho).replace(/\\/g, '/');
      return achadas.length === (DE_TODAS[nome]?.quantas ?? 0)
        ? []
        : [`${nome}: ${achadas.join(', ')}`];
    });
    expect(fora).toEqual([]);
  });

  it('a trava reconhece a tela esquecida, a que filtra e a que já escolheu o registro', () => {
    const ler = (corpo: string) => leiturasSemCriacao(`const f = async () => { ${corpo} };`);
    expect(ler(`await supabase.from('animais').select('id').eq('tenant_id', t);`)).toHaveLength(1);
    expect(ler(`await soDaEspecie(supabase.from('animais').select('id'), e);`)).toHaveLength(0);
    expect(ler(`await supabase.from('animais').select('id').eq('lote_id', l);`)).toHaveLength(0);
    expect(ler(`await supabase.from('animais').update({ a: 1 }).eq('tenant_id', t);`)).toHaveLength(
      0
    );
  });
});
