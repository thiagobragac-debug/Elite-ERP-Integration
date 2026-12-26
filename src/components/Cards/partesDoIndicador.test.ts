import { describe, expect, it } from 'vitest';
import {
  larguraDoApoio,
  larguraEmLetras,
  legendaDasBarras,
  partesDoIndicador,
  tomDoApoio,
} from './partesDoIndicador';

describe('partes do cartão de indicador', () => {
  it('reserva espaço à frente do número para o apoio caber', () => {
    expect(larguraEmLetras('Soma da capacidade dos pastos', 2)).toBe(18);
    expect(larguraDoApoio(partesDoIndicador('507', '507 ativos'), false)).toBe(0);
    const curta = larguraDoApoio(partesDoIndicador('R$ 10,00', '4001 títulos'), false);
    const longa = larguraDoApoio(
      partesDoIndicador('R$ 10,00', 'Soma de todos os depósitos'),
      false
    );
    expect(curta).toBeGreaterThan(0);
    expect(longa).toBeGreaterThan(curta);
  });

  it('sem valor mostra o traço, e a frase explica', () => {
    expect(partesDoIndicador('Sem custo', 'Cadastrar custo nas dietas')).toMatchObject({
      numero: '---',
      frase: 'Cadastrar custo nas dietas',
    });
    expect(partesDoIndicador('Sem avaliação')).toMatchObject({
      numero: '---',
      frase: 'Sem avaliação',
    });
    expect(partesDoIndicador('---')).toMatchObject({ numero: '---', frase: 'Sem dados' });
  });

  it('frase longa com o número repetido perde só o número', () => {
    expect(partesDoIndicador('508', '508 de outras entradas')).toMatchObject({
      unidade: '',
      frase: 'de outras entradas',
    });
  });

  it('cor só com valor na tela; explicação longa e variação zero ficam em cinza', () => {
    const tom = (v: string, f: string, t: 'up' | 'down') => tomDoApoio(t, partesDoIndicador(v, f));
    expect(tom('---', 'Nenhuma concluída', 'up')).toBe('neutral');
    expect(tom('R$ 60,00', '0,0% em 30 dias', 'up')).toBe('neutral');
    expect(tom('R$ 10,00', 'Contas bancárias e caixa', 'up')).toBe('neutral');
    expect(tom('-0,2 kg/dia', 'Perdendo peso', 'down')).toBe('down');
    expect(tom('788 meses', 'Estável', 'up')).toBe('up');
  });

  it('barras por mês dizem "Mês a mês" em qualquer tela', () => {
    expect(legendaDasBarras('jun/26', 'dez/26', 'Frota Ativa')).toBe('Mês a mês');
    expect(legendaDasBarras('04/12', '23/12', 'R$/@')).toBe('R$/@');
  });

  it('número seguido só de unidade não vira coluna', () => {
    expect(partesDoIndicador('0,66 UA/ha', '1% da capacidade · 105,8 UA').fatos).toEqual([]);
  });

  it('separa a unidade do número', () => {
    expect(partesDoIndicador('322,6 kg')).toMatchObject({ numero: '322,6', unidade: 'kg' });
    expect(partesDoIndicador('-0,238 kg/dia')).toMatchObject({
      numero: '-0,238',
      unidade: 'kg/dia',
    });
  });

  it('valor em reais, percentual, texto e fração ficam inteiros', () => {
    for (const v of ['R$ 2.099.540,00', '100,0%', 'Pendente', '507/500', '0 MB/5 GB']) {
      expect(partesDoIndicador(v)).toMatchObject({ numero: v, unidade: '' });
    }
  });

  it('frase que repete o número vira a unidade, sem repetir', () => {
    expect(partesDoIndicador('507', '507 ativos')).toEqual({
      numero: '507',
      unidade: 'ativos',
      fatos: [],
      frase: '',
    });
    expect(partesDoIndicador('1', '1 morto')).toMatchObject({ unidade: 'morto', frase: '' });
  });

  it('frase com informação nova não é engolida', () => {
    expect(partesDoIndicador('507', '500 ativos · 7 em quarentena').fatos).toEqual([
      { valor: '500', descricao: 'ativos' },
      { valor: '7', descricao: 'em quarentena' },
    ]);
    expect(partesDoIndicador('5', '5 de 12 lotes com pesagem')).toMatchObject({
      unidade: '',
      frase: '5 de 12 lotes com pesagem',
    });
  });

  it('dois fatos com valor viram colunas; um fato só ou texto livre segue como frase', () => {
    expect(partesDoIndicador('322,6 kg', '11,2 @ por cabeça · 5.669 @ no total').fatos).toEqual([
      { valor: '11,2 @', descricao: 'por cabeça' },
      { valor: '5.669 @', descricao: 'no total' },
    ]);
    expect(partesDoIndicador('359,3 kg', '12,5 @ por cabeça')).toMatchObject({
      fatos: [],
      frase: '12,5 @ por cabeça',
    });
    expect(
      partesDoIndicador('R$ 395,20', 'Indicador de SP, sem ajuste · 23/12/2026')
    ).toMatchObject({ fatos: [], frase: 'Indicador de SP, sem ajuste · 23/12/2026' });
  });
});
