/**
 * ADM-12: importação de parceiros, produtos, pastos e títulos em aberto por planilha.
 * Aqui fica o que roda no navegador (modelo, leitura das linhas, validação e relatório);
 * a gravação é da RPC `rpc_importar_cadastro`, que confere duplicados e permissões.
 */
import { gerarCsv, normalizarCabecalho, parseData, parseNumero } from './animalImport';
import { isValidCNPJ, isValidCPF, formatCpfCnpj } from './validators';

export type TipoImportacao = 'parceiros' | 'produtos' | 'pastos' | 'pagar' | 'receber';

export const IMPORT_CADASTRO_BLOCO = 200;
export const IMPORT_CADASTRO_MAX = 5000;

type Formato = 'texto' | 'numero' | 'data' | 'simnao';

interface Coluna {
  nome: string;
  formato?: Formato;
  obrigatoria?: boolean;
  aliases?: string[];
  exemplo: string;
}

interface Definicao {
  rotulo: string;
  usaFazenda: boolean;
  dica: string;
  colunas: Coluna[];
}

const TITULO = (quem: 'fornecedor' | 'cliente'): Coluna[] => [
  { nome: 'descricao', obrigatoria: true, aliases: ['historico'], exemplo: 'Ração NF 123' },
  { nome: 'valor', formato: 'numero', obrigatoria: true, exemplo: '1.250,00' },
  { nome: 'vencimento', formato: 'data', obrigatoria: true, exemplo: '15/01/2027' },
  { nome: 'parceiro', aliases: [quem, `${quem}_cnpj_cpf`], exemplo: 'Agro Exemplo Ltda' },
  { nome: 'categoria', exemplo: '' },
  { nome: 'documento', aliases: ['nf', 'numero'], exemplo: 'NF 123' },
  { nome: 'data_emissao', formato: 'data', aliases: ['emissao'], exemplo: '10/12/2026' },
];

export const TIPOS_IMPORTACAO: Record<TipoImportacao, Definicao> = {
  parceiros: {
    rotulo: 'Clientes e fornecedores',
    usaFazenda: false,
    dica: 'Marque S em cliente e/ou fornecedor. Nome ou CNPJ/CPF repetido não é importado.',
    colunas: [
      { nome: 'nome', obrigatoria: true, aliases: ['razao_social'], exemplo: 'Agro Exemplo Ltda' },
      { nome: 'fantasia', aliases: ['nome_fantasia'], exemplo: 'Agro Exemplo' },
      { nome: 'cnpj_cpf', aliases: ['cnpj', 'cpf', 'documento'], exemplo: '' },
      { nome: 'cliente', formato: 'simnao', exemplo: 'N' },
      { nome: 'fornecedor', formato: 'simnao', exemplo: 'S' },
      { nome: 'telefone', exemplo: '(62) 99999-0000' },
      { nome: 'email', exemplo: '' },
      { nome: 'inscricao_estadual', aliases: ['ie'], exemplo: '' },
      { nome: 'cep', exemplo: '' },
      { nome: 'logradouro', aliases: ['endereco'], exemplo: '' },
      { nome: 'numero', exemplo: '' },
      { nome: 'bairro', exemplo: '' },
      { nome: 'cidade', aliases: ['municipio'], exemplo: 'Goiânia' },
      { nome: 'estado', aliases: ['uf'], exemplo: 'GO' },
    ],
  },
  produtos: {
    rotulo: 'Produtos e insumos',
    usaFazenda: false,
    dica: 'Só o cadastro: o saldo entra em Estoque > Saldo inicial. A categoria precisa já existir.',
    colunas: [
      {
        nome: 'nome',
        obrigatoria: true,
        aliases: ['produto', 'descricao'],
        exemplo: 'Sal mineral',
      },
      { nome: 'unidade', obrigatoria: true, aliases: ['un', 'unidade_medida'], exemplo: 'kg' },
      { nome: 'categoria', exemplo: '' },
      { nome: 'codigo', aliases: ['sku'], exemplo: 'SAL-01' },
      { nome: 'ean', aliases: ['codigo_de_barras'], exemplo: '' },
      { nome: 'ncm', exemplo: '' },
      { nome: 'marca', exemplo: '' },
      { nome: 'estoque_minimo', formato: 'numero', aliases: ['minimo'], exemplo: '100' },
      { nome: 'custo_padrao', formato: 'numero', aliases: ['custo', 'preco'], exemplo: '3,50' },
      { nome: 'tipo', exemplo: 'produto' },
    ],
  },
  pastos: {
    rotulo: 'Pastos',
    usaFazenda: true,
    dica: 'Área em hectares. Os pastos entram na fazenda escolhida.',
    colunas: [
      { nome: 'nome', obrigatoria: true, aliases: ['pasto', 'piquete'], exemplo: 'Pasto 1' },
      {
        nome: 'area',
        formato: 'numero',
        obrigatoria: true,
        aliases: ['area_ha', 'hectares'],
        exemplo: '35,5',
      },
      { nome: 'capacidade_ua', formato: 'numero', aliases: ['capacidade'], exemplo: '50' },
      { nome: 'tipo_capim', aliases: ['capim', 'forrageira'], exemplo: 'Brachiaria' },
      { nome: 'observacoes', aliases: ['observacao', 'obs'], exemplo: '' },
    ],
  },
  pagar: {
    rotulo: 'Contas a pagar em aberto',
    usaFazenda: true,
    dica: 'O fornecedor (nome ou CNPJ/CPF) e a categoria precisam já estar cadastrados.',
    colunas: TITULO('fornecedor'),
  },
  receber: {
    rotulo: 'Contas a receber em aberto',
    usaFazenda: true,
    dica: 'O cliente (nome ou CNPJ/CPF) e a categoria precisam já estar cadastrados.',
    colunas: TITULO('cliente'),
  },
};

export function modeloImportacao(tipo: TipoImportacao): string {
  const cols = TIPOS_IMPORTACAO[tipo].colunas;
  return gerarCsv([cols.map((c) => c.nome), cols.map((c) => c.exemplo)]);
}

interface LinhaImportacao {
  linha: number;
  rotulo: string;
  erros: string[];
  payload: Record<string, unknown> | null;
}

interface Validacao {
  faltando: string[];
  ignoradas: string[];
  linhas: LinhaImportacao[];
}

const texto = (v: unknown) => String(v ?? '').trim();

function converter(col: Coluna, v: unknown): { valor: unknown; erro?: string } {
  const bruto = texto(v);
  if (col.formato === 'numero') {
    const n = parseNumero(v);
    return n.ok ? { valor: n.value } : { valor: null, erro: `${col.nome}: número inválido.` };
  }
  if (col.formato === 'data') {
    const d = parseData(v, undefined, col.nome === 'vencimento');
    return d.ok ? { valor: d.value } : { valor: null, erro: `${col.nome}: data inválida.` };
  }
  if (col.formato === 'simnao') {
    if (/^(s|sim|x|1|true)$/i.test(bruto)) {
      return { valor: true };
    }
    return /^(|n|nao|não|0|false)$/i.test(bruto)
      ? { valor: false }
      : { valor: null, erro: `${col.nome}: use S ou N.` };
  }
  return { valor: bruto.slice(0, 200) || null };
}

/** Regras de cada tipo, sobre os valores já convertidos. Devolve o que vai para o servidor. */
function regras(tipo: TipoImportacao, p: Record<string, any>, erros: string[]) {
  if (tipo === 'parceiros') {
    const doc = String(p.cnpj_cpf || '').replace(/\D/g, '');
    if (p.cnpj_cpf) {
      if (doc.length === 11 ? !isValidCPF(doc) : doc.length !== 14 || !isValidCNPJ(doc)) {
        erros.push('CNPJ/CPF inválido.');
      } else {
        p.cnpj_cpf = formatCpfCnpj(doc);
        p.tipo_pessoa = doc.length === 11 ? 'PF' : 'PJ';
      }
    }
    p.is_customer = !!p.cliente;
    p.is_supplier = !!p.fornecedor;
    delete p.cliente;
    delete p.fornecedor;
    if (!p.is_customer && !p.is_supplier) {
      erros.push('Marque S em cliente e/ou fornecedor.');
    }
    if (p.email && !/^\S+@\S+\.\S+$/.test(p.email)) {
      erros.push('E-mail inválido.');
    }
    if (p.estado) {
      p.estado = String(p.estado).toUpperCase();
      if (p.estado.length !== 2) {
        erros.push('estado: use a sigla (UF).');
      }
    }
  } else if (tipo === 'produtos') {
    const t = normalizarCabecalho(p.tipo || 'produto');
    if (t !== 'produto' && t !== 'servico') {
      erros.push('tipo: use produto ou servico.');
    }
    p.tipo = t;
    if ((p.estoque_minimo ?? 0) < 0 || (p.custo_padrao ?? 0) < 0) {
      erros.push('Estoque mínimo e custo não podem ser negativos.');
    }
  } else if (tipo === 'pastos') {
    if (p.area !== null && !(p.area > 0)) {
      erros.push('area: informe um valor maior que zero.');
    }
    if ((p.capacidade_ua ?? 0) < 0) {
      erros.push('capacidade_ua não pode ser negativa.');
    }
  } else {
    if (p.valor !== null && !(p.valor > 0 && p.valor <= 999_999_999)) {
      erros.push('valor: informe um valor maior que zero.');
    }
    if (p.valor !== null) {
      p.valor = Math.round(p.valor * 100) / 100;
    }
    if (p.vencimento && (p.vencimento < '2000-01-01' || p.vencimento > '2100-12-31')) {
      erros.push('vencimento fora do intervalo (2000 a 2100).');
    }
  }
}

/** `matriz`: linha 0 = cabeçalho (saída de `lerPlanilha`). O número da linha é o da planilha. */
export function validarImportacao(tipo: TipoImportacao, matriz: unknown[][]): Validacao {
  const def = TIPOS_IMPORTACAO[tipo];
  const indices = new Map<string, number>();
  const ignoradas: string[] = [];
  (matriz[0] ?? []).forEach((h, i) => {
    const n = normalizarCabecalho(h);
    if (!n) {
      return;
    }
    const col = def.colunas.find((c) => c.nome === n || c.aliases?.includes(n));
    if (col && !indices.has(col.nome)) {
      indices.set(col.nome, i);
    } else {
      ignoradas.push(texto(h));
    }
  });
  const faltando = def.colunas
    .filter((c) => c.obrigatoria && !indices.has(c.nome))
    .map((c) => c.nome);
  if (faltando.length > 0) {
    return { faltando, ignoradas, linhas: [] };
  }

  const vistos = new Set<string>();
  const linhas: LinhaImportacao[] = [];
  matriz.slice(1).forEach((celulas, i) => {
    if (!celulas.some((c) => texto(c) !== '')) {
      return;
    }
    const linha = i + 2;
    const erros: string[] = [];
    const p: Record<string, any> = { linha };
    for (const col of def.colunas) {
      const idx = indices.get(col.nome);
      const { valor, erro } = converter(col, idx === undefined ? '' : celulas[idx]);
      p[col.nome] = valor;
      if (erro) {
        erros.push(erro);
      } else if (col.obrigatoria && valor === null) {
        erros.push(`${col.nome}: obrigatório.`);
      }
    }
    const rotulo = texto(p.nome ?? p.descricao);
    regras(tipo, p, erros);

    const chave =
      tipo === 'pagar' || tipo === 'receber'
        ? [p.descricao, p.valor, p.vencimento, p.parceiro, p.documento].join('|').toLowerCase()
        : rotulo.toLowerCase();
    if (rotulo && vistos.has(chave)) {
      erros.push('Repetido nesta planilha.');
    }
    vistos.add(chave);
    linhas.push({ linha, rotulo, erros, payload: erros.length ? null : p });
  });
  return { faltando, ignoradas, linhas };
}

/** CSV só com as linhas que não entraram (da validação local ou do servidor). */
export function relatorioImportacao(
  linhas: LinhaImportacao[],
  falhas: { linha: number; erro: string }[]
): string {
  const porLinha = new Map(falhas.map((f) => [f.linha, f.erro]));
  return gerarCsv([
    ['linha', 'registro', 'erro'],
    ...linhas
      .filter((l) => l.erros.length > 0 || porLinha.has(l.linha))
      .map((l) => [l.linha, l.rotulo, l.erros.join(' ') || porLinha.get(l.linha)]),
  ]);
}
