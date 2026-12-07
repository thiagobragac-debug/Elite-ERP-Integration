/**
 * LCDPR File Builder: gera o arquivo .txt do Livro Caixa Digital do Produtor Rural
 * seguindo o leiaute 1.3 (ADE COPES/RFB 1/2020) e o Manual de Preenchimento do LCDPR.
 *
 * Regras do arquivo (Manual, cap. 2), conferidas no PDF oficial da Receita:
 *  - texto UTF-8 (sem BOM), registros iniciando na coluna 1, campos separados por "|";
 *    o pipe NAO vai no inicio nem no fim da linha (apenas entre campos; campo vazio = "||");
 *  - fim de linha CR+LF em todas as linhas;
 *  - datas ddmmaaaa; periodo (Q200.MES) mmaaaa;
 *  - numericos com casas decimais SEM separador (R$ 10.000,00 -> 1000000; 100% -> 10000);
 *  - CPF/CNPJ/CEP so digitos, com zeros a esquerda; campos N de tamanho fixo (ex.: COD_IMOVEL 3,
 *    COD_CONTA 3, BANCO 3, CAD_ITR 8) levam zeros a esquerda;
 *  - 9999.QTD_LIN = total de registros (linhas) do arquivo, incluindo 0000 e 9999.
 *
 * ATENCAO: nao ha validacao oficial automatizada neste projeto. O arquivo deve ser conferido no
 * validador da Receita Federal antes de qualquer entrega.
 */
import { isValidCNPJ, isValidCPF } from '../../../../utils/validators';

// ─── Constantes do leiaute ──────────────────────────────────────────────────────

/** Manual, exemplo do registro 0000: "0013 = versao 1.3 do leiaute". */
export const LCDPR_COD_VER = '0013';
export const LCDPR_NOME_ESC = 'LCDPR';
export const LCDPR_LEIAUTE_DESCRICAO = 'Leiaute 1.3 (ADE COPES/RFB nº 1/2020)';

export type LCDPRTipoLanc = 1 | 2 | 3;
export type LCDPRTipoDoc = 1 | 2 | 3 | 4 | 5 | 6;
export type LCDPRTipoExploracao = 1 | 2 | 3 | 4 | 5 | 6;
export type LCDPRTipoContraparte = 1 | 2 | 3 | 4 | 5;

export const TIPO_DOC_LABEL: Record<LCDPRTipoDoc, string> = {
  1: 'Nota Fiscal',
  2: 'Fatura',
  3: 'Recibo',
  4: 'Contrato',
  5: 'Folha de Pagamento',
  6: 'Outros',
};

export const TIPO_LANC_LABEL: Record<LCDPRTipoLanc, string> = {
  1: 'Receita da atividade rural',
  2: 'Despesas de custeio e investimentos',
  3: 'Receita de produtos entregues no ano referente a adiantamento de recursos financeiros',
};

export const TIPO_EXPLORACAO_LABEL: Record<LCDPRTipoExploracao, string> = {
  1: 'Exploração individual (imóvel próprio)',
  2: 'Condomínio',
  3: 'Imóvel arrendado',
  4: 'Parceria',
  5: 'Comodato',
  6: 'Outros',
};

export const TIPO_CONTRAPARTE_LABEL: Record<LCDPRTipoContraparte, string> = {
  1: 'Condômino',
  2: 'Arrendador',
  3: 'Parceiro',
  4: 'Comodante',
  5: 'Outro',
};

// ─── Modelos de entrada ─────────────────────────────────────────────────────────

export interface LCDPRDeclarante {
  cpf: string;
  nome: string;
  /** 0 = regular (inicio em 1o de janeiro); 1 = abertura; 2 = inicio de obrigatoriedade no ano */
  indSitIniPer: 0 | 1 | 2;
  /** 0 normal; 1 falecimento; 2 espolio; 3 saida definitiva do pais */
  sitEspecial: 0 | 1 | 2 | 3;
  /** AAAA-MM-DD; obrigatorio quando sitEspecial != 0 */
  dtSitEsp?: string | null;
  /** AAAA-MM-DD; so usado quando indSitIniPer != 0 (inicio do periodo) */
  dtIni?: string | null;
  // Registro 0030
  endereco?: string | null;
  numero?: string | null;
  complemento?: string | null;
  bairro?: string | null;
  uf?: string | null;
  codMun?: string | null;
  cep?: string | null;
  telefone?: string | null;
  email?: string | null;
}

export interface LCDPRContador {
  nome?: string | null;
  cpfCnpj?: string | null;
  crc?: string | null;
  email?: string | null;
  telefone?: string | null;
}

export interface LCDPRTerceiro {
  tipoContraparte: LCDPRTipoContraparte;
  cpfCnpj: string;
  nome: string;
  /** percentual (ex.: 5.2 para 5,2%) */
  percentual: number;
}

export interface LCDPRImovel {
  /** codigo sequencial 1..999 (impresso com 3 digitos) */
  codImovel: number;
  nome: string;
  /** CAFIR / NIRF com DV (8 digitos) */
  codItr?: string | null;
  caepf?: string | null;
  inscrEstadual?: string | null;
  endereco?: string | null;
  numero?: string | null;
  complemento?: string | null;
  bairro?: string | null;
  uf?: string | null;
  codMun?: string | null;
  cep?: string | null;
  tipoExploracao: LCDPRTipoExploracao;
  /** participacao do declarante em percentual (100 = 100%) */
  participacao: number;
  terceiros?: LCDPRTerceiro[];
}

export interface LCDPRConta {
  /** codigo sequencial 1..999 (impresso com 3 digitos); 000 e 999 sao reservados */
  codConta: number;
  /** codigo de compensacao STR do Banco Central (3 digitos) */
  banco?: string | null;
  nomeBanco?: string | null;
  /** agencia sem digito verificador */
  agencia?: string | null;
  /** conta com digito verificador */
  numConta?: string | null;
}

export interface LCDPRLancamento {
  /** AAAA-MM-DD */
  data: string;
  /** codigo do imovel (0040); "000" apenas para despesas de condominio/parceria (uso avancado) */
  codImovel: number;
  /** "000" = especie; "999" = numerario em transito; demais = codigo do 0050 */
  codConta: string;
  numDoc?: string | null;
  tipoDoc: LCDPRTipoDoc;
  hist: string;
  /** CPF/CNPJ do participante */
  idPartic: string;
  tipoLanc: LCDPRTipoLanc;
  /** valor positivo em reais */
  valor: number;
}

export interface LCDPRInput {
  anoCalendario: number;
  /** 1 = Livro Caixa; 2 = art. 5o da Lei 8.023/90 (20% da receita bruta) */
  formaApur?: 1 | 2;
  declarante: LCDPRDeclarante;
  contador?: LCDPRContador | null;
  imoveis: LCDPRImovel[];
  contas: LCDPRConta[];
  lancamentos: LCDPRLancamento[];
}

export interface LCDPRPendencia {
  nivel: 'erro' | 'aviso';
  registro: string;
  mensagem: string;
}

export interface LCDPRResultado {
  conteudo: string;
  totalLinhas: number;
  q100: Array<{
    data: string;
    entradaCent: number;
    saidaCent: number;
    saldoCent: number;
  }>;
  q200: Array<{
    mes: string;
    entradaCent: number;
    saidaCent: number;
    saldoCent: number;
  }>;
  saldoFinalCent: number;
}

// ─── Utilitarios de formatacao ──────────────────────────────────────────────────

const CRLF = '\r\n';

/** Remove o delimitador "|", caracteres de controle e espacos repetidos; limita o tamanho. */
export const sanitizarTexto = (v: unknown, max?: number): string => {
  const s = String(v ?? '')
    // eslint-disable-next-line no-control-regex
    .replace(/[|\u0000-\u001f\u007f]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
  return max ? s.slice(0, max) : s;
};

export const soDigitos = (v: unknown): string => String(v ?? '').replace(/\D/g, '');

/** Numerico de tamanho fixo: zeros a esquerda. Vazio permanece vazio. */
const numFixo = (v: unknown, tam: number): string => {
  const d = soDigitos(v);
  return d ? d.padStart(tam, '0') : '';
};

/** Reais -> centavos inteiros (evita erro de ponto flutuante nos acumulados). */
export const centavos = (v: unknown): number => {
  const n = Number(v);
  if (!Number.isFinite(n)) {
    return 0;
  }
  return Math.round(n * 100 + (n >= 0 ? 1e-7 : -1e-7));
};

/** Valor monetario sem separador: 125542 = R$ 1.255,42. */
const fmtCent = (c: number): string => String(Math.abs(c));

/** Percentual com 2 casas, 5 posicoes: 100% -> 10000; 5,2% -> 00520. */
const fmtPerc = (p: number): string => String(centavos(p)).padStart(5, '0');

const isoDia = (v: string | null | undefined): string => String(v ?? '').slice(0, 10);

/** AAAA-MM-DD -> ddmmaaaa */
export const fmtDataLCDPR = (iso: string | null | undefined): string => {
  const [y, m, d] = isoDia(iso).split('-');
  return y && m && d ? `${d}${m}${y}` : '';
};

/** AAAA-MM-DD -> mmaaaa */
export const fmtMesLCDPR = (iso: string | null | undefined): string => {
  const [y, m] = isoDia(iso).split('-');
  return y && m ? `${m}${y}` : '';
};

const natureza = (saldoCent: number): 'P' | 'N' => (saldoCent < 0 ? 'N' : 'P');

const cod3 = (n: number | string): string => String(n).padStart(3, '0');

const isoValida = (iso: string | null | undefined): boolean => {
  const s = isoDia(iso);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(s)) {
    return false;
  }
  const d = new Date(`${s}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === s;
};

// ─── Ordenacao e saldos ─────────────────────────────────────────────────────────

const ordenarLancamentos = (lancs: LCDPRLancamento[]): LCDPRLancamento[] =>
  lancs
    .map((l, i) => ({ l, i }))
    .sort((a, b) => isoDia(a.l.data).localeCompare(isoDia(b.l.data)) || a.i - b.i)
    .map((x) => x.l);

const entradaSaida = (l: LCDPRLancamento): { entrada: number; saida: number } => {
  const c = Math.abs(centavos(l.valor));
  // TIPO_LANC 1 e 3 sao receitas (entrada); 2 e despesa (saida)
  return l.tipoLanc === 2 ? { entrada: 0, saida: c } : { entrada: c, saida: 0 };
};

// ─── Montagem do arquivo ────────────────────────────────────────────────────────

export const buildLCDPR = (input: LCDPRInput): LCDPRResultado => {
  const { anoCalendario: ano, declarante: dec } = input;
  const linhas: string[] = [];
  const reg = (campos: Array<string | number>) => linhas.push(campos.join('|'));

  const dtIni =
    dec.indSitIniPer !== 0 && dec.dtIni && isoValida(dec.dtIni)
      ? fmtDataLCDPR(dec.dtIni)
      : `0101${ano}`;
  const dtFin = `3112${ano}`;

  // 0000 — abertura
  reg([
    '0000',
    LCDPR_NOME_ESC,
    LCDPR_COD_VER,
    numFixo(dec.cpf, 11),
    sanitizarTexto(dec.nome),
    dec.indSitIniPer,
    dec.sitEspecial,
    dec.sitEspecial !== 0 ? fmtDataLCDPR(dec.dtSitEsp) : '',
    dtIni,
    dtFin,
  ]);

  // 0010 — forma de apuracao
  reg(['0010', input.formaApur ?? 1]);

  // 0030 — dados cadastrais do declarante
  reg([
    '0030',
    sanitizarTexto(dec.endereco, 150),
    sanitizarTexto(dec.numero, 6),
    sanitizarTexto(dec.complemento, 50),
    sanitizarTexto(dec.bairro, 50),
    sanitizarTexto(dec.uf, 2).toUpperCase(),
    numFixo(dec.codMun, 7),
    numFixo(dec.cep, 8),
    soDigitos(dec.telefone).slice(0, 15),
    sanitizarTexto(dec.email, 115),
  ]);

  // 0040 (+ 0045 filhos) — imoveis rurais
  const imoveis = [...input.imoveis].sort((a, b) => a.codImovel - b.codImovel);
  imoveis.forEach((im) => {
    reg([
      '0040',
      cod3(im.codImovel),
      'BR',
      'BRL',
      numFixo(im.codItr, 8),
      numFixo(im.caepf, 14),
      numFixo(im.inscrEstadual, 14),
      sanitizarTexto(im.nome, 50),
      sanitizarTexto(im.endereco, 150),
      sanitizarTexto(im.numero, 6),
      sanitizarTexto(im.complemento, 50),
      sanitizarTexto(im.bairro, 50),
      sanitizarTexto(im.uf, 2).toUpperCase(),
      numFixo(im.codMun, 7),
      numFixo(im.cep, 8),
      im.tipoExploracao,
      fmtPerc(im.participacao),
    ]);
    (im.terceiros ?? []).forEach((t) => {
      reg([
        '0045',
        cod3(im.codImovel),
        t.tipoContraparte,
        soDigitos(t.cpfCnpj),
        sanitizarTexto(t.nome, 50),
        fmtPerc(t.percentual),
      ]);
    });
  });

  // 0050 — contas bancarias
  [...input.contas]
    .sort((a, b) => a.codConta - b.codConta)
    .forEach((c) => {
      reg([
        '0050',
        cod3(c.codConta),
        'BR',
        numFixo(c.banco, 3),
        sanitizarTexto(c.nomeBanco, 30),
        numFixo(c.agencia, 4),
        numFixo(c.numConta, 16),
      ]);
    });

  // Q100 — lancamentos (ordem cronologica; saldo acumulado desde zero no inicio do ano)
  const ordenados = ordenarLancamentos(input.lancamentos);
  let saldo = 0;
  const q100: LCDPRResultado['q100'] = [];
  const meses = new Map<string, { entrada: number; saida: number }>();

  ordenados.forEach((l) => {
    const { entrada, saida } = entradaSaida(l);
    saldo += entrada - saida;
    reg([
      'Q100',
      fmtDataLCDPR(l.data),
      cod3(l.codImovel),
      cod3(l.codConta),
      sanitizarTexto(l.numDoc),
      l.tipoDoc,
      sanitizarTexto(l.hist),
      soDigitos(l.idPartic),
      l.tipoLanc,
      fmtCent(entrada),
      fmtCent(saida),
      fmtCent(saldo),
      natureza(saldo),
    ]);
    q100.push({ data: isoDia(l.data), entradaCent: entrada, saidaCent: saida, saldoCent: saldo });

    const chave = isoDia(l.data).slice(0, 7); // AAAA-MM (ordenavel)
    const m = meses.get(chave) ?? { entrada: 0, saida: 0 };
    m.entrada += entrada;
    m.saida += saida;
    meses.set(chave, m);
  });

  // Q200 — resumo mensal; SLD_FIN e cumulativo ate o mes (Manual, Q200)
  const q200: LCDPRResultado['q200'] = [];
  let acumulado = 0;
  [...meses.keys()].sort().forEach((chave) => {
    const m = meses.get(chave)!;
    acumulado += m.entrada - m.saida;
    reg([
      'Q200',
      fmtMesLCDPR(`${chave}-01`),
      fmtCent(m.entrada),
      fmtCent(m.saida),
      fmtCent(acumulado),
      natureza(acumulado),
    ]);
    q200.push({
      mes: fmtMesLCDPR(`${chave}-01`),
      entradaCent: m.entrada,
      saidaCent: m.saida,
      saldoCent: acumulado,
    });
  });

  // 9999 — contador e encerramento (QTD_LIN conta todas as linhas, inclusive esta)
  const ct = input.contador ?? {};
  reg([
    '9999',
    sanitizarTexto(ct.nome),
    soDigitos(ct.cpfCnpj),
    sanitizarTexto(ct.crc),
    sanitizarTexto(ct.email, 115),
    soDigitos(ct.telefone).slice(0, 15),
    linhas.length + 1,
  ]);

  return {
    conteudo: linhas.join(CRLF) + CRLF,
    totalLinhas: linhas.length,
    q100,
    q200,
    saldoFinalCent: saldo,
  };
};

/** Atalho: so o texto do arquivo. */
export const buildLCDPRFile = (input: LCDPRInput): string => buildLCDPR(input).conteudo;

// ─── Validacoes (antes de gerar) ────────────────────────────────────────────────

const tamDig = (v: unknown, n: number) => soDigitos(v).length === n;
const vazio = (v: unknown) => sanitizarTexto(v) === '';

export const validarLCDPR = (input: LCDPRInput): LCDPRPendencia[] => {
  const out: LCDPRPendencia[] = [];
  const erro = (registro: string, mensagem: string) =>
    out.push({ nivel: 'erro', registro, mensagem });
  const aviso = (registro: string, mensagem: string) =>
    out.push({ nivel: 'aviso', registro, mensagem });
  const { anoCalendario: ano, declarante: dec } = input;

  if (!Number.isInteger(ano) || ano < 2000 || ano > 2100) {
    erro('0000', 'Ano-calendário inválido.');
  }

  // 0000
  if (!isValidCPF(dec.cpf ?? '')) {
    erro('0000', 'CPF do declarante ausente ou inválido (dígitos verificadores).');
  }
  if (vazio(dec.nome)) {
    erro('0000', 'Nome do declarante não informado.');
  }
  if (dec.sitEspecial !== 0 && !isoValida(dec.dtSitEsp)) {
    erro('0000', 'Situação especial informada, mas a data da situação especial está ausente.');
  }
  if (dec.indSitIniPer !== 0 && !isoValida(dec.dtIni)) {
    erro('0000', 'Início do período diferente de "regular": informe a data inicial do período.');
  }

  // 0030
  if (vazio(dec.endereco)) erro('0030', 'Endereço do declarante não informado.');
  if (vazio(dec.numero)) erro('0030', 'Número do endereço do declarante não informado (use S/N).');
  else if (sanitizarTexto(dec.numero).length > 6)
    erro('0030', 'Número do endereço excede 6 caracteres.');
  if (vazio(dec.bairro)) erro('0030', 'Bairro do declarante não informado.');
  if (sanitizarTexto(dec.uf).length !== 2)
    erro('0030', 'UF do declarante não informada (2 letras).');
  if (!tamDig(dec.codMun, 7)) {
    erro('0030', 'Código IBGE do município do declarante (7 dígitos) não informado.');
  }
  if (!tamDig(dec.cep, 8)) erro('0030', 'CEP do declarante não informado (8 dígitos).');
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(sanitizarTexto(dec.email))) {
    erro('0030', 'E-mail do declarante ausente ou inválido.');
  }
  if (soDigitos(dec.telefone) && soDigitos(dec.telefone).length < 10) {
    aviso('0030', 'Telefone do declarante parece incompleto (DDD + número).');
  }

  // 0040 / 0045
  if (input.imoveis.length === 0) {
    erro('0040', 'Nenhum imóvel rural cadastrado (registro 0040 é obrigatório).');
  }
  const codigosImovel = new Set<number>();
  input.imoveis.forEach((im) => {
    const r = `0040 (${sanitizarTexto(im.nome) || `imóvel ${im.codImovel}`})`;
    if (!Number.isInteger(im.codImovel) || im.codImovel < 1 || im.codImovel > 999) {
      erro(r, 'Código do imóvel deve ser um número de 1 a 999.');
    }
    if (codigosImovel.has(im.codImovel)) erro(r, `Código de imóvel ${im.codImovel} repetido.`);
    codigosImovel.add(im.codImovel);
    if (vazio(im.nome)) erro(r, 'Nome do imóvel não informado.');
    else if (sanitizarTexto(im.nome).length > 50)
      aviso(r, 'Nome do imóvel será truncado em 50 caracteres.');
    if (!tamDig(im.codItr, 8)) erro(r, 'CAFIR/NIRF com DV (8 dígitos) não informado.');
    if (im.tipoExploracao === 1 && !tamDig(im.caepf, 14)) {
      erro(r, 'CAEPF (14 dígitos) é obrigatório na exploração individual.');
    } else if (im.tipoExploracao !== 1 && soDigitos(im.caepf) && !tamDig(im.caepf, 14)) {
      erro(r, 'CAEPF informado deve ter 14 dígitos.');
    }
    if (soDigitos(im.inscrEstadual) && soDigitos(im.inscrEstadual).length > 14) {
      erro(r, 'Inscrição estadual excede 14 dígitos.');
    }
    if (vazio(im.endereco)) erro(r, 'Endereço do imóvel não informado.');
    if (vazio(im.bairro)) erro(r, 'Bairro/distrito do imóvel não informado.');
    if (sanitizarTexto(im.uf).length !== 2) erro(r, 'UF do imóvel não informada.');
    if (!tamDig(im.codMun, 7))
      erro(r, 'Código IBGE do município do imóvel (7 dígitos) não informado.');
    if (!tamDig(im.cep, 8)) erro(r, 'CEP do imóvel não informado (8 dígitos).');
    if (![1, 2, 3, 4, 5, 6].includes(im.tipoExploracao)) erro(r, 'Tipo de exploração inválido.');
    if (!(im.participacao > 0 && im.participacao <= 100)) {
      erro(r, 'Participação deve ser maior que 0% e no máximo 100%.');
    }
    const terceiros = im.terceiros ?? [];
    if ((im.tipoExploracao !== 1 || im.participacao < 100) && terceiros.length === 0) {
      erro(
        `0045 (${sanitizarTexto(im.nome) || im.codImovel})`,
        'Exploração não individual ou participação menor que 100%: o cadastro de terceiros (0045) é obrigatório.'
      );
    }
    terceiros.forEach((t) => {
      const rt = `0045 (${sanitizarTexto(im.nome) || im.codImovel})`;
      const doc = soDigitos(t.cpfCnpj);
      if (!(doc.length === 11 ? isValidCPF(doc) : doc.length === 14 ? isValidCNPJ(doc) : false)) {
        erro(rt, `CPF/CNPJ inválido para "${sanitizarTexto(t.nome) || 'terceiro'}".`);
      }
      if (vazio(t.nome)) erro(rt, 'Nome do terceiro não informado.');
      if (![1, 2, 3, 4, 5].includes(t.tipoContraparte)) erro(rt, 'Tipo de contraparte inválido.');
      if (!(t.percentual > 0 && t.percentual <= 100)) erro(rt, 'Percentual do terceiro inválido.');
    });
    if (terceiros.length > 0) {
      const soma = terceiros.reduce((a, t) => a + (Number(t.percentual) || 0), 0) + im.participacao;
      if (Math.abs(soma - 100) > 0.01) {
        aviso(
          `0045 (${sanitizarTexto(im.nome) || im.codImovel})`,
          `A soma das participações (declarante + terceiros) é ${soma.toFixed(2)}%, diferente de 100%.`
        );
      }
    }
  });

  // 0050
  if (input.contas.length === 0) {
    erro('0050', 'Nenhuma conta bancária cadastrada (registro 0050 é obrigatório).');
  }
  const codigosConta = new Set<number>();
  input.contas.forEach((c) => {
    const r = `0050 (${sanitizarTexto(c.nomeBanco) || `conta ${c.codConta}`})`;
    if (!Number.isInteger(c.codConta) || c.codConta < 1 || c.codConta > 998) {
      erro(r, 'Código da conta deve ser de 1 a 998 (000 e 999 são reservados).');
    }
    if (codigosConta.has(c.codConta)) erro(r, `Código de conta ${c.codConta} repetido.`);
    codigosConta.add(c.codConta);
    if (!tamDig(c.banco, 3)) erro(r, 'Código de compensação do banco (3 dígitos) não informado.');
    if (vazio(c.nomeBanco)) erro(r, 'Nome do banco não informado.');
    else if (sanitizarTexto(c.nomeBanco).length > 30)
      aviso(r, 'Nome do banco será truncado em 30 caracteres.');
    const ag = soDigitos(c.agencia);
    if (!ag || ag.length > 4)
      erro(r, 'Agência ausente ou com mais de 4 dígitos (sem dígito verificador).');
    const cc = soDigitos(c.numConta);
    if (!cc || cc.length > 16) erro(r, 'Número da conta ausente ou com mais de 16 dígitos.');
  });

  // Q100
  const inicio = `${ano}-01-01`;
  const fim = `${ano}-12-31`;
  input.lancamentos.forEach((l, i) => {
    const r = `Q100 (${isoDia(l.data) || `linha ${i + 1}`})`;
    const hist = sanitizarTexto(l.hist);
    const ref = hist ? ` — "${hist.slice(0, 40)}"` : '';
    if (!isoValida(l.data)) erro(r, `Data inválida${ref}.`);
    else if (isoDia(l.data) < inicio || isoDia(l.data) > fim) {
      erro(r, `Data fora do ano-calendário ${ano}${ref}.`);
    }
    if (!codigosImovel.has(l.codImovel)) {
      erro(r, `Imóvel ${cod3(l.codImovel)} não existe no cadastro 0040${ref}.`);
    }
    const cc = String(l.codConta);
    if (cc !== '000' && cc !== '999' && !codigosConta.has(Number(cc))) {
      erro(r, `Conta ${cc} não existe no cadastro 0050${ref}.`);
    }
    if (![1, 2, 3, 4, 5, 6].includes(l.tipoDoc)) erro(r, `Tipo de documento inválido${ref}.`);
    if (![1, 2, 3].includes(l.tipoLanc)) erro(r, `Tipo de lançamento inválido${ref}.`);
    if (!hist) erro(r, 'Histórico não informado.');
    const doc = soDigitos(l.idPartic);
    if (!doc) {
      erro(r, `Participante (CPF/CNPJ) não informado${ref}.`);
    } else if (
      !(doc.length === 11 ? isValidCPF(doc) : doc.length === 14 ? isValidCNPJ(doc) : false)
    ) {
      erro(r, `CPF/CNPJ do participante inválido${ref}.`);
    }
    if (!(Number(l.valor) > 0)) erro(r, `Valor deve ser maior que zero${ref}.`);
  });

  // 9999
  const ct = input.contador ?? {};
  if (!vazio(ct.cpfCnpj)) {
    const d = soDigitos(ct.cpfCnpj);
    if (!(d.length === 11 ? isValidCPF(d) : d.length === 14 ? isValidCNPJ(d) : false)) {
      erro('9999', 'CPF/CNPJ do contador inválido.');
    }
  } else {
    aviso('9999', 'Contador não informado (campo opcional no leiaute).');
  }
  if (!vazio(ct.email) && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(sanitizarTexto(ct.email))) {
    erro('9999', 'E-mail do contador inválido.');
  }

  if (input.lancamentos.length === 0) {
    aviso('Q100', 'Nenhum lançamento no ano-calendário.');
  }

  return out;
};

/** Força download do arquivo .txt no browser (UTF-8 sem BOM). */
export const downloadLCDPRFile = (content: string, ano: number, cpf: string, sufixo = '') => {
  const blob = new Blob([content], { type: 'text/plain;charset=utf-8' });
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = `LCDPR_${soDigitos(cpf)}_${ano}${sufixo}.txt`;
  document.body.appendChild(a);
  a.click();
  document.body.removeChild(a);
  URL.revokeObjectURL(url);
};
