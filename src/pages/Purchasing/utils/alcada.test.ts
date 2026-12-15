import { describe, it, expect } from 'vitest';
import { traduzErroAlcada, pedidoFoiParaAprovacao } from './alcada';

describe('traduzErroAlcada', () => {
  it('explica o bloqueio de status sem mostrar o código', () => {
    const msg = traduzErroAlcada(
      'ALCADA: a situação do pedido é definida pela Central de Aprovações e pelas notas de entrada.'
    );
    expect(msg).not.toMatch(/ALCADA/);
    expect(msg).toMatch(/Central de Aprovações/);
  });

  it('explica pedido recebido ou cancelado', () => {
    expect(
      traduzErroAlcada('PEDIDO_TRAVADO: pedido recebido ou cancelado não pode ser alterado.')
    ).toMatch(/pedido novo/);
  });

  it('explica solicitação não aprovada', () => {
    expect(
      traduzErroAlcada(
        'SOLICITACAO_NAO_APROVADA: a solicitação precisa ser aprovada na triagem antes da cotação.'
      )
    ).toMatch(/triagem/);
  });

  it('tira só o código das demais mensagens', () => {
    expect(
      traduzErroAlcada('NOTA_SEM_PEDIDO: notas acima de R$ 5000,00 precisam de pedido aprovado.')
    ).toBe('notas acima de R$ 5000,00 precisam de pedido aprovado.');
    expect(traduzErroAlcada('Acesso negado: sem permissão.')).toBe('Acesso negado: sem permissão.');
  });
});

describe('pedidoFoiParaAprovacao', () => {
  it('só o pedido aguardando foi para a Central', () => {
    expect(pedidoFoiParaAprovacao('pending_approval')).toBe(true);
    expect(pedidoFoiParaAprovacao('ordered')).toBe(false);
    expect(pedidoFoiParaAprovacao(undefined)).toBe(false);
  });
});
