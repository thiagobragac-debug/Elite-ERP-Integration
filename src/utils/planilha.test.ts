import { vi, describe, expect, it } from 'vitest';

// o 1º import dinâmico do exceljs (945 KB) é lento sob carga: dá folga aos testes de planilha
vi.setConfig({ testTimeout: 30000 });
import { lerMatrizXlsx, montarXlsx, nomesDasAbasXlsx } from './planilha';

async function xlsxComCelulas(preencher: (ws: any, wb: any) => void): Promise<ArrayBuffer> {
  const ExcelJS = (await import('exceljs')).default;
  const wb = new ExcelJS.Workbook();
  const ws = wb.addWorksheet('Aba1');
  preencher(ws, wb);
  return (await wb.xlsx.writeBuffer()) as ArrayBuffer;
}

describe('montarXlsx (exportação)', () => {
  it('grava cabeçalho na ordem das chaves, números como número e vazio como vazio', async () => {
    const buf = await montarXlsx(
      [
        { animal_id: 'A001', raca: 'Nelore', peso: 450.5, ativo: true, obs: null },
        { animal_id: 'A002', raca: 'Angus', peso: 480, ativo: false, extra: 'x' },
      ],
      'Dados'
    );
    expect(await nomesDasAbasXlsx(buf)).toEqual(['Dados']);
    const m = await lerMatrizXlsx(buf);
    expect(m[0]).toEqual(['animal_id', 'raca', 'peso', 'ativo', 'obs', 'extra']);
    expect(m[1]).toEqual(['A001', 'Nelore', 450.5, true, '', '']);
    expect(m[2]).toEqual(['A002', 'Angus', 480, false, '', 'x']);
  });

  it('data exportada volta como número de série do Excel (sem depender do fuso)', async () => {
    const buf = await montarXlsx([{ nasc: new Date(Date.UTC(2024, 2, 15)) }]);
    const m = await lerMatrizXlsx(buf);
    expect(m[1][0]).toBe(45366); // 15/03/2024
  });

  it('exporta 1000 linhas', async () => {
    const dados = Array.from({ length: 1000 }, (_, i) => ({ id: i, nome: `Animal ${i}` }));
    const m = await lerMatrizXlsx(await montarXlsx(dados));
    expect(m).toHaveLength(1001);
    expect(m[1000]).toEqual([999, 'Animal 999']);
  });
});

describe('lerMatrizXlsx (importação)', () => {
  it('lê texto, número, data (série), fórmula e linhas em branco; ignora linhas vazias do topo', async () => {
    const buf = await xlsxComCelulas((ws) => {
      ws.getRow(3).values = ['brinco', 'peso', 'data'];
      ws.getRow(4).values = [1001, 312.5, new Date(Date.UTC(2024, 2, 15))];
      ws.getRow(5).values = ['1002', { formula: 'A4+1', result: 1002 }, '02/08/2023'];
      ws.getRow(7).values = ['', '', ''];
      ws.getRow(8).values = [{ richText: [{ text: 'Ab' }, { text: 'c' }] }, 1, 2];
    });
    const m = await lerMatrizXlsx(buf);
    expect(m[0]).toEqual(['brinco', 'peso', 'data']);
    expect(m[1]).toEqual([1001, 312.5, 45366]);
    expect(m[2]).toEqual(['1002', 1002, '02/08/2023']);
    expect(m[3]).toEqual(['', '', '']);
    expect(m[5]).toEqual(['Abc', 1, 2]);
    expect(new Set(m.map((l) => l.length))).toEqual(new Set([3]));
  });

  it('seleciona aba pelo nome e devolve [] para aba inexistente', async () => {
    const buf = await xlsxComCelulas((ws, wb) => {
      ws.addRow(['a']);
      wb.addWorksheet('Outra').addRow(['b']);
    });
    expect(await lerMatrizXlsx(buf, 'Outra')).toEqual([['b']]);
    expect(await lerMatrizXlsx(buf, 'Nada')).toEqual([]);
  });

  it('arquivo que não é xlsx dá erro', async () => {
    await expect(
      lerMatrizXlsx(new TextEncoder().encode('isto não é um zip').buffer)
    ).rejects.toThrow();
  });
});
