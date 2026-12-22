import { describe, expect, it } from 'vitest';
import {
  TIPOS_IMPORTACAO,
  modeloImportacao,
  relatorioImportacao,
  validarImportacao,
  type TipoImportacao,
} from './cadastroImport';
import { parseCsvText } from './animalImport';

describe('importação de cadastros', () => {
  it('o exemplo de cada modelo passa na própria validação', () => {
    for (const tipo of Object.keys(TIPOS_IMPORTACAO) as TipoImportacao[]) {
      const v = validarImportacao(tipo, parseCsvText(modeloImportacao(tipo)));
      expect(v.faltando).toEqual([]);
      expect(v.linhas.flatMap((l) => l.erros)).toEqual([]);
    }
  });

  it('parceiros: CNPJ inválido, sem papel e repetido na planilha', () => {
    const v = validarImportacao('parceiros', [
      ['Razão Social', 'CNPJ', 'Fornecedor'],
      ['Um', '11.111.111/1111-11', 'S'],
      ['Dois', '11222333000181', ''],
      ['Três', '11222333000181', 'S'],
      ['Três', '', 'S'],
      ['', '', ''],
    ]);
    expect(v.linhas.map((l) => l.linha)).toEqual([2, 3, 4, 5]);
    expect(v.linhas[0].erros).toContain('CNPJ/CPF inválido.');
    expect(v.linhas[1].erros[0]).toMatch(/cliente e\/ou fornecedor/);
    expect(v.linhas[2].payload).toMatchObject({
      cnpj_cpf: '11.222.333/0001-81',
      tipo_pessoa: 'PJ',
      is_supplier: true,
      is_customer: false,
    });
    expect(v.linhas[3].erros).toContain('Repetido nesta planilha.');
  });

  it('títulos: número e data brasileiros; erros por linha e colunas faltando', () => {
    const v = validarImportacao('pagar', [
      ['Descrição', 'Valor', 'Vencimento', 'Fornecedor'],
      ['Ração', '1.250,50', '15/01/2027', 'Agro'],
      ['Sal', '0', '31/02/2027', ''],
    ]);
    expect(v.linhas[0].payload).toMatchObject({
      valor: 1250.5,
      vencimento: '2027-01-15',
      parceiro: 'Agro',
    });
    expect(v.linhas[1].payload).toBeNull();
    expect(v.linhas[1].erros).toHaveLength(2);
    expect(validarImportacao('pastos', [['nome']]).faltando).toEqual(['area']);
  });

  it('relatório traz só o que não entrou', () => {
    const v = validarImportacao('pastos', [
      ['nome', 'area'],
      ['A', '10'],
      ['B', '-1'],
      ['C', '5'],
    ]);
    const csv = relatorioImportacao(v.linhas, [{ linha: 4, erro: 'já existe' }]);
    expect(parseCsvText(csv).map((l) => l[0])).toEqual(['linha', '3', '4']);
  });
});
