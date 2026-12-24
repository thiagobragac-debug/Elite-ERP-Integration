import { describe, it, expect } from 'vitest';
import { buildLCDPRFile, validarLCDPR } from './lcdprFileBuilder';
import {
  derivarDeclarante,
  mapearContas,
  mapearImoveis,
  montarLCDPRInput,
  resolverCodigoBanco,
  tipoLancamento,
} from './lcdprMapeamento';
import {
  dataCaixa,
  erroColunaAusente,
  montarLancamentosImportados,
  removerColunasOpcionais,
} from './lcdprImportacao';

const CPF = '11144477735';
const CPF2 = '52998224725';

describe('resolverCodigoBanco', () => {
  it('usa o código explícito, depois o prefixo numérico, depois o nome (inferido)', () => {
    expect(resolverCodigoBanco({ codigo_banco: '341', banco: 'X' })).toEqual({
      codigo: '341',
      inferido: false,
    });
    expect(resolverCodigoBanco({ banco: '756 - Sicoob' })).toEqual({
      codigo: '756',
      inferido: false,
    });
    expect(resolverCodigoBanco({ banco: 'Banco do Brasil' })).toEqual({
      codigo: '001',
      inferido: true,
    });
    expect(resolverCodigoBanco({ banco: 'Cooperativa Zeta' })).toEqual({
      codigo: '',
      inferido: false,
    });
  });
});

describe('mapearContas (0050)', () => {
  const contasDb = [
    {
      id: 'b',
      created_at: '2026-01-02',
      banco: 'Itaú',
      agencia: '0001-9',
      conta: '12345-6',
      tipo: 'CORRENTE',
    },
    {
      id: 'a',
      created_at: '2026-01-01',
      banco: '001 - Banco do Brasil',
      agencia: '1234',
      conta: '99-1',
      tipo: 'CUSTEIO',
    },
    { id: 'c', created_at: '2026-01-03', banco: '', agencia: '', conta: '', tipo: 'CAIXA' },
  ];

  it('numera 001..N por ordem de criação e manda CAIXA para 000 (fora do 0050)', () => {
    const { contas, codPorId } = mapearContas(contasDb);
    expect(contas.map((c) => c.codConta)).toEqual([1, 2]);
    expect(codPorId.get('a')).toBe('001');
    expect(codPorId.get('b')).toBe('002');
    expect(codPorId.get('c')).toBe('000');
  });

  it('lançamento e lista de contas usam o mesmo código, mesmo com caixa e conta excluída no meio', () => {
    // o caixa gastou o código 1 e a conta 2 foi excluída: sobram 3 e uma sem código
    const { contas, codPorId } = mapearContas([
      { ...contasDb[2], created_at: '2025-12-01', lcdpr_cod_conta: 1 },
      { ...contasDb[1], lcdpr_cod_conta: 3 },
      contasDb[0],
    ]);
    expect(contas.map((c) => c.codConta)).toEqual([3, 2]);
    expect(codPorId.get('a')).toBe('003');
    expect(codPorId.get('b')).toBe('002');
    expect(codPorId.get('c')).toBe('000');
  });

  it('agência sem dígito verificador, conta com DV (só dígitos) e nome sem prefixo', () => {
    const { contas } = mapearContas(contasDb);
    expect(contas[0]).toMatchObject({
      banco: '001',
      nomeBanco: 'Banco do Brasil',
      agencia: '1234',
      numConta: '991',
    });
    expect(contas[1]).toMatchObject({ banco: '341', agencia: '0001', numConta: '123456' });
  });

  it('avisa quando o código do banco foi deduzido do nome', () => {
    expect(mapearContas(contasDb).avisos.some((a) => /Itaú/.test(a))).toBe(true);
  });
});

describe('mapearImoveis (0040/0045)', () => {
  it('código sequencial por ordem de criação e terceiros por fazenda', () => {
    const { imoveis, codPorFazenda } = mapearImoveis(
      [
        { id: 'f2', created_at: '2026-02-01', nome: 'B', tipo_exploracao: 4, participacao_pct: 60 },
        { id: 'f1', created_at: '2026-01-01', nome: 'A', nirf: '1.234.567-8' },
      ],
      [{ fazenda_id: 'f2', tipo_contraparte: 3, cpf_cnpj: CPF2, nome: 'P', percentual: 40 }]
    );
    expect(codPorFazenda.get('f1')).toBe(1);
    expect(codPorFazenda.get('f2')).toBe(2);
    expect(imoveis[0].codItr).toBe('12345678');
    expect(imoveis[0]).toMatchObject({ tipoExploracao: 1, participacao: 100 });
    expect(imoveis[1].terceiros).toHaveLength(1);
    expect(imoveis[1].participacao).toBe(60);
  });

  it('colunas novas ausentes não quebram: saem vazias (a validação acusa)', () => {
    const { imoveis } = mapearImoveis([{ id: 'f', nome: 'Faz' }], []);
    expect(imoveis[0]).toMatchObject({ caepf: '', codMun: '', cep: '', codItr: '' });
  });
});

describe('derivarDeclarante', () => {
  it('empresa PJ usa CPF e nome do sócio; PF usa o próprio documento', () => {
    expect(
      derivarDeclarante({
        cnpj: '11.222.333/0001-81',
        socio_cpf: CPF,
        socio_nome: 'Sócio',
        nome: 'Empresa',
      })
    ).toMatchObject({ cpf: CPF, nome: 'Sócio' });
    expect(derivarDeclarante({ documento: CPF, nome: 'Fulano' })).toMatchObject({
      cpf: CPF,
      nome: 'Fulano',
    });
  });

  it('sem unidade devolve campos vazios sem lançar erro', () => {
    expect(derivarDeclarante(null)).toMatchObject({ cpf: '', nome: '', sitEspecial: 0 });
  });
});

describe('tipoLancamento', () => {
  it('receita vira 1 (ou 3 se for adiantamento) e despesa sempre 2', () => {
    expect(tipoLancamento('R', undefined)).toBe(1);
    expect(tipoLancamento('R', 3)).toBe(3);
    expect(tipoLancamento('D', 3)).toBe(2);
  });
});

describe('montarLCDPRInput + arquivo', () => {
  const unidade = {
    documento: CPF,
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
    { id: 'cx', created_at: '2026-01-02', banco: '', tipo: 'CAIXA' },
  ];
  const lancamentos = [
    {
      data_lancamento: '2026-03-01',
      fazenda_id: 'f1',
      cod_imovel: 'IMP001',
      cod_conta_bancaria: 'cc1',
      tipo: 'R',
      descricao: 'Venda de bezerros',
      cpf_cnpj_participante: CPF2,
      tipo_documento: 1,
      num_documento: 'NF 10',
      valor: '1500.50',
    },
    {
      data_lancamento: '2026-03-05',
      fazenda_id: null,
      cod_imovel: 'IMP001',
      cod_conta_bancaria: 'cx',
      tipo: 'D',
      descricao: 'Sal mineral',
      cpf_cnpj_participante: '11222333000181',
      valor: 200,
    },
    {
      data_lancamento: '2026-03-06',
      fazenda_id: null,
      cod_conta_bancaria: 'conta-apagada',
      tipo: 'D',
      descricao: 'Diesel',
      cpf_cnpj_participante: '11222333000181',
      valor: 100,
    },
  ];

  it('mapeia imóvel pela fazenda, conta pelo id (000 para caixa, 999 para conta inexistente)', () => {
    const { input, avisos } = montarLCDPRInput({
      ano: 2026,
      unidade,
      fazendas,
      contasBancarias,
      lancamentos,
    });
    expect(input.lancamentos.map((l) => l.codImovel)).toEqual([1, 1, 1]); // único imóvel
    expect(input.lancamentos.map((l) => l.codConta)).toEqual(['001', '000', '999']);
    expect(input.lancamentos[0]).toMatchObject({ tipoDoc: 1, tipoLanc: 1, valor: 1500.5 });
    expect(input.lancamentos[1]).toMatchObject({ tipoDoc: 6, tipoLanc: 2 });
    expect(avisos.some((a) => /não existe mais/.test(a))).toBe(true);
  });

  it('o conjunto montado gera arquivo coerente e passa na validação', () => {
    const { input } = montarLCDPRInput({
      ano: 2026,
      unidade,
      fazendas,
      contasBancarias,
      lancamentos,
    });
    expect(validarLCDPR(input).filter((p) => p.nivel === 'erro')).toEqual([]);
    const linhas = buildLCDPRFile(input).split('\r\n').slice(0, -1);
    expect(linhas.filter((l) => l.startsWith('0050'))).toEqual([
      '0050|001|BR|001|BB|1234|0000000000056789',
    ]);
    expect(linhas.find((l) => l.startsWith('Q100'))).toBe(
      'Q100|01032026|001|001|NF 10|1|Venda de bezerros|52998224725|1|150050|0|150050|P'
    );
    expect(linhas[linhas.length - 1].endsWith(`|${linhas.length}`)).toBe(true);
  });

  it('com a migration de cadastro ainda não aplicada, a validação lista pendências sem quebrar', () => {
    const { input } = montarLCDPRInput({
      ano: 2026,
      unidade: { documento: CPF, nome: 'Produtor' },
      fazendas: [{ id: 'f1', nome: 'Faz 1' }],
      contasBancarias: [],
      lancamentos: [],
    });
    const erros = validarLCDPR(input).filter((p) => p.nivel === 'erro');
    expect(erros.length).toBeGreaterThan(5);
    expect(() => buildLCDPRFile(input)).not.toThrow();
  });

  it('mais de um imóvel e lançamento sem fazenda: imóvel fica inválido (e a validação acusa)', () => {
    const { input, avisos } = montarLCDPRInput({
      ano: 2026,
      unidade,
      fazendas: [...fazendas, { id: 'f2', created_at: '2026-02-01', nome: 'Faz 2' }],
      contasBancarias,
      lancamentos: [lancamentos[1]],
    });
    expect(input.lancamentos[0].codImovel).toBe(0);
    expect(avisos.some((a) => /sem fazenda/.test(a))).toBe(true);
    expect(validarLCDPR(input).some((p) => /Imóvel 000/.test(p.mensagem))).toBe(true);
  });
});

describe('importação do Financeiro (regime de caixa)', () => {
  const parceiros = new Map<string, any>([
    ['p1', { id: 'p1', nome: 'Comprador', cnpj_cpf: '529.982.247-25' }],
    ['p2', { id: 'p2', nome: 'Fornecedor', cnpj_cpf: '' }],
  ]);
  const base = {
    tenantId: 't1',
    ano: 2026,
    parceiros,
    codImovelPorFazenda: new Map([['f1', 1]]),
    jaImportados: new Set<string>(),
  };

  it('dataCaixa converte timestamptz para o dia em São Paulo', () => {
    expect(dataCaixa('2026-03-01T01:00:00Z')).toBe('2026-02-28'); // 22h do dia 28 no Brasil
    expect(dataCaixa('2026-03-01T15:00:00+00:00')).toBe('2026-03-01');
    expect(dataCaixa('2026-07-09')).toBe('2026-07-09');
    expect(dataCaixa(null)).toBeNull();
    expect(dataCaixa('lixo')).toBeNull();
  });

  it('usa data de pagamento/recebimento e ignora o vencimento', () => {
    const r = montarLancamentosImportados({
      ...base,
      receber: [
        {
          id: 'r1',
          valor_total: 100,
          data_vencimento: '2026-12-31',
          data_recebimento: '2026-02-10T15:00:00Z',
          cliente_id: 'p1',
          fazenda_id: 'f1',
        },
      ],
      pagar: [
        {
          id: 'c1',
          valor_total: 50,
          data_vencimento: '2025-01-01',
          data_pagamento: '2026-04-20T15:00:00Z',
          fornecedor_id: 'p2',
        },
      ],
    });
    expect(r.linhas.map((l) => [l.tipo, l.data_lancamento])).toEqual([
      ['R', '2026-02-10'],
      ['D', '2026-04-20'],
    ]);
    expect(r.linhas[0]).toMatchObject({
      cpf_cnpj_participante: '52998224725',
      nome_participante: 'Comprador',
      cod_imovel: '001',
      origem: 'CONTAS_RECEBER',
      origem_id: 'r1',
      tipo_lanc: 1,
    });
    expect(r.linhas[1]).toMatchObject({ tipo_lanc: 2, cod_conta_bancaria: '999' });
    expect(r.semParticipante).toBe(1);
  });

  it('não importa título sem data de pagamento nem fora do ano-calendário', () => {
    const r = montarLancamentosImportados({
      ...base,
      receber: [
        { id: 'r1', valor_total: 10, data_vencimento: '2026-05-01', data_recebimento: null },
        { id: 'r2', valor_total: 10, data_recebimento: '2025-12-31T12:00:00Z' },
      ],
      pagar: [],
    });
    expect(r.linhas).toHaveLength(0);
    expect(r.semDataPagamento).toBe(1);
    expect(r.foraDoAno).toBe(1);
  });

  it('reimportar não duplica (origem_id já existente) e nem repete dentro do lote', () => {
    const entrada = {
      ...base,
      receber: [
        { id: 'r1', valor_total: 10, data_recebimento: '2026-05-01T15:00:00Z' },
        { id: 'r1', valor_total: 10, data_recebimento: '2026-05-01T15:00:00Z' },
        { id: 'r2', valor_total: 10, data_recebimento: '2026-05-02T15:00:00Z' },
      ],
      pagar: [],
    };
    const primeira = montarLancamentosImportados(entrada);
    expect(primeira.linhas.map((l) => l.origem_id)).toEqual(['r1', 'r2']);
    expect(primeira.duplicados).toBe(1);

    const segunda = montarLancamentosImportados({
      ...entrada,
      jaImportados: new Set(primeira.linhas.map((l) => String(l.origem_id))),
    });
    expect(segunda.linhas).toHaveLength(0);
    expect(segunda.duplicados).toBe(3);
  });

  it('ignora valores zerados', () => {
    const r = montarLancamentosImportados({
      ...base,
      receber: [{ id: 'r1', valor_total: 0, data_recebimento: '2026-05-01T15:00:00Z' }],
      pagar: [],
    });
    expect(r.linhas).toHaveLength(0);
  });

  it('removerColunasOpcionais e erroColunaAusente (migration não aplicada)', () => {
    expect(removerColunasOpcionais({ a: 1, tipo_documento: 6, tipo_lanc: 1 })).toEqual({ a: 1 });
    expect(erroColunaAusente({ code: 'PGRST204', message: 'x' })).toBe(true);
    expect(
      erroColunaAusente({
        message: "Could not find the 'tipo_documento' column of 'lcdpr_lancamentos'",
      })
    ).toBe(true);
    expect(erroColunaAusente({ code: '23505', message: 'duplicate key' })).toBe(false);
  });
});

describe('código do imóvel fixo (FIN-17)', () => {
  it('excluir uma fazenda não renumera as demais', () => {
    const { codPorFazenda } = mapearImoveis(
      [
        { id: 'b', created_at: '2026-02-01', lcdpr_cod_imovel: 2 },
        { id: 'c', created_at: '2026-03-01', lcdpr_cod_imovel: 3 },
        { id: 'novo', created_at: '2026-04-01' },
      ],
      []
    );
    expect([...codPorFazenda.entries()]).toEqual([
      ['b', 2],
      ['c', 3],
      ['novo', 1],
    ]);
  });
});
