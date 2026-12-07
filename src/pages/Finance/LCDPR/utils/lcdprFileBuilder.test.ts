import { describe, it, expect } from 'vitest';
import {
  buildLCDPR,
  buildLCDPRFile,
  centavos,
  fmtDataLCDPR,
  fmtMesLCDPR,
  sanitizarTexto,
  validarLCDPR,
  LCDPR_COD_VER,
  type LCDPRInput,
} from './lcdprFileBuilder';

// CPF/CNPJ válidos (dígitos verificadores corretos) usados só nos testes.
const CPF_DECLARANTE = '11144477735';
const CPF_COMPRADOR = '52998224725';
const CNPJ_FORNECEDOR = '11222333000181';

const base = (): LCDPRInput => ({
  anoCalendario: 2026,
  declarante: {
    cpf: CPF_DECLARANTE,
    nome: 'JOSE DA SILVA',
    indSitIniPer: 0,
    sitEspecial: 0,
    endereco: 'RODOVIA BR 163 KM 20',
    numero: 'S/N',
    complemento: '',
    bairro: 'ZONA RURAL',
    uf: 'MT',
    codMun: '5107925',
    cep: '78850000',
    telefone: '66999998888',
    email: 'produtor@exemplo.com.br',
  },
  contador: {
    nome: 'MARIA CONTADORA',
    cpfCnpj: CPF_COMPRADOR,
    crc: 'MT123456/O',
    email: 'contador@exemplo.com.br',
    telefone: '6633334444',
  },
  imoveis: [
    {
      codImovel: 1,
      nome: 'FAZENDA TUDO CERTO',
      codItr: '12345678',
      caepf: '12345678901234',
      inscrEstadual: '1234567890',
      endereco: 'ESTRADA VICINAL 5',
      numero: '',
      complemento: '',
      bairro: 'DISTRITO DO MEIO',
      uf: 'MT',
      codMun: '5107925',
      cep: '78850000',
      tipoExploracao: 1,
      participacao: 100,
    },
  ],
  contas: [
    {
      codConta: 1,
      banco: '001',
      nomeBanco: 'BANCO DO BRASIL',
      agencia: '1234',
      numConta: '123456789',
    },
  ],
  lancamentos: [
    {
      data: '2026-01-02',
      codImovel: 1,
      codConta: '001',
      numDoc: '2',
      tipoDoc: 3,
      hist: 'Venda de 100 sacas de milho',
      idPartic: CPF_COMPRADOR,
      tipoLanc: 1,
      valor: 10000,
    },
    {
      data: '2026-01-02',
      codImovel: 1,
      codConta: '001',
      numDoc: '3',
      tipoDoc: 1,
      hist: 'Pagamento de sementes e outros insumos',
      idPartic: CNPJ_FORNECEDOR,
      tipoLanc: 2,
      valor: 5000,
    },
  ],
});

const linhasDe = (txt: string) => txt.split('\r\n').slice(0, -1);

describe('formatação básica', () => {
  it('converte reais em centavos sem erro de ponto flutuante', () => {
    expect(centavos(1255.42)).toBe(125542);
    expect(centavos(0.1 + 0.2)).toBe(30);
    expect(centavos(10000)).toBe(1000000);
    expect(centavos('abc')).toBe(0);
  });

  it('formata data como ddmmaaaa e mês como mmaaaa (não aaaamm)', () => {
    expect(fmtDataLCDPR('2019-01-02')).toBe('02012019');
    expect(fmtDataLCDPR('2019-01-02T10:00:00Z')).toBe('02012019');
    expect(fmtMesLCDPR('2019-01-31')).toBe('012019');
    expect(fmtDataLCDPR('')).toBe('');
  });

  it('remove pipe, quebras de linha e controle dos textos', () => {
    expect(sanitizarTexto('a|b\r\nc\td  e')).toBe('a b c d e');
    expect(sanitizarTexto('abcdef', 3)).toBe('abc');
  });
});

describe('estrutura do arquivo', () => {
  const { conteudo } = buildLCDPR(base());
  const linhas = linhasDe(conteudo);

  it('usa CRLF em todas as linhas e não tem BOM', () => {
    expect(conteudo.endsWith('\r\n')).toBe(true);
    expect(conteudo.replace(/\r\n/g, '')).not.toMatch(/[\r\n]/);
    expect(conteudo.charCodeAt(0)).not.toBe(0xfeff);
  });

  it('não coloca pipe no início nem no fim da linha', () => {
    linhas.forEach((l) => {
      expect(l.startsWith('|')).toBe(false);
      expect(l.endsWith('|')).toBe(false);
    });
  });

  it('respeita a ordem 0000, 0010, 0030, 0040, 0050, Q100, Q200, 9999', () => {
    expect(linhas.map((l) => l.split('|')[0])).toEqual([
      '0000',
      '0010',
      '0030',
      '0040',
      '0050',
      'Q100',
      'Q100',
      'Q200',
      '9999',
    ]);
  });

  it('0000: layout do manual (versão 0013, datas ddmmaaaa, DT_SIT_ESP vazia)', () => {
    expect(LCDPR_COD_VER).toBe('0013');
    expect(linhas[0]).toBe(
      `0000|LCDPR|0013|${CPF_DECLARANTE}|JOSE DA SILVA|0|0||01012026|31122026`
    );
    expect(linhas[0].split('|')).toHaveLength(10);
  });

  it('0000: situação especial preenche DT_SIT_ESP', () => {
    const i = base();
    i.declarante.sitEspecial = 1;
    i.declarante.dtSitEsp = '2026-05-10';
    expect(linhasDe(buildLCDPRFile(i))[0]).toContain('|0|1|10052026|01012026|31122026');
  });

  it('0010: forma de apuração', () => {
    expect(linhas[1]).toBe('0010|1');
  });

  it('0030: 10 campos na ordem do leiaute', () => {
    const c = linhas[2].split('|');
    expect(c).toHaveLength(10);
    expect(linhas[2]).toBe(
      '0030|RODOVIA BR 163 KM 20|S/N||ZONA RURAL|MT|5107925|78850000|66999998888|produtor@exemplo.com.br'
    );
  });

  it('0040: 17 campos, código com 3 dígitos, BR/BRL e participação 10000', () => {
    const c = linhas[3].split('|');
    expect(c).toHaveLength(17);
    expect(linhas[3]).toBe(
      '0040|001|BR|BRL|12345678|12345678901234|00001234567890|FAZENDA TUDO CERTO|ESTRADA VICINAL 5|||DISTRITO DO MEIO|MT|5107925|78850000|1|10000'
    );
  });

  it('0045 vem logo após o 0040 do imóvel, com percentual de 5 posições', () => {
    const i = base();
    i.imoveis[0].tipoExploracao = 2;
    i.imoveis[0].participacao = 94.8;
    i.imoveis[0].terceiros = [
      { tipoContraparte: 3, cpfCnpj: '123.456.789-12', nome: 'JOAO DE SOUSA', percentual: 5.2 },
    ];
    const l = linhasDe(buildLCDPRFile(i));
    expect(l[3].endsWith('|2|09480')).toBe(true);
    expect(l[4]).toBe('0045|001|3|12345678912|JOAO DE SOUSA|00520');
    expect(l[5].startsWith('0050|')).toBe(true);
  });

  it('0050: banco com 3 dígitos, agência com 4 e conta com 16 (zeros à esquerda)', () => {
    expect(linhas[4]).toBe('0050|001|BR|001|BANCO DO BRASIL|1234|0000000123456789');
    expect(linhas[4].split('|')).toHaveLength(7);
  });
});

describe('Q100, Q200 e saldos', () => {
  const r = buildLCDPR(base());
  const l = linhasDe(r.conteudo);

  it('Q100: campos na ordem do leiaute, valores sem separador decimal', () => {
    expect(l[5]).toBe(
      `Q100|02012026|001|001|2|3|Venda de 100 sacas de milho|${CPF_COMPRADOR}|1|1000000|0|1000000|P`
    );
    expect(l[5].split('|')).toHaveLength(13);
  });

  it('Q100: despesa usa VL_SAIDA e o saldo acumulado diminui', () => {
    expect(l[6]).toBe(
      `Q100|02012026|001|001|3|1|Pagamento de sementes e outros insumos|${CNPJ_FORNECEDOR}|2|0|500000|500000|P`
    );
  });

  it('saldo negativo vira valor absoluto com natureza N', () => {
    const i = base();
    i.lancamentos = [i.lancamentos[1]]; // só a despesa de 5.000
    const res = buildLCDPR(i);
    const q = linhasDe(res.conteudo).find((x) => x.startsWith('Q100'))!;
    expect(q.endsWith('|2|0|500000|500000|N')).toBe(true);
    expect(res.saldoFinalCent).toBe(-500000);
  });

  it('ordena por data mantendo a ordem original no mesmo dia e acumula o saldo', () => {
    const i = base();
    i.lancamentos = [
      { ...i.lancamentos[0], data: '2026-03-10', valor: 100 },
      { ...i.lancamentos[0], data: '2026-01-05', valor: 50 },
      { ...i.lancamentos[1], data: '2026-02-01', valor: 20 },
    ];
    const res = buildLCDPR(i);
    expect(res.q100.map((x) => x.data)).toEqual(['2026-01-05', '2026-02-01', '2026-03-10']);
    expect(res.q100.map((x) => x.saldoCent)).toEqual([5000, 3000, 13000]);
  });

  it('TIPO_LANC 3 (adiantamento) conta como entrada', () => {
    const i = base();
    i.lancamentos = [{ ...i.lancamentos[0], tipoLanc: 3, valor: 10 }];
    const q = linhasDe(buildLCDPRFile(i)).find((x) => x.startsWith('Q100'))!;
    expect(q).toContain('|3|1000|0|1000|P');
  });

  it('Q200: mês mmaaaa, saldo cumulativo até o mês e só meses com movimento', () => {
    const i = base();
    i.lancamentos = [
      { ...i.lancamentos[0], data: '2026-01-10', valor: 100000 },
      { ...i.lancamentos[1], data: '2026-01-20', valor: 85000 },
      { ...i.lancamentos[0], data: '2026-02-03', valor: 90000 },
      { ...i.lancamentos[1], data: '2026-02-04', valor: 93000 },
    ];
    const res = buildLCDPR(i);
    const q200 = linhasDe(res.conteudo).filter((x) => x.startsWith('Q200'));
    // Mesmo exemplo numérico do manual (jan: +15.000; fev: -3.000 => 12.000 acumulado)
    expect(q200).toEqual([
      'Q200|012026|10000000|8500000|1500000|P',
      'Q200|022026|9000000|9300000|1200000|P',
    ]);
  });

  it('Q200: saldo cumulativo negativo recebe natureza N', () => {
    const i = base();
    i.lancamentos = [
      { ...i.lancamentos[0], data: '2026-01-10', valor: 10 },
      { ...i.lancamentos[1], data: '2026-02-10', valor: 50 },
    ];
    const q200 = linhasDe(buildLCDPRFile(i)).filter((x) => x.startsWith('Q200'));
    expect(q200[1]).toBe('Q200|022026|0|5000|4000|N');
  });

  it('último saldo do Q100 = saldo do Q200 do último mês', () => {
    const res = buildLCDPR(base());
    expect(res.q100[res.q100.length - 1].saldoCent).toBe(res.q200[res.q200.length - 1].saldoCent);
  });
});

describe('9999 e contagem de linhas', () => {
  it('QTD_LIN inclui todas as linhas, inclusive 0000 e 9999', () => {
    const res = buildLCDPR(base());
    const l = linhasDe(res.conteudo);
    const ultimo = l[l.length - 1].split('|');
    expect(ultimo[0]).toBe('9999');
    expect(Number(ultimo[ultimo.length - 1])).toBe(l.length);
    expect(res.totalLinhas).toBe(l.length);
    expect(ultimo).toHaveLength(7);
  });

  it('9999 traz contador (nome, CPF, CRC, e-mail, fone) na ordem do leiaute', () => {
    const l = linhasDe(buildLCDPRFile(base()));
    expect(l[l.length - 1]).toBe(
      `9999|MARIA CONTADORA|${CPF_COMPRADOR}|MT123456/O|contador@exemplo.com.br|6633334444|${l.length}`
    );
  });

  it('contador ausente: campos vazios mas QTD_LIN presente', () => {
    const i = base();
    i.contador = null;
    const l = linhasDe(buildLCDPRFile(i));
    expect(l[l.length - 1]).toBe(`9999||||||${l.length}`);
    expect(l[l.length - 1].split('|')).toHaveLength(7);
  });

  it('a contagem acompanha 0045, vários 0050 e vários Q100/Q200', () => {
    const i = base();
    i.imoveis[0].tipoExploracao = 4;
    i.imoveis[0].participacao = 50;
    i.imoveis[0].terceiros = [
      { tipoContraparte: 3, cpfCnpj: CPF_COMPRADOR, nome: 'PARCEIRO', percentual: 50 },
    ];
    i.contas.push({
      codConta: 2,
      banco: '237',
      nomeBanco: 'BRADESCO',
      agencia: '1',
      numConta: '9',
    });
    i.lancamentos.push({ ...i.lancamentos[0], data: '2026-07-01' });
    const l = linhasDe(buildLCDPRFile(i));
    // 0000,0010,0030,0040,0045,0050x2,Q100x3,Q200x2,9999
    expect(l).toHaveLength(13);
    expect(l[l.length - 1].endsWith('|13')).toBe(true);
  });
});

describe('validarLCDPR', () => {
  const erros = (i: LCDPRInput) => validarLCDPR(i).filter((p) => p.nivel === 'erro');

  it('entrada completa e correta não gera erros', () => {
    expect(erros(base())).toEqual([]);
  });

  it('acusa CPF do declarante inválido (dígito verificador)', () => {
    const i = base();
    i.declarante.cpf = '11144477736';
    expect(erros(i).some((e) => e.registro === '0000' && /CPF/.test(e.mensagem))).toBe(true);
  });

  it('acusa campos do 0030 ausentes (endereço, município, CEP, e-mail)', () => {
    const i = base();
    i.declarante = {
      ...i.declarante,
      endereco: '',
      numero: '',
      bairro: '',
      uf: '',
      codMun: '',
      cep: '',
      email: '',
    };
    const e = erros(i).filter((x) => x.registro === '0030');
    expect(e.length).toBeGreaterThanOrEqual(7);
  });

  it('acusa 0040 sem CAFIR/CAEPF/IBGE e 0045 obrigatório em condomínio', () => {
    const i = base();
    i.imoveis[0] = {
      ...i.imoveis[0],
      codItr: '',
      caepf: '',
      codMun: '',
      tipoExploracao: 2,
      participacao: 50,
    };
    const msgs = erros(i).map((e) => e.mensagem);
    expect(msgs.some((m) => /CAFIR/.test(m))).toBe(true);
    expect(msgs.some((m) => /IBGE/.test(m))).toBe(true);
    expect(msgs.some((m) => /terceiros \(0045\)/.test(m))).toBe(true);
  });

  it('CAEPF é exigido só na exploração individual', () => {
    const i = base();
    i.imoveis[0].caepf = '';
    expect(erros(i).some((e) => /CAEPF/.test(e.mensagem))).toBe(true);
  });

  it('exige ao menos um imóvel e uma conta bancária', () => {
    const i = base();
    i.imoveis = [];
    i.contas = [];
    const e = erros(i);
    expect(e.some((x) => x.registro.startsWith('0040'))).toBe(true);
    expect(e.some((x) => x.registro.startsWith('0050'))).toBe(true);
  });

  it('acusa conta sem código de banco ou com agência de mais de 4 dígitos', () => {
    const i = base();
    i.contas[0] = { codConta: 1, banco: '', nomeBanco: 'X', agencia: '12345', numConta: '1' };
    const e = erros(i).map((x) => x.mensagem);
    expect(e.some((m) => /compensação/.test(m))).toBe(true);
    expect(e.some((m) => /Agência/.test(m))).toBe(true);
  });

  it('Q100: data fora do ano, participante vazio/ inválido, valor zero e histórico vazio', () => {
    const i = base();
    i.lancamentos = [
      { ...i.lancamentos[0], data: '2025-12-31' },
      { ...i.lancamentos[0], idPartic: '' },
      { ...i.lancamentos[0], idPartic: '12345678900' },
      { ...i.lancamentos[0], valor: 0 },
      { ...i.lancamentos[0], hist: '  ' },
    ];
    const msgs = erros(i).map((x) => x.mensagem);
    expect(msgs.some((m) => /fora do ano-calendário 2026/.test(m))).toBe(true);
    expect(msgs.some((m) => /Participante \(CPF\/CNPJ\) não informado/.test(m))).toBe(true);
    expect(msgs.some((m) => /participante inválido/.test(m))).toBe(true);
    expect(msgs.some((m) => /Valor deve ser maior/.test(m))).toBe(true);
    expect(msgs.some((m) => /Histórico não informado/.test(m))).toBe(true);
  });

  it('Q100: imóvel ou conta inexistentes no cadastro', () => {
    const i = base();
    i.lancamentos = [{ ...i.lancamentos[0], codImovel: 7, codConta: '005' }];
    const msgs = erros(i).map((x) => x.mensagem);
    expect(msgs.some((m) => /Imóvel 007/.test(m))).toBe(true);
    expect(msgs.some((m) => /Conta 005/.test(m))).toBe(true);
  });

  it('contas 000 (espécie) e 999 (numerário em trânsito) são aceitas', () => {
    const i = base();
    i.lancamentos = [
      { ...i.lancamentos[0], codConta: '000' },
      { ...i.lancamentos[1], codConta: '999' },
    ];
    expect(erros(i)).toEqual([]);
  });

  it('situação especial exige data; contador com CPF inválido é erro', () => {
    const i = base();
    i.declarante.sitEspecial = 2;
    i.contador = { cpfCnpj: '11111111111' };
    const e = erros(i);
    expect(e.some((x) => /data da situação especial/.test(x.mensagem))).toBe(true);
    expect(e.some((x) => x.registro === '9999')).toBe(true);
  });

  it('avisa quando a soma das participações não fecha 100%', () => {
    const i = base();
    i.imoveis[0].tipoExploracao = 4;
    i.imoveis[0].participacao = 50;
    i.imoveis[0].terceiros = [
      { tipoContraparte: 3, cpfCnpj: CPF_COMPRADOR, nome: 'PARCEIRO', percentual: 30 },
    ];
    const av = validarLCDPR(i).filter((p) => p.nivel === 'aviso');
    expect(av.some((a) => /diferente de 100%/.test(a.mensagem))).toBe(true);
  });
});
