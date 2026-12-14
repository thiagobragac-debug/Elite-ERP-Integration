import { describe, expect, it } from 'vitest';
import {
  ENDERECO_VAZIO,
  argumentosDaRpc,
  documentoValido,
  formularioDeTenant,
  validarDadosDeCobranca,
  type DadosDeCobrancaForm,
} from './dadosDeCobranca';

const base: DadosDeCobrancaForm = {
  document: '529.982.247-25',
  razaoSocial: '',
  email: '',
  endereco: { ...ENDERECO_VAZIO },
};

describe('documentoValido', () => {
  it('aceita CPF e CNPJ com dígito verificador, com ou sem máscara', () => {
    expect(documentoValido('529.982.247-25')).toBe(true);
    expect(documentoValido('52998224725')).toBe(true);
    expect(documentoValido('11.222.333/0001-81')).toBe(true);
  });
  it('recusa dígito errado, repetido, curto e vazio', () => {
    expect(documentoValido('529.982.247-26')).toBe(false);
    expect(documentoValido('11111111111')).toBe(false);
    expect(documentoValido('123')).toBe(false);
    expect(documentoValido('')).toBe(false);
    expect(documentoValido(null)).toBe(false);
  });
});

describe('validarDadosDeCobranca', () => {
  it('só o documento já basta (endereço e e-mail são opcionais)', () => {
    expect(validarDadosDeCobranca(base)).toEqual([]);
  });
  it('documento inválido', () => {
    expect(validarDadosDeCobranca({ ...base, document: '123' })).toEqual([
      'Informe um CPF ou CNPJ válido.',
    ]);
  });
  it('e-mail financeiro malformado', () => {
    expect(validarDadosDeCobranca({ ...base, email: 'sem-arroba' })).toEqual([
      'Informe um e-mail financeiro válido.',
    ]);
  });
  it('endereço pela metade é recusado; vazio ou completo passa', () => {
    const meio = { ...base, endereco: { ...ENDERECO_VAZIO, cep: '74000000', rua: 'Rua 1' } };
    expect(validarDadosDeCobranca(meio)[0]).toMatch(/Endereço incompleto/);
    const completo = {
      ...base,
      endereco: {
        cep: '74.000-000',
        rua: 'Rua 1',
        numero: '10',
        bairro: 'Centro',
        cidade: 'Goiânia',
        uf: 'GO',
      },
    };
    expect(validarDadosDeCobranca(completo)).toEqual([]);
  });
});

describe('argumentosDaRpc', () => {
  it('manda só dígitos do documento e CEP, UF em maiúsculas, vazios como null', () => {
    const a = argumentosDaRpc(
      {
        document: '11.222.333/0001-81',
        razaoSocial: '  ZZ Agro ',
        email: '',
        endereco: {
          cep: '74.000-000',
          rua: 'Rua 1',
          numero: '10',
          bairro: 'Centro',
          cidade: 'Goiânia',
          uf: 'go',
        },
      },
      't1'
    );
    expect(a).toEqual({
      p_document: '11222333000181',
      p_razao_social: 'ZZ Agro',
      p_email: null,
      p_endereco: {
        cep: '74000000',
        rua: 'Rua 1',
        numero: '10',
        bairro: 'Centro',
        cidade: 'Goiânia',
        uf: 'GO',
      },
      p_tenant: 't1',
    });
  });
  it('sem endereço manda null (não um objeto vazio)', () => {
    expect(argumentosDaRpc(base, 't1').p_endereco).toBeNull();
  });
});

describe('formularioDeTenant', () => {
  it('lê documento, e-mail e settings.cobranca', () => {
    const f = formularioDeTenant({
      document: '11222333000181',
      email: 'a@b.com',
      settings: {
        cobranca: { razao_social: 'ZZ Ltda', endereco: { cep: '74000000', rua: 'Rua 1' } },
      },
    });
    expect(f.document).toBe('11222333000181');
    expect(f.razaoSocial).toBe('ZZ Ltda');
    expect(f.endereco).toMatchObject({ cep: '74000000', rua: 'Rua 1', numero: '' });
  });
  it('tenant sem nada gera formulário vazio', () => {
    expect(formularioDeTenant({})).toEqual({
      document: '',
      razaoSocial: '',
      email: '',
      endereco: ENDERECO_VAZIO,
    });
  });
});
