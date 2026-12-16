import { describe, expect, it } from 'vitest';
import { calcularIndiceSazonal, csvIndiceSazonal } from './indiceSazonal';

/** um ponto por mês: valor base × fator do mês, para anos informados */
const serie = (anos: Record<string, number>, fator: (m: number) => number) =>
  Array.from({ length: 12 }, (_, i) => {
    const key = `${String(i + 1).padStart(2, '0')}-15`;
    const linha: Record<string, unknown> = { key };
    for (const [ano, base] of Object.entries(anos)) {
      linha[ano] = base * fator(i + 1);
    }
    return linha as { key: string };
  });

describe('calcularIndiceSazonal', () => {
  it('tira o nível do ano: mesmo padrão em anos de preço diferente dá o mesmo índice', () => {
    const r = calcularIndiceSazonal(
      serie({ '2022': 200, '2023': 250, '2024': 300 }, (m) => (m <= 6 ? 0.9 : 1.1)),
      ['2022', '2023', '2024']
    );
    expect(r).not.toBeNull();
    expect(r!.meses[0].media).toBeCloseTo(90, 5);
    expect(r!.meses[11].media).toBeCloseTo(110, 5);
    expect(r!.meses[0].max - r!.meses[0].min).toBeCloseTo(0, 5);
  });

  it('exige 3 anos completos', () => {
    expect(
      calcularIndiceSazonal(
        serie({ '2023': 250, '2024': 300 }, () => 1),
        ['2023', '2024']
      )
    ).toBeNull();
  });

  it('ignora ano com mês faltando', () => {
    const linhas = serie({ '2022': 200, '2023': 250, '2024': 300, '2025': 300 }, () => 1);
    delete (linhas[2] as Record<string, unknown>)['2025'];
    const r = calcularIndiceSazonal(linhas, ['2022', '2023', '2024', '2025']);
    expect(r!.anosUsados).toEqual(['2022', '2023', '2024']);
  });

  it('gera CSV com os meses e os anos', () => {
    const r = calcularIndiceSazonal(
      serie({ '2022': 200, '2023': 250, '2024': 300 }, () => 1),
      ['2022', '2023', '2024']
    )!;
    const csv = csvIndiceSazonal(r);
    expect(csv.split('\n')[0]).toBe('Mês;Índice médio;Mínimo;Máximo;Anos');
    expect(csv).toContain('jan;100,0;100,0;100,0;3');
  });
});
