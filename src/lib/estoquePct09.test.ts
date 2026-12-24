import { describe, it, expect, vi } from 'vitest';

vi.mock('./supabase', () => ({ supabase: {} }));

import { montarPayloadsMovimentacao, ehDoacao } from './movimentacaoEstoque';
import { documentoDeOrigem, podeEstornarPelaTela, ehLinhaDeEstorno } from './estoqueDeposito';
import { traduzErroEstoque } from './estoqueErros';

const fazenda = { id: 'f1', tenantId: 't1' };
const entrada = (item: any, extra: any = {}) => ({
  tipo: 'in',
  data_movimentacao: '2026-12-09',
  origem_destino: 'Compra sem NF',
  items: [{ produto_id: 'p1', deposito_id: 'd1', quantidade: '10', ...item }],
  ...extra,
});

describe('EST-05: entrada manual exige custo', () => {
  it('recusa entrada sem valor unitário ou com valor 0', () => {
    expect(montarPayloadsMovimentacao(entrada({ valor_unitario: 0 }), fazenda)).toEqual({
      erro: 'Item 1: informe o valor unitário da entrada.',
    });
    expect(montarPayloadsMovimentacao(entrada({}), fazenda)).toEqual({
      erro: 'Item 1: informe o valor unitário da entrada.',
    });
  });

  it('aceita entrada com valor e manda o custo no payload', () => {
    const r: any = montarPayloadsMovimentacao(entrada({ valor_unitario: '2.5' }), fazenda);
    expect(r.payloads[0].custo_unitario).toBe(2.5);
  });

  it('doação pode ficar sem valor (o servidor usa o custo médio)', () => {
    const r: any = montarPayloadsMovimentacao(
      entrada({ valor_unitario: 0 }, { origem_destino: 'Doação | vizinho' }),
      fazenda
    );
    expect(r.erro).toBeUndefined();
    expect(r.payloads).toHaveLength(1);
  });

  it('só o motivo "Doação" libera: "Ajuste de Estoque" e "Devolução" precisam de custo', () => {
    expect(ehDoacao({ origem_destino: 'Doação | x' })).toBe(true);
    expect(ehDoacao({ origem_destino: 'Ajuste de Estoque' })).toBe(false);
    expect(ehDoacao({ origem_destino: 'Devolução' })).toBe(false);
  });

  it('o custo não é exigido em saída nem em transferência', () => {
    const saida: any = montarPayloadsMovimentacao(
      {
        ...entrada({}),
        tipo: 'out',
        origem_destino: 'Consumo Interno',
        motivo: 'Consumo Interno',
        centro_custo: 'infra',
        responsavel: 'Maria',
      },
      fazenda
    );
    expect(saida.erro).toBeUndefined();
    const transf: any = montarPayloadsMovimentacao(
      { ...entrada({}), tipo: 'transfer', destino_deposito_id: 'd2' },
      fazenda
    );
    expect(transf.erro).toBeUndefined();
  });
});

describe('INT-19: estorno pela tela só para lançamento avulso', () => {
  it('lançamentos de outros documentos mostram onde desfazer', () => {
    expect(documentoDeOrigem({ origem_destino: 'Abastecimento: Trator' })?.modulo).toBe('Frota');
    expect(documentoDeOrigem({ observacao: 'abastecimento_id:abc' })?.modulo).toBe('Frota');
    expect(documentoDeOrigem({ origem_destino: 'Manutenção: Trator' })?.modulo).toBe('Frota');
    expect(documentoDeOrigem({ observacao: 'trato_id:abc' })?.modulo).toBe('Nutrição');
    expect(documentoDeOrigem({ origem_destino: 'Trato Animal [Dieta: X]' })?.modulo).toBe(
      'Nutrição'
    );
    expect(documentoDeOrigem({ origem_destino: 'Manejo Sanitário [REF:abc]: X' })?.modulo).toBe(
      'Sanidade'
    );
    expect(documentoDeOrigem({ origem_destino: 'Protocolo Reprodutivo: IATF' })?.modulo).toBe(
      'Sanidade'
    );
    expect(
      documentoDeOrigem({ origem_destino: 'Nota Fiscal 12 #ab', origem: 'COMPRA' })?.modulo
    ).toBe('Compras');
    expect(documentoDeOrigem({ origem_destino: 'Nota Fiscal Saída 7 #ab' })?.modulo).toBe('Vendas');
    expect(documentoDeOrigem({ origem_destino: 'Barter contrato 1 #ab' })?.modulo).toBe('Barter');
    expect(documentoDeOrigem({ origem: 'INVENTARIO' })?.modulo).toBe('Inventário');
  });

  it('lançamento manual continua estornável', () => {
    for (const od of [
      'Consumo Interno',
      'Perda / Quebra',
      'Ajuste de Estoque',
      'Doação',
      'Compra sem NF',
    ]) {
      expect(podeEstornarPelaTela({ origem_destino: od })).toBe(true);
    }
    expect(podeEstornarPelaTela({ origem_destino: null })).toBe(true);
    // saída de insumo da etapa de reforma de pasto é de documento: não se estorna linha a linha
    expect(documentoDeOrigem({ origem_destino: 'REFORMA_PASTO' })).toEqual({ modulo: 'Pastos' });
    expect(podeEstornarPelaTela({ origem_destino: 'REFORMA_PASTO' })).toBe(false);
    // linha de estorno (contra-lançamento): o botão não aparece
    const estorno = {
      origem_destino: 'Estorno de movimentação abc12345',
      observacao: 'estorno_de:abc',
    };
    expect(ehLinhaDeEstorno(estorno)).toBe(true);
    expect(podeEstornarPelaTela(estorno)).toBe(false);
    expect(ehLinhaDeEstorno({ observacao: null })).toBe(false);
    expect(
      podeEstornarPelaTela({
        origem_destino: 'Remanejamento Estratégico [Transferência → destino]',
        observacao: 'transfer_id:abc',
      })
    ).toBe(true);
  });
});

describe('mensagens do servidor', () => {
  it('estorno de transferência com documento diz onde desfazer, sem o código', () => {
    expect(traduzErroEstoque('TRANSFERENCIA_EM_TRANSITO: x')).toMatch(/aba Transferências/);
    expect(traduzErroEstoque('TRANSFERENCIA_JA_DEVOLVIDA: x')).toMatch(/já voltou à origem/);
  });

  it('traduz SALDO_LOTE, CUSTO_OBRIGATORIO e ESTORNO_PELO_DOCUMENTO sem o código', () => {
    expect(traduzErroEstoque('SALDO_LOTE: o lote "L1" tem 10 e a saída pede 15.')).toBe(
      'o lote "L1" tem 10 e a saída pede 15.'
    );
    expect(traduzErroEstoque('CUSTO_OBRIGATORIO: informe o valor unitário da entrada.')).toBe(
      'informe o valor unitário da entrada.'
    );
    expect(
      traduzErroEstoque(
        'ESTORNO_PELO_DOCUMENTO: Esta saída é de um abastecimento: exclua o abastecimento.'
      )
    ).toBe('Esta saída é de um abastecimento: exclua o abastecimento.');
  });
});
