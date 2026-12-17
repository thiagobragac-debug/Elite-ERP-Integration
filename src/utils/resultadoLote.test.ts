import { describe, it, expect } from 'vitest';
import {
  arrobasGanhas,
  custoArrobaProduzida,
  formatarReais,
  linhasResultadoLote,
  margemLote,
  numeroOuNulo,
} from './resultadoLote';

describe('@ ganhas (carcaça de saída − carcaça de entrada)', () => {
  it('critério INT-08: 300 kg → 450 kg a 52% = (234 − 144) ÷ 15 = 6 @', () => {
    expect(arrobasGanhas(300, 450, 52)).toBeCloseTo(6, 6);
  });

  it('critério CONF-01: 400 → 520 kg a 52% = (270,4 − 192) ÷ 15 = 5,2267 @ por cabeça', () => {
    expect(arrobasGanhas(400, 520, 52)).toBeCloseTo(5.22667, 4);
    expect(arrobasGanhas(400, 520, 52) * 100).toBeCloseTo(522.67, 2);
  });

  it('sem peso de entrada não há @ ganha (não inventa produção)', () => {
    expect(arrobasGanhas(0, 520)).toBe(0);
    expect(arrobasGanhas(400, 0)).toBe(0);
  });
});

describe('custo da @ produzida', () => {
  it('critério INT-08: R$ 900 de custo operacional ÷ 6 @ = R$ 150,00', () => {
    expect(custoArrobaProduzida(900, 6)).toBe(150);
  });

  it('cenário do teste de lote ZZ15: R$ 2.100 (com perdas) ÷ 66,827 @ = 31,42 e R$ 2.000 (sem perdas) = 29,93', () => {
    expect(custoArrobaProduzida(2100, 66.827)).toBe(31.42);
    expect(custoArrobaProduzida(2000, 66.827)).toBe(29.93);
  });

  it('sem @ produzida devolve nulo (a tela mostra "sem base")', () => {
    expect(custoArrobaProduzida(500, 0)).toBeNull();
    expect(custoArrobaProduzida(500, -2)).toBeNull();
  });
});

describe('margem do lote', () => {
  it('lote do teste ao vivo ZZA8: 40.848,33 − 37.812,51 (9 vendidos) − 0 de perdas = 3.035,82', () => {
    expect(margemLote(40848.33, 37812.51, 0)).toBe(3035.82);
  });

  it('perdas por morte reduzem a margem (D-06)', () => {
    expect(margemLote(15000, 10500, 3100)).toBe(1400);
  });
});

describe('formatação do que vem do servidor', () => {
  it('texto numérico vira número; vazio vira nulo', () => {
    expect(numeroOuNulo('31.42')).toBe(31.42);
    expect(numeroOuNulo('')).toBeNull();
    expect(numeroOuNulo(null)).toBeNull();
    expect(numeroOuNulo('abc')).toBeNull();
  });

  it('reais em português; nulo vira travessão', () => {
    expect(formatarReais(1400)).toMatch(/1\.400,00/);
    expect(formatarReais(null)).toBe('—');
  });
});

describe('linhasResultadoLote (REB-18, PDF do resultado)', () => {
  const r = {
    lote_id: 'l1',
    lote_nome: 'ZZA8 Lote Engorda',
    fechado: false,
    cabecas_entraram: 10,
    vendidas: 9,
    perdas_qtd: 1,
    arrobas_produzidas: 17.4,
    receita: 40848.33,
    margem: 3035.82,
    custo_arroba_produzida: 6.47,
  };
  it('traz os mesmos números da tela, com R$ e vírgula', () => {
    const l = linhasResultadoLote(r);
    expect(l.find((x) => x.Indicador === 'Cabeças que entraram')?.Valor).toBe('10');
    expect(l.find((x) => x.Indicador === 'Margem do lote')?.Valor).toContain('3.035,82');
    expect(l.find((x) => x.Indicador === 'Situação')?.Valor).toBe('Parcial');
  });
  it('sem permissão de Financeiro não inclui nenhum valor em reais', () => {
    const l = linhasResultadoLote(r, false);
    expect(l.some((x) => x.Valor.includes('R$'))).toBe(false);
  });
});
