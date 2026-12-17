import { describe, it, expect } from 'vitest';

import {
  baseDoFunrural,
  calcularAcerto,
  funruralDoPercentual,
  parseValorBR,
} from './acertoRomaneio';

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

describe('acerto por categoria e por animal (PCT-18, ROM-04)', () => {
  it('categoria: bois 560 kg a R$ 320 e vaca 230 kg a R$ 290 (mesmo cenário do servidor)', () => {
    const r = calcularAcerto({
      base: 'CATEGORIA',
      animais: 3,
      pesoEmbarqueKg: 1520,
      categorias: [
        { categoria: 'Boi', cabecas: 2, pesoCarcacaKg: 560, precoArroba: 320 },
        { categoria: 'Vaca', cabecas: 1, pesoCarcacaKg: 230, precoArroba: 290 },
      ],
    });
    expect(r.erro).toBeNull();
    expect(r.bruto).toBe(16393.34);
    expect(r.cabecasInformadas).toBe(3);
    expect(r.rendimentoPct).toBe(51.97);
  });

  it('categoria: linha incompleta e rendimento absurdo são recusados', () => {
    const incompleta = calcularAcerto({
      base: 'CATEGORIA',
      animais: 1,
      pesoEmbarqueKg: 500,
      categorias: [{ categoria: 'Boi', cabecas: 1, pesoCarcacaKg: null, precoArroba: 300 }],
    });
    expect(incompleta.erro).toMatch(/categoria Boi/);
    const absurdo = calcularAcerto({
      base: 'CATEGORIA',
      animais: 1,
      pesoEmbarqueKg: 500,
      categorias: [{ categoria: 'Boi', cabecas: 1, pesoCarcacaKg: 100, precoArroba: 300 }],
    });
    expect(absurdo.erro).toMatch(/fora do plausível/);
  });

  it('animal: soma por animal, desconto próprio entra nos descontos e rendimento individual é conferido', () => {
    const r = calcularAcerto({
      base: 'ANIMAL',
      animais: 3,
      pesoEmbarqueKg: 1520,
      descontos: 150,
      bonificacoes: 300,
      linhasAnimal: [
        { pesoEmbarqueKg: 520, pesoCarcacaKg: 290, precoArroba: 320 },
        { pesoEmbarqueKg: 520, pesoCarcacaKg: 270, precoArroba: 320, descontoProprio: 100 },
        { pesoEmbarqueKg: 480, pesoCarcacaKg: 235, precoArroba: 290 },
      ],
    });
    expect(r.erro).toBeNull();
    expect(r.bruto).toBe(16490);
    expect(r.descontos).toBe(250);
    expect(r.liquido).toBe(16540);
    const ruim = calcularAcerto({
      base: 'ANIMAL',
      animais: 1,
      pesoEmbarqueKg: 520,
      linhasAnimal: [{ pesoEmbarqueKg: 520, pesoCarcacaKg: 100, precoArroba: 320 }],
    });
    expect(ruim.erro).toMatch(/Animal 1/);
  });

  it('base do Funrural segue a Configuração fiscal (VIVO-09)', () => {
    // exemplo do teste ao vivo: bruto 41.322,67, bonificação 300, desconto 150
    expect(baseDoFunrural(41322.67, 300, 150, 'BRUTO')).toBe(41322.67);
    expect(baseDoFunrural(41322.67, 300, 150, 'BRUTO_BONIF')).toBe(41622.67);
    expect(baseDoFunrural(41322.67, 300, 150, 'BRUTO_BONIF_DESC')).toBe(41472.67);
    // padrão = bruto + bonificações (valor da nota): 41.622,67 × 1,5%
    expect(funruralDoPercentual(baseDoFunrural(41322.67, 300, 150), 1.5)).toBe(624.34);
  });
});
