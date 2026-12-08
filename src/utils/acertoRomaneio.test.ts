import { describe, it, expect } from 'vitest';
import { calcularAcerto, funruralDoPercentual, parseValorBR } from './acertoRomaneio';

describe('acerto do romaneio', () => {
  it('carcaça: arrobas, rendimento real e líquido (mesmos números do teste do servidor)', () => {
    const r = calcularAcerto({
      base: 'CARCACA',
      animais: 2,
      pesoEmbarqueKg: 1020,
      pesoCarcacaKg: 540,
      preco: 400,
      bonificacoes: 100,
      descontos: 50,
      funrural: 216,
    });
    expect(r.erro).toBeNull();
    expect(r.arrobas).toBe(36);
    expect(r.bruto).toBe(14400);
    expect(r.rendimentoPct).toBe(52.94);
    expect(r.liquido).toBe(14234);
  });

  it('carcaça: rendimento fora de 35–70% é erro de digitação', () => {
    const r = calcularAcerto({
      base: 'CARCACA',
      animais: 2,
      pesoEmbarqueKg: 1020,
      pesoCarcacaKg: 36, // digitou arrobas no campo de kg
      preco: 400,
    });
    expect(r.erro).toMatch(/fora do plausível/);
  });

  it('carcaça sem peso de embarque não calcula rendimento, mas aceita o acerto', () => {
    const r = calcularAcerto({
      base: 'CARCACA',
      animais: 2,
      pesoEmbarqueKg: 0,
      pesoCarcacaKg: 540,
      preco: 400,
    });
    expect(r.rendimentoPct).toBeNull();
    expect(r.erro).toBeNull();
    expect(r.liquido).toBe(14400);
  });

  it('peso vivo: kg × preço, com arrobas vivas de 30 kg', () => {
    const r = calcularAcerto({
      base: 'PESO_VIVO',
      animais: 10,
      pesoEmbarqueKg: 2400,
      pesoVivoKg: 2340,
      preco: 11.5,
    });
    expect(r.bruto).toBe(26910);
    expect(r.arrobas).toBe(78);
    expect(r.erro).toBeNull();
  });

  it('por cabeça: preço × animais vivos', () => {
    const r = calcularAcerto({ base: 'CABECA', animais: 48, pesoEmbarqueKg: 0, preco: 2650 });
    expect(r.bruto).toBe(127200);
    expect(r.liquido).toBe(127200);
  });

  it('valor fechado e descontos maiores que o bruto', () => {
    expect(
      calcularAcerto({ base: 'VALOR', animais: 1, pesoEmbarqueKg: 0, valorBruto: 5000 }).liquido
    ).toBe(5000);
    const r = calcularAcerto({
      base: 'VALOR',
      animais: 1,
      pesoEmbarqueKg: 0,
      valorBruto: 5000,
      descontos: 6000,
    });
    expect(r.erro).toMatch(/maior que zero/);
  });

  it('exige os campos da forma de apuração escolhida', () => {
    expect(calcularAcerto({ base: 'CARCACA', animais: 2, pesoEmbarqueKg: 1000 }).erro).toMatch(
      /carcaça/
    );
    expect(
      calcularAcerto({ base: 'CARCACA', animais: 2, pesoEmbarqueKg: 1000, pesoCarcacaKg: 520 }).erro
    ).toMatch(/preço da arroba/);
    expect(calcularAcerto({ base: 'PESO_VIVO', animais: 2, pesoEmbarqueKg: 1000 }).erro).toMatch(
      /peso vivo/
    );
    expect(calcularAcerto({ base: 'CABECA', animais: 2, pesoEmbarqueKg: 0 }).erro).toMatch(
      /por cabeça/
    );
    expect(calcularAcerto({ base: 'VALOR', animais: 2, pesoEmbarqueKg: 0 }).erro).toMatch(
      /valor bruto/
    );
  });

  it('Funrural pelo percentual e leitura de valores digitados', () => {
    expect(funruralDoPercentual(14400, 1.5)).toBe(216);
    expect(funruralDoPercentual(14400, 0)).toBe(0);
    expect(parseValorBR('1.234,56')).toBe(1234.56);
    expect(parseValorBR('1234,5')).toBe(1234.5);
    expect(parseValorBR('1234.5')).toBe(1234.5);
    expect(parseValorBR('11.5')).toBe(11.5);
    expect(parseValorBR('14.400')).toBe(14400);
    expect(parseValorBR('1.234.567')).toBe(1234567);
    expect(parseValorBR('')).toBeNull();
    expect(parseValorBR('abc')).toBeNull();
  });
});
