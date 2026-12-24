import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { arquivosDoCodigo } from '../arquivosDoCodigo';

/**
 * `new Date('2026-12-18')` é meia-noite em Londres: no Brasil a tela mostrava 17/12, e o cliente via a fatura, a
 * conta em atraso e a previsão de parto um dia antes. Data sem hora vai por `formatDateBR`.
 */
describe('data sem hora não perde um dia', () => {
  it('nenhuma tela converte data de calendário com new Date()', () => {
    const re =
      /new Date\(\s*(?:[\w?.]+\.)?(due_date|data_\w+|dataRecebimento|validade)\s*\)\s*\.toLocaleDateString\([^)]*\)/g;
    const erradas = arquivosDoCodigo('src')
      .filter((a) => /\.tsx?$/.test(a) && !a.includes('.test.'))
      .flatMap((a) =>
        [...readFileSync(a, 'utf8').matchAll(re)]
          .filter(([t]) => !t.includes("timeZone: 'UTC'"))
          .map(([t]) => `${a}: ${t}`)
      );
    expect(erradas).toEqual([]);
  });
});
