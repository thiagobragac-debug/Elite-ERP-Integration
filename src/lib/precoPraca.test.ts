import { describe, expect, it } from 'vitest';
import {
  descreverPrecoPraca,
  referenciaDaPraca,
  resumirPrecoPraca,
  valorAVista,
  type PrecoPraca,
} from './precoPraca';

const base: PrecoPraca = {
  valor: 376.55,
  data: '2026-12-14',
  origem: 'INDICADOR_COM_BASE',
  indicador_valor: 394.55,
  indicador_data: '2026-12-14',
  base: -18,
  praca_nome: 'Cáceres',
  praca_uf: 'MT',
  fazenda_id: 'f',
  fazenda_nome: 'F',
  ofertas: 0,
  taxa_mensal_pct: 1,
};
// o espaço do formato de moeda é o "nbsp"
const limpo = (s: string) => s.split(String.fromCharCode(160)).join(' ');

describe('preço da praça', () => {
  it('diz o indicador, a base e a data', () => {
    expect(limpo(descreverPrecoPraca(base))).toBe(
      'Indicador de São Paulo R$ 394,55 com base de −R$ 18,00 · 14/12/2026'
    );
  });
  it('ofertas, cotação do cliente, sem base e sem preço', () => {
    expect(descreverPrecoPraca({ ...base, origem: 'OFERTAS', ofertas: 2 })).toContain(
      '2 ofertas vigentes'
    );
    expect(descreverPrecoPraca({ ...base, origem: 'COTACAO_CLIENTE' })).toContain('você lançou');
    expect(descreverPrecoPraca({ ...base, origem: 'INDICADOR_SP_SEM_BASE' })).toContain(
      'sem ajuste'
    );
    expect(descreverPrecoPraca({ ...base, valor: null, origem: null })).toContain('Sem preço');
  });

  it('resume a origem em até 50 letras e ainda diz quando não há ajuste', () => {
    const casos: PrecoPraca[] = [
      base,
      { ...base, origem: 'OFERTAS', ofertas: 128 },
      { ...base, origem: 'COTACAO_CLIENTE' },
      { ...base, origem: 'INDICADOR_SP_SEM_BASE' },
      { ...base, valor: null, origem: null },
    ];
    casos.forEach((c) => expect(resumirPrecoPraca(c).length).toBeLessThanOrEqual(50));
    expect(resumirPrecoPraca(casos[3])).toContain('sem ajuste');
  });
  it('referência das ofertas = indicador + base', () => {
    expect(referenciaDaPraca(base)).toBeCloseTo(376.55, 6);
    expect(referenciaDaPraca({ ...base, base: null })).toBe(394.55);
    expect(referenciaDaPraca({ ...base, indicador_valor: null })).toBeNull();
  });
});

describe('valorAVista (MER-11)', () => {
  it('oferta à vista não muda', () => {
    expect(valorAVista({ preco: 300, prazo_dias: 0 }, 1)).toBe(300);
  });
  it('traz oferta a prazo para o valor à vista pela taxa do cliente', () => {
    expect(valorAVista({ preco: 303, prazo_dias: 30 }, 1)).toBeCloseTo(300, 6);
    expect(valorAVista({ preco: 306.03, prazo_dias: 60 }, 1)).toBeCloseTo(300, 2);
  });
  it('taxa zero não desconta', () => {
    expect(valorAVista({ preco: 300, prazo_dias: 90 }, 0)).toBe(300);
  });
  it('um prazo maior vale menos à vista (a oferta mais alta nem sempre é a melhor)', () => {
    expect(valorAVista({ preco: 310, prazo_dias: 90 }, 2)).toBeLessThan(
      valorAVista({ preco: 305, prazo_dias: 0 }, 2)
    );
  });
});
