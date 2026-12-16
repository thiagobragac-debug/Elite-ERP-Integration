import { describe, expect, it } from 'vitest';
import { buildLCDPRFile } from './lcdprFileBuilder';
import { montarLCDPRInput } from './lcdprMapeamento';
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

describe('arquivo do LCDPR gerado com financiamento e estorno', () => {
  const unidade = {
    documento: '11144477735',
    nome: 'Produtor',
    logradouro: 'Rua A',
    numero: '10',
    bairro: 'Centro',
    estado: 'MT',
    cep: '78850-000',
    cod_mun_ibge: '5107925',
    email: 'p@x.com',
  };
  const fazendas = [
    {
      id: 'f1',
      created_at: '2026-01-01',
      nome: 'Faz 1',
      nirf: '12345678',
      lcdpr_caepf: '12345678901234',
      endereco: 'Estrada 1',
      bairro: 'Rural',
      uf: 'MT',
      cod_mun_ibge: '5107925',
      cep: '78850000',
    },
  ];
  const contasBancarias = [
    {
      id: 'cc1',
      created_at: '2026-01-01',
      banco: '001 - BB',
      agencia: '1234',
      conta: '5678-9',
      tipo: 'CORRENTE',
    },
  ];
  const arquivo = (pagar: Record<string, unknown>[]) => {
    const linhas = montarLancamentosImportados({
      ...base,
      codImovelPorFazenda: new Map([['f1', 1]]),
      pagar: pagar.map((p) => ({ ...p, fazenda_id: 'f1', conta_bancaria_id: 'cc1' })),
    }).linhas.map((l) => ({
      ...l,
      fazenda_id: 'f1',
      cod_conta_bancaria: 'cc1',
      cpf_cnpj_participante: '11222333000181',
    }));
    const { input } = montarLCDPRInput({
      ano: 2026,
      unidade,
      fazendas,
      contasBancarias,
      lancamentos: linhas,
    });
    return buildLCDPRFile(input).split('\r\n');
  };
  it('a parcela paga sai em Q100 só pelo juro, com o número da cédula e tipo 4', () => {
    const q = arquivo([parcela]).filter((l) => l.startsWith('Q100'));
    expect(q).toHaveLength(1);
    expect(q[0]).toContain('|CCR-2026-001|4|');
    expect(q[0]).toContain('|12000|'); // R$ 120,00 de juro, em centavos
    expect(q[0]).not.toContain('|112000|');
  });
  it('estornada a baixa, a linha deixa de sair no arquivo', () => {
    expect(arquivo([]).filter((l) => l.startsWith('Q100'))).toHaveLength(0);
  });
});
