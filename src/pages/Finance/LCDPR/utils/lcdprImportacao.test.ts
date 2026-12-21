import { describe, expect, it } from 'vitest';
import {
  montarLancamentosImportados,
  numeroDocumento,
  tipoDocumentoDoTitulo,
  valorParcelaFinanciamento,
} from './lcdprImportacao';

const base = {
  tenantId: 't',
  ano: 2026,
  receber: [],
  parceiros: new Map(),
  codImovelPorFazenda: new Map(),
  jaImportados: new Set<string>(),
};
const pagar = (extra: Record<string, unknown>) => ({
  id: 'p1',
  descricao: 'Parcela',
  fazenda_id: null,
  fornecedor_id: null,
  data_pagamento: '2026-05-10',
  valor_total: 1120,
  valor_baixado: 1120,
  ...extra,
});

describe('tipo e número do documento (FIN-12)', () => {
  it('mapa por origem do título', () => {
    expect(tipoDocumentoDoTitulo({ nota_entrada_id: 'n' })).toBe(1);
    expect(tipoDocumentoDoTitulo({ nota_saida_id: 'n' })).toBe(1);
    expect(tipoDocumentoDoTitulo({ financiamento_id: 'f' })).toBe(4);
    expect(tipoDocumentoDoTitulo({})).toBe(6);
  });
  it('número do documento limitado a 30 caracteres e vazio vira nulo', () => {
    expect(numeroDocumento('  880002/1 ')).toBe('880002/1');
    expect(numeroDocumento('')).toBeNull();
    expect(numeroDocumento(undefined)).toBeNull();
    expect(numeroDocumento('x'.repeat(40))).toHaveLength(30);
  });
  it('o lançamento importado leva o documento e o tipo do título', () => {
    const r = montarLancamentosImportados({
      ...base,
      pagar: [pagar({ documento: '880002/1', nota_entrada_id: 'n1', categoria_id: 'c' })],
      naturezaPorCategoria: new Map([['c', '22']]),
    });
    expect(r.linhas[0]).toMatchObject({
      num_documento: '880002/1',
      tipo_documento: 1,
      cod_natureza: '22',
    });
    expect(r.semNatureza).toBe(0);
  });
  it('conta categoria sem natureza do LCDPR', () => {
    const r = montarLancamentosImportados({ ...base, pagar: [pagar({ categoria_id: 'sem' })] });
    expect(r.semNatureza).toBe(1);
  });
});

describe('parcela de financiamento no LCDPR (padrão provisório até o contador)', () => {
  // parcela de 1.120 = 1.000 de amortização + 120 de juros
  const parcela = pagar({ financiamento_id: 'f1', valor_juros: 120, valor_original: 1120 });
  it('por padrão só o juro entra (amortização de principal não é despesa)', () => {
    const r = montarLancamentosImportados({ ...base, pagar: [parcela] });
    expect(r.linhas[0].valor).toBe(120);
    expect(r.linhas[0].tipo_documento).toBe(4);
    expect(r.financiamentoSoJuros).toBe(1);
  });
  it('baixa parcial: principal baixado × proporção de juros, mais os encargos de atraso', () => {
    // baixou 560 de principal (metade) e pagou 10 de multa: 560 × 120/1120 + 10 = 70
    expect(
      valorParcelaFinanciamento(
        { valor_total: 560, valor_juros: 120, valor_original: 1120 },
        570,
        'SO_JUROS'
      )
    ).toBe(70);
  });
  it('parcela inteira e não lançar', () => {
    const inteira = montarLancamentosImportados({
      ...base,
      pagar: [parcela],
      opcoes: { financiamento: 'PARCELA_INTEIRA' },
    });
    expect(inteira.linhas[0].valor).toBe(1120);
    const fora = montarLancamentosImportados({
      ...base,
      pagar: [parcela],
      opcoes: { financiamento: 'NAO_LANCAR' },
    });
    expect(fora.linhas).toHaveLength(0);
    expect(fora.financiamentoOmitido).toBe(1);
  });
  it('contrato antigo sem valor_juros: lança a parcela inteira', () => {
    const r = montarLancamentosImportados({ ...base, pagar: [pagar({ financiamento_id: 'f1' })] });
    expect(r.linhas[0].valor).toBe(1120);
  });
});

describe('Funrural retido pelo comprador (FIN-02; Receita, P&R nº 29 e 30)', () => {
  const venda = (extra: Record<string, unknown> = {}) => ({
    id: 'b1',
    titulo_id: 't1',
    descricao: 'Boi gordo',
    fazenda_id: null,
    cliente_id: null,
    data_recebimento: '2026-06-10',
    valor_total: 98500,
    valor_baixado: 98500,
    documento: '1234',
    categoria_id: 'c',
    ...extra,
  });
  const comRetencao = new Map([['t1', { fator: 1500 / 98500, documento: '1234' }]]);
  const naturezas = new Map([['c', '01']]);

  it('padrão: receita pelo valor bruto (100.000) e retenção como despesa (1.500) na conta 999', () => {
    const r = montarLancamentosImportados({
      ...base,
      receber: [venda()],
      pagar: [],
      naturezaPorCategoria: naturezas,
      retencoesPorTitulo: comRetencao,
    });
    const receita = r.linhas.find((l) => l.tipo === 'R');
    const despesa = r.linhas.find((l) => l.tipo === 'D');
    expect(receita?.valor).toBe(100000);
    expect(despesa).toMatchObject({
      valor: 1500,
      cod_conta_bancaria: '999',
      cod_natureza: '20',
      num_documento: '1234',
      origem: 'RETENCAO_VENDA',
      origem_id: 'b1',
      tipo_lanc: 2,
    });
    expect(r.retencoesLancadas).toBe(1);
  });

  it('recebimento parcial: a retenção é proporcional ao que entrou', () => {
    const r = montarLancamentosImportados({
      ...base,
      receber: [venda({ valor_baixado: 49250 })],
      pagar: [],
      naturezaPorCategoria: naturezas,
      retencoesPorTitulo: comRetencao,
    });
    expect(r.linhas.find((l) => l.tipo === 'R')?.valor).toBe(50000);
    expect(r.linhas.find((l) => l.tipo === 'D')?.valor).toBe(750);
  });

  it('modo LIQUIDO mantém só o valor recebido, sem despesa', () => {
    const r = montarLancamentosImportados({
      ...base,
      receber: [venda()],
      pagar: [],
      naturezaPorCategoria: naturezas,
      retencoesPorTitulo: comRetencao,
      opcoes: { retencao: 'LIQUIDO' },
    });
    expect(r.linhas).toHaveLength(1);
    expect(r.linhas[0].valor).toBe(98500);
  });

  it('venda sem retenção não gera despesa', () => {
    const r = montarLancamentosImportados({
      ...base,
      receber: [venda()],
      pagar: [],
      naturezaPorCategoria: naturezas,
      retencoesPorTitulo: new Map(),
    });
    expect(r.linhas).toHaveLength(1);
    expect(r.linhas[0].valor).toBe(98500);
  });
});
