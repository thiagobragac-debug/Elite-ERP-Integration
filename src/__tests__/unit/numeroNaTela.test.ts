import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { arquivosDoCodigo } from '../arquivosDoCodigo';

/** Linhas de tela que escrevem número com ponto ("1.51 kg") em vez de vírgula. */
const linhasComPonto = (texto: string) =>
  texto
    .split('\n')
    .filter(
      (l) =>
        /toFixed\([1-9]\)/.test(l) &&
        /\$\{|>\{|^\s+\{/.test(l) &&
        !/replace\(|parseFloat|Number\(|csvContent|newWeight:/.test(l)
    );

const LIMITE = 87;
const telas = arquivosDoCodigo('src').filter((a) => a.endsWith('.tsx') && !a.includes('.test.'));

describe('número com vírgula na tela', () => {
  it('as telas já corrigidas não voltam a escrever com ponto', () => {
    const corrigidas = /(LotManagement|AnimalDetail|PastureAlerts|BatchWeightModal)\.tsx$/;
    const erradas = telas
      .filter((a) => corrigidas.test(a))
      .flatMap((a) => linhasComPonto(readFileSync(a, 'utf8')).map((l) => `${a}: ${l.trim()}`));
    expect(erradas).toEqual([]);
  });

  it('o que falta corrigir (Lote 14) só pode diminuir', () => {
    const total = telas.reduce((n, a) => n + linhasComPonto(readFileSync(a, 'utf8')).length, 0);
    expect(total).toBeLessThanOrEqual(LIMITE);
  });
});

describe('ficha do animal no celular', () => {
  it('as colunas encolhem com a tela (a ficha chegou a ter 965 px num celular de 390)', () => {
    const css = readFileSync('src/pages/Bovinocultura/AnimalDetail.css', 'utf8');
    expect(css).toMatch(/\.detail-grid \{[^}]*minmax\(0, 1fr\) 400px/);
    expect(css).toMatch(/max-width: 1100px\)[\s\S]*?\.detail-grid \{[^}]*minmax\(0, 1fr\);/);
  });
});
