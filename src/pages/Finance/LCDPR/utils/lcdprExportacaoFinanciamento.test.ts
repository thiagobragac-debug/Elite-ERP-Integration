import { describe, expect, it } from 'vitest';
import { montarLancamentosImportados } from './lcdprImportacao';
import { planejarSincronizacao } from './lcdprSincronizacao';

// Fim a fim, sem banco: parcela de financiamento paga -> linha do livro -> baixa estornada -> sincronização.
const parcela = {
  id: 'cp1',
  baixa_id: 'bx1',
  descricao: 'Parcela 1/5 - Custeio',
  documento: 'CCR-2026-001',
  financiamento_id: 'f1',
  fazenda_id: null,
  fornecedor_id: null,
  data_pagamento: '2026-05-10',
  valor_total: 1120,
  valor_baixado: 1120,
  valor_original: 1120,
  valor_juros: 120,
};
const base = {
  tenantId: 't',
  ano: 2026,
  receber: [],
  parceiros: new Map(),
  codImovelPorFazenda: new Map(),
  jaImportados: new Set<string>(),
};

describe('exportação do LCDPR com financiamento e estorno', () => {
  it('imprime a linha de financiamento só pelo juro, com número e tipo de documento do contrato', () => {
    const r = montarLancamentosImportados({ ...base, pagar: [parcela] });
    expect(r.linhas).toHaveLength(1);
    expect(r.linhas[0]).toMatchObject({
      valor: 120,
      num_documento: 'CCR-2026-001',
      tipo_documento: 4,
    });
    expect(r.financiamentoSoJuros).toBe(1);
  });
  it('estornada a baixa, o Financeiro deixa de devolvê-la e o livro marca o lançamento como órfão', () => {
    const antes = montarLancamentosImportados({ ...base, pagar: [parcela] }).linhas;
    const depois = montarLancamentosImportados({ ...base, pagar: [] }).linhas;
    const plano = planejarSincronizacao({ ano: 2026, existentes: antes, desejados: depois });
    expect(plano.orfaos).toHaveLength(1);
    expect(plano.novos).toHaveLength(0);
  });
});
