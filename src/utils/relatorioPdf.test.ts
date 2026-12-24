import { inflateSync } from 'node:zlib';
import { describe, expect, it, vi } from 'vitest';
import type { ColunaRelatorio } from '../types/reports';
import {
  colunasNumericas,
  linhaDeTotais,
  montarRelatorioPdf,
  textoDaCelula,
  textoSimples,
  type DocumentoRelatorio,
} from './relatorioPdf';

vi.setConfig({ testTimeout: 30000 });

const colunas: ColunaRelatorio[] = [
  { header: 'Brinco', accessor: 'brinco' },
  {
    header: 'Cabeças',
    accessor: 'cabecas',
    soma: { de: (l) => l.cabecas, como: (n) => String(n) },
  },
];
const linhas = Array.from({ length: 150 }, (_, i) => ({ brinco: `BR${i + 1}`, cabecas: 1 }));
const documento = (extra: Partial<DocumentoRelatorio> = {}): DocumentoRelatorio => ({
  titulo: 'Inventário por Categoria',
  empresa: { nome: 'Agropecuária São João', documento: '12.345.678/0001-90' },
  fazenda: 'Santa Rita · IE 123 · Uberaba/MG',
  periodo: 'Posição em 30/11/2026',
  filtros: ['Lote: Engorda'],
  resumo: [{ rotulo: 'Cabeças', valor: '150' }],
  colunas,
  linhas,
  avisos: ['2 sem peso'],
  usuario: 'Maria',
  emitidoEm: new Date('2026-12-01T12:00:00Z'),
  ...extra,
});

/** Texto escrito no PDF: só existe se for texto de verdade (imagem não teria nenhum). */
async function lerTexto(d: DocumentoRelatorio) {
  const pdf = await montarRelatorioPdf(d);
  const bytes = await new Promise<Buffer>((ok) => {
    const leitor = new FileReader();
    leitor.onload = () => ok(Buffer.from(leitor.result as ArrayBuffer));
    leitor.readAsArrayBuffer(pdf);
  });
  const bruto = bytes.toString('latin1');
  let texto = '';
  for (const m of bruto.matchAll(/stream\r?\n/g)) {
    const ini = m.index + m[0].length;
    try {
      const pagina = inflateSync(bytes.subarray(ini, bruto.indexOf('endstream', ini)));
      texto += [...pagina.toString('latin1').matchAll(/\(((?:\\.|[^\\)])*)\) Tj/g)]
        .map((t) => t[1])
        .join('\n');
    } catch {
      // fluxo que não é página
    }
  }
  return { texto, imagens: (bruto.match(/\/Subtype \/Image/g) ?? []).length };
}

describe('PDF dos relatórios (REL-02, REL-04)', () => {
  it('tem texto selecionável, páginas numeradas, emitente, fazenda, período, filtro e total', async () => {
    const { texto, imagens } = await lerTexto(documento());
    expect(imagens).toBe(0);
    for (const t of [
      'Agropecuária São João',
      'CNPJ/CPF 12.345.678/0001-90',
      'Santa Rita',
      'Uberaba/MG',
      'Posição em 30/11/2026',
      'Lote: Engorda',
      'BR1\n',
      'BR150',
      'Total\n150',
      'por Maria',
      '2 sem peso',
    ]) {
      expect(texto).toContain(t);
    }
    const total = Number(/Página 1 de (\d+)/.exec(texto)?.[1]);
    expect(total).toBeGreaterThan(1);
    expect(texto).toContain(`Página ${total} de ${total}`);
    // cabeçalho da tabela repetido em cada página
    expect(texto.split('Brinco').length - 1).toBe(total);
  });
  it('valor em reais não quebra de linha, mesmo com descrição comprida ao lado', async () => {
    const { texto } = await lerTexto(
      documento({
        colunas: [
          { header: 'Descrição', accessor: 'd' },
          { header: 'Categoria', accessor: 'c' },
          { header: 'Valor', accessor: 'v', align: 'right' },
        ],
        linhas: [
          { d: 'Recebimento de venda de animais '.repeat(12), c: 'Venda', v: 'R$ 1.000,00' },
        ],
      })
    );
    expect(texto).toContain('R$ 1.000,00');
  });
  it('arquivo cortado não mostra total', async () => {
    expect((await lerTexto(documento({ incompleto: true }))).texto).not.toContain('Total\n');
  });
  it('zero é zero, vazio é vazio, e emoji não vira caractere quebrado', () => {
    expect(textoDaCelula({ header: 'x', accessor: 'v' }, { v: 0 })).toBe('0');
    expect(textoDaCelula({ header: 'x', accessor: 'v' }, { v: null })).toBe('');
    expect(textoSimples('Vencida 🔴')).toBe('Vencida');
    expect(textoSimples('−5\u00a0kg')).toBe('-5 kg');
  });
  it('número à direita, texto à esquerda, e total só onde soma', () => {
    const c = ['a', 'b', 'c'].map((h) => ({ header: h, accessor: h }));
    expect(
      colunasNumericas(c, [
        ['R$ 1.200,50', 'Boi 12', '---'],
        ['-3,2 kg', 'x', ''],
      ])
    ).toEqual([true, false, false]);
    expect(linhaDeTotais(c, [])).toBeNull();
  });
});
