import { describe, expect, it } from 'vitest';
import {
  algumPreenchido,
  dataIsoValida,
  ibgeDvValido,
  maskCAEPF,
  maskCEP,
  maskCpfCnpj,
  maskTelefone,
  montarCamposOpcionais,
  nomeDaConta,
  parsePercentual,
  resumirSomaImovel,
  sugerirCodigoBanco,
  validarCAEPF,
  validarCEP,
  validarCodigoBanco,
  validarCodMunIbge,
  validarCpfCnpj,
  validarDataSituacaoEspecial,
  validarEmail,
  validarParticipacao,
  validarPercentual,
  validarTelefone,
  validarTerceiro,
} from './lcdprCadastro';
import { acharMunicipio } from './ibge';

// CPF e CNPJ válidos (dígitos verificadores corretos)
const CPF = '529.982.247-25';
const CPF2 = '111.444.777-35';
const CNPJ = '11.222.333/0001-81';

describe('CEP', () => {
  it('aceita vazio e 8 dígitos (com ou sem máscara)', () => {
    expect(validarCEP('')).toBeNull();
    expect(validarCEP(undefined)).toBeNull();
    expect(validarCEP('78005-100')).toBeNull();
    expect(validarCEP('78005100')).toBeNull();
  });
  it('rejeita tamanho errado e zerado', () => {
    expect(validarCEP('7800')).toMatch(/8 dígitos/);
    expect(validarCEP('780051000')).toMatch(/8 dígitos/);
    expect(validarCEP('00000-000')).toMatch(/inválido/);
  });
  it('máscara', () => {
    expect(maskCEP('78005100')).toBe('78005-100');
    expect(maskCEP('78005-1009999')).toBe('78005-100');
    expect(maskCEP('780')).toBe('780');
  });
});

describe('código IBGE do município', () => {
  it('confere o dígito verificador de municípios reais', () => {
    ['5103403', '3550308', '3304557', '5300108', '5208707', '5002704'].forEach((c) =>
      expect(ibgeDvValido(c), c).toBe(true)
    );
  });
  it('detecta erro de digitação', () => {
    expect(ibgeDvValido('5103404')).toBe(false);
    expect(ibgeDvValido('3550309')).toBe(false);
  });
  it('validarCodMunIbge: vazio ok, 7 dígitos com DV ok, resto erra com mensagem', () => {
    expect(validarCodMunIbge('')).toBeNull();
    expect(validarCodMunIbge('5103403')).toBeNull();
    expect(validarCodMunIbge('510340')).toMatch(/7 dígitos/);
    expect(validarCodMunIbge('51034030')).toMatch(/7 dígitos/);
    expect(validarCodMunIbge('5103404')).toMatch(/dígito verificador/);
  });
});

describe('CAEPF, e-mail, telefone, banco', () => {
  it('CAEPF: 14 dígitos', () => {
    expect(validarCAEPF('')).toBeNull();
    expect(validarCAEPF('123.456.789/001-00')).toBeNull();
    expect(validarCAEPF('123.456.789')).toMatch(/14 dígitos/);
    expect(maskCAEPF('12345678900100')).toBe('123.456.789/001-00');
  });
  it('e-mail', () => {
    expect(validarEmail('')).toBeNull();
    expect(validarEmail('a@b.com')).toBeNull();
    expect(validarEmail('a@b', 'E-mail do contador')).toBe('E-mail do contador inválido.');
  });
  it('telefone com DDD', () => {
    expect(validarTelefone('')).toBeNull();
    expect(validarTelefone('(65) 99999-8888')).toBeNull();
    expect(validarTelefone('(65) 3333-4444')).toBeNull();
    expect(validarTelefone('99999-8888')).toMatch(/DDD/);
    expect(validarTelefone('(05) 99999-8888')).toMatch(/DDD/);
    expect(maskTelefone('65999998888')).toBe('(65) 99999-8888');
    expect(maskTelefone('6533334444')).toBe('(65) 3333-4444');
  });
  it('código do banco: 3 dígitos', () => {
    expect(validarCodigoBanco('')).toBeNull();
    expect(validarCodigoBanco('001')).toBeNull();
    expect(validarCodigoBanco('1')).toMatch(/3 dígitos/);
    expect(validarCodigoBanco('0001')).toMatch(/3 dígitos/);
    expect(validarCodigoBanco('abc')).toMatch(/3 dígitos/);
  });
  it('sugestão de banco pelo nome', () => {
    expect(sugerirCodigoBanco('Banco do Brasil S.A.')).toBe('001');
    expect(sugerirCodigoBanco('Itaú Unibanco')).toBe('341');
    expect(sugerirCodigoBanco('SICOOB Credicitrus')).toBe('756');
    expect(sugerirCodigoBanco('Caixa Econômica')).toBe('104');
    expect(sugerirCodigoBanco('237 - Bradesco')).toBe('237');
    expect(sugerirCodigoBanco('Banco Desconhecido')).toBeNull();
    expect(sugerirCodigoBanco('')).toBeNull();
  });
});

describe('situação especial do sócio', () => {
  it('data só é obrigatória quando a situação não é normal', () => {
    expect(validarDataSituacaoEspecial('', 0)).toBeNull();
    expect(validarDataSituacaoEspecial('', 1)).toMatch(/data da situação especial/);
    expect(validarDataSituacaoEspecial('2026-02-30', 2)).toMatch(/inválida/);
    expect(validarDataSituacaoEspecial('2026-02-28', 3)).toBeNull();
  });
  it('dataIsoValida', () => {
    expect(dataIsoValida('2024-02-29')).toBe(true);
    expect(dataIsoValida('2025-02-29')).toBe(false);
    expect(dataIsoValida('29/02/2024')).toBe(false);
  });
});

describe('CPF/CNPJ', () => {
  it('valida dígitos verificadores', () => {
    expect(validarCpfCnpj('', false)).toBeNull();
    expect(validarCpfCnpj('', true)).toMatch(/Informe/);
    expect(validarCpfCnpj(CPF, true)).toBeNull();
    expect(validarCpfCnpj(CNPJ, true)).toBeNull();
    expect(validarCpfCnpj('529.982.247-26', true)).toMatch(/CPF inválido/);
    expect(validarCpfCnpj('11.222.333/0001-82', true)).toMatch(/CNPJ inválido/);
    expect(validarCpfCnpj('12345', true)).toMatch(/11 dígitos/);
  });
  it('máscara alterna entre CPF e CNPJ', () => {
    expect(maskCpfCnpj('52998224725')).toBe('529.982.247-25');
    expect(maskCpfCnpj('11222333000181')).toBe('11.222.333/0001-81');
  });
});

describe('percentuais', () => {
  it('parsePercentual aceita vírgula', () => {
    expect(parsePercentual('33,5')).toBe(33.5);
    expect(parsePercentual('')).toBeNaN();
    expect(parsePercentual(12)).toBe(12);
  });
  it('validarPercentual: 0 < p <= 100 e 2 casas', () => {
    expect(validarPercentual('50')).toBeNull();
    expect(validarPercentual('100')).toBeNull();
    expect(validarPercentual('0,01')).toBeNull();
    expect(validarPercentual('0')).toMatch(/maior que 0/);
    expect(validarPercentual('100,01')).toMatch(/no máximo 100/);
    expect(validarPercentual('-5')).toMatch(/maior que 0/);
    expect(validarPercentual('abc')).toMatch(/inválido/);
    expect(validarPercentual('33,333')).toMatch(/2 casas/);
  });
  it('participação do declarante é opcional (vazio = 100%)', () => {
    expect(validarParticipacao('')).toBeNull();
    expect(validarParticipacao('60')).toBeNull();
    expect(validarParticipacao('120')).toMatch(/no máximo 100/);
  });
  it('resumirSomaImovel', () => {
    const r = resumirSomaImovel(60, [{ percentual: 25 }, { percentual: '15' }]);
    expect(r).toMatchObject({
      terceiros: 40,
      declarante: 60,
      total: 100,
      excede: false,
      diferenteDe100: false,
      restanteTerceiros: 60,
    });
    expect(resumirSomaImovel(null, [])).toMatchObject({ declarante: 100, total: 100 });
    expect(resumirSomaImovel(100, [{ percentual: 30 }]).diferenteDe100).toBe(true);
    // soma de ponto flutuante não gera falso "excede"
    expect(
      resumirSomaImovel(0.1, [{ percentual: 33.33 }, { percentual: 33.33 }, { percentual: 33.34 }])
    ).toMatchObject({ terceiros: 100, excede: false });
    expect(resumirSomaImovel(50, [{ percentual: 70 }, { percentual: 40 }]).excede).toBe(true);
  });
});

describe('validarTerceiro', () => {
  const base = { tipo_contraparte: 1, cpf_cnpj: CPF, nome: 'Fulano', percentual: 40 };

  it('aceita um terceiro válido', () => {
    expect(validarTerceiro(base, [])).toEqual({});
  });
  it('exige tipo, documento válido, nome e percentual', () => {
    const e = validarTerceiro(
      { tipo_contraparte: '', cpf_cnpj: '123', nome: ' ', percentual: '' },
      []
    );
    expect(Object.keys(e).sort()).toEqual(['cpf_cnpj', 'nome', 'percentual', 'tipo_contraparte']);
  });
  it('bloqueia documento repetido no imóvel, mas não o próprio registro em edição', () => {
    const existente = { ...base, id: 'a' };
    expect(validarTerceiro({ ...base, nome: 'Outro' }, [existente]).cpf_cnpj).toMatch(
      /já está cadastrado/
    );
    expect(validarTerceiro({ ...base, id: 'a' }, [existente])).toEqual({});
  });
  it('bloqueia soma de terceiros acima de 100% e informa quanto resta', () => {
    const existente = { ...base, id: 'a', percentual: 70 };
    const e = validarTerceiro({ ...base, cpf_cnpj: CPF2, percentual: 40 }, [existente]);
    expect(e.percentual).toMatch(/não pode passar de 100%/);
    expect(e.percentual).toMatch(/restam 30%/);
    // exatamente 100 passa
    expect(validarTerceiro({ ...base, cpf_cnpj: CPF2, percentual: 30 }, [existente])).toEqual({});
  });
  it('na edição, o percentual antigo do próprio registro não conta na soma', () => {
    const existente = { ...base, id: 'a', percentual: 70 };
    expect(validarTerceiro({ ...existente, percentual: 100 }, [existente])).toEqual({});
  });
  it('aceita CNPJ', () => {
    expect(validarTerceiro({ ...base, cpf_cnpj: CNPJ }, [])).toEqual({});
  });
});

describe('montarCamposOpcionais (não envia coluna nova vazia)', () => {
  const campos = {
    cep: '78005100',
    bairro: '',
    cod_mun_ibge: '',
    tipo_exploracao: 1,
    participacao_pct: 100,
  };
  const padroes = { tipo_exploracao: 1, participacao_pct: 100 };

  it('INSERT: só o preenchido e diferente do padrão do banco', () => {
    expect(montarCamposOpcionais(campos, null, padroes)).toEqual({ cep: '78005100' });
    expect(
      montarCamposOpcionais({ ...campos, tipo_exploracao: 3, participacao_pct: 50 }, null, padroes)
    ).toEqual({ cep: '78005100', tipo_exploracao: 3, participacao_pct: 50 });
  });
  it('UPDATE: campo esvaziado vira null só se a coluna existe na linha carregada', () => {
    const existente = { id: 'x', cep: '1', bairro: 'Centro' };
    expect(montarCamposOpcionais(campos, existente, padroes)).toEqual({
      cep: '78005100',
      bairro: null,
      tipo_exploracao: 1,
      participacao_pct: 100,
    });
  });
  it('UPDATE em banco sem as colunas: vazio nunca é citado', () => {
    expect(
      montarCamposOpcionais({ bairro: '', cod_mun_ibge: '' }, { id: 'x', nome: 'Faz' })
    ).toEqual({});
  });
  it('trata undefined/null como vazio', () => {
    expect(montarCamposOpcionais({ a: undefined, b: null, c: '  ' }, null)).toEqual({});
  });
  it('algumPreenchido', () => {
    expect(algumPreenchido(['', null, undefined])).toBe(false);
    expect(algumPreenchido(['', 'x'])).toBe(true);
    expect(algumPreenchido([1, 100], [1, 100])).toBe(false);
  });
});

describe('acharMunicipio (código IBGE por nome)', () => {
  const lista = [
    { nome: 'ÁGUA BOA', codigo_ibge: '5100201' },
    { nome: 'CUIABÁ', codigo_ibge: '5103403' },
  ];
  it('ignora acento e caixa', () => {
    expect(acharMunicipio(lista, 'cuiaba')?.codigo_ibge).toBe('5103403');
    expect(acharMunicipio(lista, 'Agua Boa')?.codigo_ibge).toBe('5100201');
  });
  it('não chuta quando não há correspondência exata', () => {
    expect(acharMunicipio(lista, 'Cuia')).toBeNull();
    expect(acharMunicipio(lista, '')).toBeNull();
  });
  it('os códigos da lista passam no DV', () => {
    lista.forEach((m) => expect(ibgeDvValido(m.codigo_ibge)).toBe(true));
  });
});

describe('nomeDaConta (V-14)', () => {
  it('dinheiro em mãos não precisa de banco: vale o nome que a pessoa deu', () => {
    expect(nomeDaConta({ tipo: 'CAIXA', banco: '', descricao: ' Caixa da sede ' })).toBe(
      'Caixa da sede'
    );
    // caixa antigo, gravado só com o "banco"
    expect(nomeDaConta({ tipo: 'CAIXA', banco: 'Cofre', descricao: null })).toBe('Cofre');
    expect(nomeDaConta({ tipo: 'CAIXA' })).toBe('');
  });
  it('conta de banco continua exigindo o banco, mesmo com apelido', () => {
    expect(nomeDaConta({ tipo: 'CONTA CORRENTE', banco: '', descricao: 'Principal' })).toBe('');
    expect(nomeDaConta({ tipo: 'CONTA CORRENTE', banco: 'Sicredi' })).toBe('Sicredi');
  });
});
