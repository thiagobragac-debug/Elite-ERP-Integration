import { describe, expect, it } from 'vitest';
import { montarItensRecebimento, type LinhaConferencia } from './recebimentoRegras';

const linha = (extra: Partial<LinhaConferencia> = {}): LinhaConferencia => ({
  produto_id: 'p',
  nome: 'Sal',
  fator: 25,
  controla_lote: false,
  recebido: '98',
  avaria: '',
  lote: '',
  data_validade: '',
  deposito_id: 'd',
  ...extra,
});

describe('montarItensRecebimento', () => {
  it('converte para a unidade base', () => {
    const r = montarItensRecebimento([linha({ avaria: '2' })]);
    expect(r.erro).toBeNull();
    expect(r.itens[0]).toMatchObject({ quantidade: 2450, avaria: 50 });
  });

  it('"1.500" digitado são mil e quinhentos, não um e meio', () => {
    const r = montarItensRecebimento([linha({ fator: 1, recebido: '1.500', avaria: '2,5' })]);
    expect(r.itens[0]).toMatchObject({ quantidade: 1500, avaria: 2.5 });
  });

  it('exige depósito e lote quando há quantidade', () => {
    expect(montarItensRecebimento([linha({ deposito_id: '' })]).erro).toContain('depósito');
    expect(montarItensRecebimento([linha({ controla_lote: true })]).erro).toContain('lote');
  });

  it('ignora linha em branco e recusa conferência vazia', () => {
    expect(montarItensRecebimento([linha({ recebido: '' })]).erro).toContain('ao menos um');
  });
});
