import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { arquivosDoCodigo } from '../arquivosDoCodigo';

/**
 * `toFixed` escreve com ponto ("1.51 kg"). Na tela use `decimal()` de utils/format.
 * Só fica de fora o que não é lido como texto: valor de campo de digitação, conta, comparação,
 * célula numérica de planilha e o arquivo que a balança importa.
 */
const naoEhTexto =
  /\.replace\('\.', ','\)|parseFloat\(|Number\((?:.*)toFixed\(\d\)\)|toFixed\(\d\) (?:===|!==)|csvContent|paraCampo\(/;

const CAMPOS: Record<string, number> = {
  'components/Forms/BatchFeedForm.tsx': 1,
  'components/Forms/DietForm.tsx': 6,
  'components/Forms/EntryInvoiceForm.tsx': 3,
  'components/Forms/LotForm.tsx': 2,
  'components/Forms/OutputInvoiceForm.tsx': 2,
  'components/Forms/PastureForm.tsx': 2,
  'components/Forms/PurchaseOrderForm.tsx': 2,
  'components/Modals/BatchWeightModal.tsx': 2,
  'components/Modals/RomaneioEmbarqueModal.tsx': 1,
  'pages/Bovinocultura/components/NutritionSimulatorModal.tsx': 1,
  'pages/Bovinocultura/PastureManagement.tsx': 1,
  'pages/Finance/CreditoRural.tsx': 1,
  'pages/Finance/Adiantamentos.tsx': 1,
  'pages/Inicio/Inicio.tsx': 1,
};
const telas = arquivosDoCodigo('src').filter((a) => a.endsWith('.tsx') && !a.includes('.test.'));

describe('número com vírgula na tela', () => {
  it('nenhuma tela escreve número com ponto', () => {
    const erradas = telas.flatMap((a) => {
      const linhas = readFileSync(a, 'utf8').split(/\r?\n/);
      const achadas = linhas.filter(
        (l, i) =>
          /toFixed\([1-9]\)/.test(l) &&
          !naoEhTexto.test(l) &&
          !/^\s*\.replace\('\.', ','\)/.test(linhas[i + 1] ?? '')
      );
      const nome = a.replace(/\\/g, '/').replace(/^.*?src\//, '');
      return achadas.length > (CAMPOS[nome] ?? 0) ? achadas.map((l) => `${nome}: ${l.trim()}`) : [];
    });
    expect(erradas).toEqual([]);
  });
});

describe('ficha do animal no celular', () => {
  it('as colunas encolhem com a tela (a ficha chegou a ter 965 px num celular de 390)', () => {
    const css = readFileSync('src/pages/Bovinocultura/AnimalDetail.css', 'utf8');
    expect(css).toMatch(/\.detail-grid \{[^}]*minmax\(0, 1fr\) 400px/);
    expect(css).toMatch(/max-width: 1100px\)[\s\S]*?\.detail-grid \{[^}]*minmax\(0, 1fr\);/);
  });
});
