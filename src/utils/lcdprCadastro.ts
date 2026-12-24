/**
 * Validações, máscaras e utilitários dos campos de cadastro exigidos pelo LCDPR (leiaute 1.3 da
 * Receita): código IBGE do município, CEP, CAEPF, e-mail/telefone, código de compensação do banco,
 * participação e terceiros do registro 0045.
 *
 * Convenção: os validadores devolvem `null` quando o valor é aceitável e a mensagem de erro (PT-BR)
 * quando não é. Campo vazio é aceito (todos os dados do LCDPR são opcionais no cadastro; é a tela
 * do LCDPR que aponta o que falta antes de gerar o arquivo).
 */
import { isValidCNPJ, isValidCPF } from './validators';

export const soDigitos = (v: unknown): string => String(v ?? '').replace(/\D/g, '');

const vazio = (v: unknown): boolean => String(v ?? '').trim() === '';

// ─── Máscaras ───────────────────────────────────────────────────────────────────

export const maskCEP = (v: string): string => {
  const d = soDigitos(v).slice(0, 8);
  return d.replace(/^(\d{5})(\d)/, '$1-$2');
};

/** CAEPF: 000.000.000/000-00 (14 dígitos). */
export const maskCAEPF = (v: string): string => {
  const d = soDigitos(v).slice(0, 14);
  return d
    .replace(/^(\d{3})(\d)/, '$1.$2')
    .replace(/^(\d{3})\.(\d{3})(\d)/, '$1.$2.$3')
    .replace(/^(\d{3})\.(\d{3})\.(\d{3})(\d)/, '$1.$2.$3/$4')
    .replace(/^(\d{3})\.(\d{3})\.(\d{3})\/(\d{3})(\d)/, '$1.$2.$3/$4-$5');
};

export const maskTelefone = (v: string): string => {
  const d = soDigitos(v).slice(0, 11);
  if (d.length <= 2) {
    return d;
  }
  if (d.length <= 6) {
    return d.replace(/^(\d{2})(\d+)/, '($1) $2');
  }
  if (d.length <= 10) {
    return d.replace(/^(\d{2})(\d{4})(\d+)/, '($1) $2-$3');
  }
  return d.replace(/^(\d{2})(\d{5})(\d+)/, '($1) $2-$3');
};

/** CPF ou CNPJ conforme o tamanho (11 ou 14 dígitos). */
export const maskCpfCnpj = (v: string): string => {
  const d = soDigitos(v).slice(0, 14);
  if (d.length <= 11) {
    return d
      .replace(/(\d{3})(\d)/, '$1.$2')
      .replace(/(\d{3})(\d)/, '$1.$2')
      .replace(/(\d{3})(\d{1,2})$/, '$1-$2');
  }
  return d
    .replace(/^(\d{2})(\d)/, '$1.$2')
    .replace(/^(\d{2})\.(\d{3})(\d)/, '$1.$2.$3')
    .replace(/\.(\d{3})(\d)/, '.$1/$2')
    .replace(/(\d{4})(\d)/, '$1-$2');
};

// ─── Validadores de campo ───────────────────────────────────────────────────────

export const validarCEP = (v: unknown): string | null => {
  if (vazio(v)) {
    return null;
  }
  const d = soDigitos(v);
  if (d.length !== 8 || /^0{8}$/.test(d)) {
    return 'CEP inválido: informe os 8 dígitos.';
  }
  return null;
};

/**
 * O 7º dígito do código IBGE de município é um dígito verificador (módulo 10 sobre os 6 primeiros,
 * pesos 1,2,1,2,1,2; produto com 2 algarismos soma os algarismos). Pega erros de digitação.
 */
export const ibgeDvValido = (cod7: string): boolean => {
  if (!/^\d{7}$/.test(cod7)) {
    return false;
  }
  let soma = 0;
  for (let i = 0; i < 6; i++) {
    const p = Number(cod7[i]) * (i % 2 === 0 ? 1 : 2);
    soma += p > 9 ? p - 9 : p;
  }
  return (10 - (soma % 10)) % 10 === Number(cod7[6]);
};

export const validarCodMunIbge = (v: unknown): string | null => {
  if (vazio(v)) {
    return null;
  }
  const d = soDigitos(v);
  if (d.length !== 7) {
    return 'Código IBGE do município deve ter 7 dígitos.';
  }
  if (!ibgeDvValido(d)) {
    return 'Código IBGE do município inválido (dígito verificador não confere).';
  }
  return null;
};

export const validarCAEPF = (v: unknown): string | null => {
  if (vazio(v)) {
    return null;
  }
  return soDigitos(v).length === 14 ? null : 'CAEPF deve ter 14 dígitos.';
};

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

export const validarEmail = (v: unknown, rotulo = 'E-mail'): string | null => {
  if (vazio(v)) {
    return null;
  }
  return EMAIL_RE.test(String(v).trim()) ? null : `${rotulo} inválido.`;
};

/** DDD + número: 10 dígitos (fixo) ou 11 (celular). */
export const validarTelefone = (v: unknown, rotulo = 'Telefone'): string | null => {
  if (vazio(v)) {
    return null;
  }
  const d = soDigitos(v);
  if (d.length < 10 || d.length > 11 || Number(d.slice(0, 2)) < 11) {
    return `${rotulo} inválido: informe DDD e número (10 ou 11 dígitos).`;
  }
  return null;
};

export const validarCodigoBanco = (v: unknown): string | null => {
  if (vazio(v)) {
    return null;
  }
  return /^\d{3}$/.test(String(v).trim())
    ? null
    : 'Código do banco deve ter 3 dígitos (compensação BCB/STR).';
};

/** Data AAAA-MM-DD existente no calendário. */
export const dataIsoValida = (v: unknown): boolean => {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(v ?? ''));
  if (!m) {
    return false;
  }
  const [y, mo, d] = [Number(m[1]), Number(m[2]), Number(m[3])];
  const dt = new Date(Date.UTC(y, mo - 1, d));
  return dt.getUTCFullYear() === y && dt.getUTCMonth() === mo - 1 && dt.getUTCDate() === d;
};

/** A data da situação especial é obrigatória quando a situação não é "0 - normal". */
export const validarDataSituacaoEspecial = (data: unknown, situacao: unknown): string | null => {
  const sit = Number(situacao ?? 0);
  if (!sit) {
    return null;
  }
  if (vazio(data)) {
    return 'Informe a data da situação especial do sócio (falecimento, espólio ou saída do país).';
  }
  return dataIsoValida(data) ? null : 'Data da situação especial inválida.';
};

export const validarCpfCnpj = (v: unknown, obrigatorio = false): string | null => {
  if (vazio(v)) {
    return obrigatorio ? 'Informe o CPF ou CNPJ.' : null;
  }
  const d = soDigitos(v);
  if (d.length === 11) {
    return isValidCPF(d) ? null : 'CPF inválido (dígitos verificadores).';
  }
  if (d.length === 14) {
    return isValidCNPJ(d) ? null : 'CNPJ inválido (dígitos verificadores).';
  }
  return 'CPF deve ter 11 dígitos ou CNPJ 14 dígitos.';
};

// ─── Percentuais ────────────────────────────────────────────────────────────────

/** Aceita "33,5", "33.5" ou número. Devolve NaN quando não é número. */
export const parsePercentual = (v: unknown): number => {
  if (typeof v === 'number') {
    return v;
  }
  const s = String(v ?? '')
    .trim()
    .replace(',', '.');
  return s === '' ? NaN : Number(s);
};

const arredonda2 = (n: number): number => Math.round(n * 100) / 100;

/** 0 < p <= 100, no máximo 2 casas decimais (a coluna é numeric(5,2)). */
export const validarPercentual = (v: unknown, rotulo = 'Percentual'): string | null => {
  const n = parsePercentual(v);
  if (!Number.isFinite(n)) {
    return `${rotulo} inválido.`;
  }
  if (!(n > 0 && n <= 100)) {
    return `${rotulo} deve ser maior que 0 e no máximo 100.`;
  }
  if (Math.abs(n * 100 - Math.round(n * 100)) > 1e-6) {
    return `${rotulo} aceita no máximo 2 casas decimais.`;
  }
  return null;
};

/** Participação do declarante no imóvel (0040.PARTICIPACAO): opcional no cadastro (vazio = 100%). */
export const validarParticipacao = (v: unknown): string | null =>
  vazio(v) ? null : validarPercentual(v, 'Participação');

export interface TerceiroCadastro {
  id?: string | null;
  tipo_contraparte: number | string;
  cpf_cnpj: string;
  nome: string;
  percentual: number | string;
}

const somaPercentuaisTerceiros = (terceiros: Array<Pick<TerceiroCadastro, 'percentual'>>): number =>
  arredonda2(
    terceiros.reduce((acc, t) => {
      const n = parsePercentual(t.percentual);
      return acc + (Number.isFinite(n) ? n : 0);
    }, 0)
  );

interface SomaImovel {
  /** soma dos percentuais dos terceiros */
  terceiros: number;
  /** participação do declarante (100 quando não informada) */
  declarante: number;
  /** declarante + terceiros */
  total: number;
  /** quanto ainda cabe para terceiros sem passar de 100% */
  restanteTerceiros: number;
  /** terceiros passam de 100%: bloqueia o cadastro */
  excede: boolean;
  /** declarante + terceiros diferente de 100%: só aviso (o builder também avisa) */
  diferenteDe100: boolean;
}

export const resumirSomaImovel = (
  participacaoDeclarante: unknown,
  terceiros: Array<Pick<TerceiroCadastro, 'percentual'>>
): SomaImovel => {
  const p = parsePercentual(participacaoDeclarante);
  const declarante = Number.isFinite(p) && p > 0 ? p : 100;
  const soma = somaPercentuaisTerceiros(terceiros);
  const total = arredonda2(declarante + soma);
  return {
    terceiros: soma,
    declarante,
    total,
    restanteTerceiros: arredonda2(Math.max(0, 100 - soma)),
    excede: soma > 100 + 1e-9,
    diferenteDe100: Math.abs(total - 100) > 0.01,
  };
};

export type ErrosTerceiro = Partial<
  Record<'tipo_contraparte' | 'cpf_cnpj' | 'nome' | 'percentual', string>
>;

/**
 * Valida um terceiro do registro 0045 contra os já cadastrados no mesmo imóvel:
 * documento válido e único no imóvel, nome, tipo 1..5 e soma dos percentuais <= 100.
 * `existentes` é a lista do imóvel; o próprio registro em edição (mesmo `id`) é desconsiderado.
 */
export const validarTerceiro = (
  novo: TerceiroCadastro,
  existentes: TerceiroCadastro[]
): ErrosTerceiro => {
  const erros: ErrosTerceiro = {};
  const outros = existentes.filter((t) => !novo.id || t.id !== novo.id);

  const tipo = Number(novo.tipo_contraparte);
  if (![1, 2, 3, 4, 5].includes(tipo)) {
    erros.tipo_contraparte = 'Selecione o tipo de contraparte.';
  }

  const erroDoc = validarCpfCnpj(novo.cpf_cnpj, true);
  if (erroDoc) {
    erros.cpf_cnpj = erroDoc;
  } else if (outros.some((t) => soDigitos(t.cpf_cnpj) === soDigitos(novo.cpf_cnpj))) {
    erros.cpf_cnpj = 'Este CPF/CNPJ já está cadastrado neste imóvel.';
  }

  if (vazio(novo.nome)) {
    erros.nome = 'Informe o nome ou razão social.';
  } else if (String(novo.nome).trim().length > 100) {
    erros.nome = 'Nome muito longo (máximo 100 caracteres).';
  }

  const erroPerc = validarPercentual(novo.percentual);
  if (erroPerc) {
    erros.percentual = erroPerc;
  } else {
    const soma = somaPercentuaisTerceiros([...outros, { percentual: novo.percentual }]);
    if (soma > 100 + 1e-9) {
      const restante = arredonda2(100 - somaPercentuaisTerceiros(outros));
      erros.percentual = `A soma dos terceiros do imóvel não pode passar de 100% (restam ${restante
        .toString()
        .replace('.', ',')}%).`;
    }
  }
  return erros;
};

// ─── Bancos (sugestão; nada é imposto) ──────────────────────────────────────────

/** Códigos de compensação (BCB/STR) mais comuns no crédito rural. É só sugestão: o campo é livre. */
export const BANCOS_COMUNS: ReadonlyArray<{ codigo: string; nome: string }> = [
  { codigo: '001', nome: 'Banco do Brasil' },
  { codigo: '003', nome: 'Banco da Amazônia' },
  { codigo: '004', nome: 'Banco do Nordeste' },
  { codigo: '033', nome: 'Santander' },
  { codigo: '041', nome: 'Banrisul' },
  { codigo: '070', nome: 'BRB' },
  { codigo: '077', nome: 'Banco Inter' },
  { codigo: '104', nome: 'Caixa Econômica Federal' },
  { codigo: '208', nome: 'BTG Pactual' },
  { codigo: '237', nome: 'Bradesco' },
  { codigo: '260', nome: 'Nubank' },
  { codigo: '341', nome: 'Itaú Unibanco' },
  { codigo: '422', nome: 'Safra' },
  { codigo: '748', nome: 'Sicredi' },
  { codigo: '756', nome: 'Sicoob' },
];

/** Normaliza para comparar nomes (sem acento, minúsculo, sem pontuação). */
export const normalizarTexto = (s: unknown): string =>
  String(s ?? '')
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .toLowerCase()
    .replace(/[^a-z0-9 ]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();

/** Sugere o banco pelo nome digitado (ex.: "Banco do Brasil S.A." -> 001); `null` se não reconhece. */
export const sugerirCodigoBanco = (nomeBanco: unknown): string | null => {
  const n = normalizarTexto(nomeBanco);
  if (!n) {
    return null;
  }
  const prefixo = /^(\d{3})\b/.exec(n);
  if (prefixo) {
    return prefixo[1];
  }
  const aliases: Array<[RegExp, string]> = [
    [/\bbanco do brasil\b|\bbb\b/, '001'],
    [/\bamazonia\b|\bbasa\b/, '003'],
    [/\bnordeste\b|\bbnb\b/, '004'],
    [/\bsantander\b/, '033'],
    [/\bbanrisul\b/, '041'],
    [/\bbrb\b/, '070'],
    [/\binter\b/, '077'],
    [/\bcaixa\b/, '104'],
    [/\bbtg\b/, '208'],
    [/\bbradesco\b/, '237'],
    [/\bnubank\b|\bnu pagamentos\b/, '260'],
    [/\bitau\b/, '341'],
    [/\bsafra\b/, '422'],
    [/\bsicredi\b/, '748'],
    [/\bsicoob\b|\bbancoob\b/, '756'],
  ];
  return aliases.find(([re]) => re.test(n))?.[1] ?? null;
};

// ─── Gravação: não enviar coluna nova vazia ─────────────────────────────────────

/**
 * Monta os campos de cadastro LCDPR a gravar sem quebrar ambientes cujo banco ainda não tem as
 * colunas novas:
 *  - INSERT (`existente` nulo): só envia o que foi preenchido e difere do padrão do banco;
 *  - UPDATE: envia o preenchido; um campo esvaziado vira `null` somente se a coluna existe na linha
 *    carregada (`select *`), de modo que limpar um campo funciona e coluna ausente nunca é citada.
 * `padroes` traz os defaults do banco (ex.: tipo_exploracao=1, participacao_pct=100).
 */
export const montarCamposOpcionais = (
  campos: Record<string, string | number | null | undefined>,
  existente: Record<string, unknown> | null | undefined,
  padroes: Record<string, string | number> = {}
): Record<string, string | number | null> => {
  const out: Record<string, string | number | null> = {};
  for (const [chave, valor] of Object.entries(campos)) {
    const preenchido = !(valor === null || valor === undefined || String(valor).trim() === '');
    if (!existente) {
      if (preenchido && String(valor) !== String(padroes[chave] ?? '\u0000')) {
        out[chave] = valor as string | number;
      }
      continue;
    }
    if (preenchido) {
      out[chave] = valor as string | number;
    } else if (chave in existente) {
      out[chave] = null;
    }
  }
  return out;
};

export const algumPreenchido = (
  valores: Array<string | number | null | undefined>,
  ignorar: Array<string | number> = []
): boolean =>
  valores.some(
    (v) =>
      !(v === null || v === undefined || String(v).trim() === '') &&
      !ignorar.map(String).includes(String(v))
  );

/** Nome gravado na conta: o banco; no dinheiro em mãos, o nome que a pessoa deu ao caixa (V-14). */
export const nomeDaConta = (c: {
  tipo?: string | null;
  banco?: string | null;
  descricao?: string | null;
}): string => String((c.tipo === 'CAIXA' ? c.descricao || c.banco : c.banco) ?? '').trim();
