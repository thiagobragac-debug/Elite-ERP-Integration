/**
 * Importação de rebanho (CSV / XLSX): leitura, modelo, validação linha a linha e
 * relatório de erros. A gravação é feita pela RPC `rpc_importar_animais` (em blocos);
 * aqui fica tudo o que roda no navegador ANTES de enviar — para o usuário ver o que
 * vai acontecer e corrigir a planilha sem gastar uma ida ao servidor por linha.
 *
 * As regras de validação espelham as da RPC (que continua sendo a palavra final).
 */
import { RFID_DIGITOS, normalizarRfid } from './sisbov';
import {
  categoriasDaEspecie,
  RACAS_POR_ESPECIE,
  usaMetasDoGado,
  type EspecieId,
  type PapelNoRebanho,
  pesagemMinKg,
} from '../constants/especies';
import { normalizarTexto } from './animalUtils';

export const IMPORT_COLUMNS = [
  'brinco',
  'brinco_eletronico',
  'sexo',
  'raca',
  'data_nascimento',
  'data_entrada',
  'castrado',
  'peso_atual',
  'data_pesagem',
  'categoria',
  'lote',
  'pasto',
  'mae_brinco',
  'pai_brinco',
  'origem',
  'valor_compra',
  'observacao',
  // REB-37: campos que a planilha antiga ignorava
  'nome',
  'finalidade',
  'pelagem',
  'id_oficial',
  'status',
] as const;

type ImportColumn = (typeof IMPORT_COLUMNS)[number];

/** Sem estas colunas na planilha não há o que importar. */
const IMPORT_REQUIRED: readonly ImportColumn[] = ['brinco', 'sexo', 'raca'];

/** Linhas por chamada da RPC: cada animal passa por muitas conferências, e 200 não cabiam no limite de tempo. */
export const IMPORT_BLOCK_SIZE = 50;
/** Se nem 50 couberem, o bloco é dividido ao meio até este tamanho. */
export const IMPORT_MIN_BLOCK_SIZE = 5;
/** Teto de linhas por arquivo: acima disso, importar em partes. */
export const IMPORT_MAX_ROWS = 10000;
export const IMPORT_MAX_FILE_BYTES = 10 * 1024 * 1024;

const PESO_IMPORT_MAX_KG = 1500;
const BRINCO_MAX = 40;
const ANO_MIN = 1950;

/** Cabeçalhos aceitos além do nome oficial (comparação sem acento/caixa). */
const ALIASES: Record<string, ImportColumn> = {
  brinco: 'brinco',
  numero: 'brinco',
  identificacao: 'brinco',
  brinco_eletronico: 'brinco_eletronico',
  brinco_eletr: 'brinco_eletronico',
  eletronico: 'brinco_eletronico',
  rfid: 'brinco_eletronico',
  chip: 'brinco_eletronico',
  sexo: 'sexo',
  raca: 'raca',
  data_nascimento: 'data_nascimento',
  nascimento: 'data_nascimento',
  data_nasc: 'data_nascimento',
  dt_nascimento: 'data_nascimento',
  peso_atual: 'peso_atual',
  peso: 'peso_atual',
  peso_kg: 'peso_atual',
  peso_atual_kg: 'peso_atual',
  data_entrada: 'data_entrada',
  data_de_entrada: 'data_entrada',
  entrada: 'data_entrada',
  chegada: 'data_entrada',
  castrado: 'castrado',
  castracao: 'castrado',
  data_pesagem: 'data_pesagem',
  data_da_pesagem: 'data_pesagem',
  dt_pesagem: 'data_pesagem',
  categoria: 'categoria',
  lote: 'lote',
  pasto: 'pasto',
  piquete: 'pasto',
  mae_brinco: 'mae_brinco',
  brinco_mae: 'mae_brinco',
  mae: 'mae_brinco',
  pai_brinco: 'pai_brinco',
  brinco_pai: 'pai_brinco',
  pai: 'pai_brinco',
  origem: 'origem',
  valor_compra: 'valor_compra',
  valor: 'valor_compra',
  preco: 'valor_compra',
  observacao: 'observacao',
  observacoes: 'observacao',
  obs: 'observacao',
  nome: 'nome',
  apelido: 'nome',
  finalidade: 'finalidade',
  pelagem: 'pelagem',
  cor: 'pelagem',
  id_oficial: 'id_oficial',
  sisbov: 'id_oficial',
  pnib: 'id_oficial',
  status: 'status',
  situacao: 'status',
};

const PAPEIS_DE_FEMEA: PapelNoRebanho[] = ['cria_femea', 'jovem_femea', 'matriz'];
const categoriasDoSexo = (femea: boolean, especieId?: string | null) =>
  categoriasDaEspecie(especieId)
    .filter((c) => PAPEIS_DE_FEMEA.includes(c.papel) === femea)
    .map((c) => normalizarTexto(c.nome));

export function normalizarCabecalho(h: unknown): string {
  return normalizarTexto(h)
    .replace(/[^a-z0-9]+/g, '_')
    .replace(/^_+|_+$/g, '');
}

export function mapearColunas(header: unknown[]): {
  indices: Partial<Record<ImportColumn, number>>;
  ignoradas: string[];
} {
  const indices: Partial<Record<ImportColumn, number>> = {};
  const ignoradas: string[] = [];
  header.forEach((h, i) => {
    const bruto = String(h ?? '').trim();
    if (!bruto) {
      return;
    }
    const col = ALIASES[normalizarCabecalho(bruto)];
    if (col && indices[col] === undefined) {
      indices[col] = i;
    } else {
      ignoradas.push(bruto);
    }
  });
  return { indices, ignoradas };
}

// ─── CSV ──────────────────────────────────────────────────────────────────────

/** Aspas só abrem um campo no começo dele: em `Arame 14"` elas são polegada, não citação. */
const abreAspas = (antes: string): boolean => /(^|[;,\t\r\n])\s*$/.test(antes);

/** Lê CSV (vírgula, ponto-e-vírgula ou tab; aspas; CRLF; BOM) numa matriz de textos. */
export function parseCsvText(texto: string): string[][] {
  const t = texto.replace(/^\uFEFF/, '');
  // Delimitador: o mais frequente, fora de aspas, na primeira linha não vazia.
  let primeira = '';
  {
    let aspas = false;
    for (const ch of t) {
      if (ch === '"' && (aspas || abreAspas(primeira))) {
        aspas = !aspas;
      }
      if (!aspas && (ch === '\n' || ch === '\r') && primeira.trim()) {
        break;
      }
      if (!aspas && (ch === '\n' || ch === '\r')) {
        primeira = '';
        continue;
      }
      primeira += ch;
    }
  }
  const conta = (d: string) => {
    let n = 0;
    let aspas = false;
    let antes = '';
    for (const ch of primeira) {
      const abre = aspas || abreAspas(antes);
      antes += ch;
      if (ch === '"' && abre) {
        aspas = !aspas;
      } else if (!aspas && ch === d) {
        n++;
      }
    }
    return n;
  };
  const candidatos = [';', ',', '\t'];
  const delim = candidatos.reduce((melhor, d) => (conta(d) > conta(melhor) ? d : melhor), ';');
  const usaDelim = conta(delim) > 0 ? delim : ',';

  const linhas: string[][] = [];
  let linha: string[] = [];
  let campo = '';
  let aspas = false;
  const fecharCampo = () => {
    linha.push(campo);
    campo = '';
  };
  const fecharLinha = () => {
    fecharCampo();
    linhas.push(linha);
    linha = [];
  };
  for (let i = 0; i < t.length; i++) {
    const ch = t[i];
    if (aspas) {
      if (ch === '"') {
        if (t[i + 1] === '"') {
          campo += '"';
          i++;
        } else {
          aspas = false;
        }
      } else {
        campo += ch;
      }
      continue;
    }
    if (ch === '"' && campo.trim() === '') {
      aspas = true;
      campo = '';
    } else if (ch === usaDelim) {
      fecharCampo();
    } else if (ch === '\r') {
      if (t[i + 1] === '\n') {
        i++;
      }
      fecharLinha();
    } else if (ch === '\n') {
      fecharLinha();
    } else {
      campo += ch;
    }
  }
  if (campo !== '' || linha.length > 0) {
    fecharLinha();
  }
  return linhas;
}

/** Escapa um campo CSV e neutraliza fórmulas (=, +, @, -texto) que o Excel executaria. */
function campoCsv(valor: unknown, delim: string): string {
  let s = String(valor ?? '');
  if (/^[=+@]/.test(s) || /^-(?!\d)/.test(s)) {
    s = `'${s}`;
  }
  if (s.includes('"') || s.includes(delim) || s.includes('\n') || s.includes('\r')) {
    return `"${s.replace(/"/g, '""')}"`;
  }
  return s;
}

/** Monta um CSV (`;` para abrir direto no Excel em português, com BOM UTF-8). */
export function gerarCsv(linhas: unknown[][], delim = ';'): string {
  return `\uFEFF${linhas.map((l) => l.map((c) => campoCsv(c, delim)).join(delim)).join('\r\n')}\r\n`;
}

/** Modelo de importação: cabeçalho oficial + 2 linhas de exemplo (sem lote/pasto: servem em qualquer fazenda). */
export function modeloCsv(especieId?: string | null): string {
  const raca = usaMetasDoGado(especieId)
    ? 'Nelore'
    : (RACAS_POR_ESPECIE[especieId as EspecieId]?.[0]?.raca ?? 'Sem raça definida');
  return gerarCsv([
    [...IMPORT_COLUMNS],
    [
      '1001',
      '',
      'M',
      raca,
      '15/03/2024',
      '20/10/2026',
      'N',
      '312,5',
      '10/11/2026',
      'Garrote',
      '',
      '',
      '',
      '',
      'Compra',
      '2850,00',
      'Exemplo: apague estas linhas',
      'Mimosa',
      'Corte',
      'Branca',
      '',
      'ATIVO',
    ],
    [
      '1002',
      '982000123456789',
      'F',
      raca,
      '02/08/2023',
      '',
      '',
      '385',
      '10/11/2026',
      '',
      '',
      '',
      '',
      '',
      '',
      '',
      '',
      '',
      '',
      '',
      '',
      '',
    ],
  ]);
}

// ─── Leitura de arquivo ───────────────────────────────────────────────────────

function decodificarTexto(buf: ArrayBuffer): string {
  try {
    return new TextDecoder('utf-8', { fatal: true }).decode(buf);
  } catch {
    // CSV salvo pelo Excel em português costuma vir em Windows-1252
    return new TextDecoder('windows-1252').decode(buf);
  }
}

/** Lê o arquivo (CSV ou XLSX) e devolve a matriz bruta: linha 0 = cabeçalho. */
export async function lerPlanilha(file: File): Promise<unknown[][]> {
  if (file.size > IMPORT_MAX_FILE_BYTES) {
    throw new Error('Arquivo maior que 10 MB. Divida a planilha em partes menores.');
  }
  const nome = file.name.toLowerCase();
  const buf = await file.arrayBuffer();
  if (nome.endsWith('.xls')) {
    throw new Error(
      'O formato .xls (Excel antigo) não é mais aceito. Abra no Excel e salve como .xlsx ou .csv.'
    );
  }
  if (nome.endsWith('.xlsx')) {
    // exceljs é pesado: só carrega quando alguém importa
    const { lerMatrizXlsx } = await import('./planilha');
    let matriz: unknown[][];
    try {
      matriz = await lerMatrizXlsx(buf);
    } catch {
      throw new Error('Não consegui abrir a planilha. Confirme que é um arquivo .xlsx válido.');
    }
    if (matriz.length === 0) {
      throw new Error('A planilha está vazia.');
    }
    return matriz;
  }
  if (nome.endsWith('.csv') || nome.endsWith('.txt') || file.type.includes('csv')) {
    return parseCsvText(decodificarTexto(buf));
  }
  throw new Error('Formato não suportado. Envie um arquivo .csv ou .xlsx.');
}

// ─── Conversão de valores ─────────────────────────────────────────────────────

type Parsed<T> = { ok: true; value: T | null } | { ok: false };

function texto(v: unknown): string {
  if (v === null || v === undefined) {
    return '';
  }
  if (typeof v === 'number') {
    return Number.isFinite(v) ? String(v) : '';
  }
  return String(v).trim();
}

function isoDeYmd(a: number, m: number, d: number): string | null {
  if (a < ANO_MIN || a > 2100 || m < 1 || m > 12 || d < 1 || d > 31) {
    return null;
  }
  const dt = new Date(Date.UTC(a, m - 1, d));
  if (dt.getUTCFullYear() !== a || dt.getUTCMonth() !== m - 1 || dt.getUTCDate() !== d) {
    return null;
  }
  return `${String(a).padStart(4, '0')}-${String(m).padStart(2, '0')}-${String(d).padStart(2, '0')}`;
}

/** Data em AAAA-MM-DD, DD/MM/AAAA (ou com . e -), DD/MM/AA ou número de série do Excel. */
export function parseData(
  v: unknown,
  anoAtual = new Date().getFullYear(),
  /** Vencimento: "15/01/27" é 2027. Nascimento e pesagem são passado: 99 é 1999. */
  podeSerFuturo = false
): Parsed<string> {
  if (v instanceof Date) {
    if (Number.isNaN(v.getTime())) {
      return { ok: false };
    }
    const iso = isoDeYmd(v.getFullYear(), v.getMonth() + 1, v.getDate());
    return iso ? { ok: true, value: iso } : { ok: false };
  }
  const s = texto(v);
  if (!s) {
    return { ok: true, value: null };
  }
  // Número de série do Excel (data formatada como data vem assim com raw:true)
  if (/^\d{5}(\.\d+)?$/.test(s)) {
    const serial = Math.floor(Number(s));
    if (serial >= 18000 && serial <= 80000) {
      const d = new Date(Date.UTC(1899, 11, 30) + serial * 86400000);
      const iso = isoDeYmd(d.getUTCFullYear(), d.getUTCMonth() + 1, d.getUTCDate());
      return iso ? { ok: true, value: iso } : { ok: false };
    }
    return { ok: false };
  }
  let m = /^(\d{4})-(\d{1,2})-(\d{1,2})(?:[T\s].*)?$/.exec(s);
  if (m) {
    const iso = isoDeYmd(Number(m[1]), Number(m[2]), Number(m[3]));
    return iso ? { ok: true, value: iso } : { ok: false };
  }
  m = /^(\d{1,2})[/.-](\d{1,2})[/.-](\d{2}|\d{4})(?:\s.*)?$/.exec(s);
  if (m) {
    let ano = Number(m[3]);
    if (m[3].length === 2) {
      ano = podeSerFuturo || ano <= anoAtual % 100 ? 2000 + ano : 1900 + ano;
    }
    const iso = isoDeYmd(ano, Number(m[2]), Number(m[1]));
    return iso ? { ok: true, value: iso } : { ok: false };
  }
  return { ok: false };
}

/** Número em formato brasileiro (1.234,56), internacional (1234.56) ou com "R$" / "kg". */
export function parseNumero(v: unknown): Parsed<number> {
  if (typeof v === 'number') {
    return Number.isFinite(v) ? { ok: true, value: v } : { ok: false };
  }
  const s = texto(v)
    .replace(/R\$|kg|\s/gi, '')
    .trim();
  if (!s) {
    return { ok: true, value: null };
  }
  let normal: string | null = null;
  if (/^-?([1-9]\d{0,2}(\.\d{3})+(,\d+)?|\d{1,3}(\.\d{3})+,\d+)$/.test(s)) {
    normal = s.replace(/\./g, '').replace(',', '.');
  } else if (/^-?\d+,\d+$/.test(s)) {
    normal = s.replace(',', '.');
  } else if (/^-?\d+(\.\d+)?$/.test(s)) {
    normal = s;
  }
  if (normal === null) {
    return { ok: false };
  }
  const n = Number(normal);
  return Number.isFinite(n) ? { ok: true, value: n } : { ok: false };
}

export function normalizarSexo(v: unknown): 'M' | 'F' | null {
  const s = normalizarTexto(v);
  if (['m', 'macho', 'male', 'masculino'].includes(s)) {
    return 'M';
  }
  if (['f', 'femea', 'female', 'feminino'].includes(s)) {
    return 'F';
  }
  return null;
}

// ─── Validação ────────────────────────────────────────────────────────────────

export interface ImportContext {
  /** Criação aberta; vazio = bovinos. */
  especieId?: string | null;
  /** Hoje em AAAA-MM-DD (injetável para teste). */
  hoje: string;
  lotes: { id: string; nome: string }[];
  pastos: { id: string; nome: string }[];
  /** Raças cadastradas (categorias_sistema); raça fora da lista só gera aviso. */
  racas?: string[];
  /** Categorias cadastradas além das calculadas pelo sistema. */
  categorias?: string[];
}

export interface ImportRowPayload {
  linha: number;
  brinco: string;
  brinco_eletronico: string | null;
  sexo: 'M' | 'F';
  raca: string;
  data_nascimento: string | null;
  data_entrada: string | null;
  /** 'S' ou 'N' (o servidor lê S/SIM/1/TRUE como castrado). */
  castrado: 'S' | 'N' | null;
  peso_atual: number | null;
  data_pesagem: string | null;
  categoria: string | null;
  /** REB-03: true = manter a categoria da planilha mesmo que idade e sexo digam outra */
  categoria_fixa?: boolean;
  lote_id: string | null;
  pasto_id: string | null;
  mae_brinco: string | null;
  pai_brinco: string | null;
  origem: string | null;
  valor_compra: number | null;
  observacao: string | null;
  nome: string | null;
  finalidade: string | null;
  pelagem: string | null;
  id_oficial: string | null;
  status: 'ATIVO' | 'QUARENTENA' | null;
  /** REB-10: animal que a fazenda já tinha (saldo de implantação, não nascimento nem compra) */
  implantacao?: boolean;
}

export interface ImportRowResult {
  /** Número da linha na planilha (cabeçalho = 1). */
  linha: number;
  brinco: string;
  erros: string[];
  avisos: string[];
  payload: ImportRowPayload | null;
}

interface ImportValidation {
  colunasFaltando: ImportColumn[];
  colunasIgnoradas: string[];
  linhas: ImportRowResult[];
  total: number;
  validas: number;
  comErro: number;
  comAviso: number;
}

function indexarPorNome(itens: { id: string; nome: string }[]): Map<string, string[]> {
  const mapa = new Map<string, string[]>();
  itens.forEach((i) => {
    const k = normalizarTexto(i.nome);
    mapa.set(k, [...(mapa.get(k) ?? []), i.id]);
  });
  return mapa;
}

export function validarPlanilha(matriz: unknown[][], ctx: ImportContext): ImportValidation {
  const vazio: ImportValidation = {
    colunasFaltando: [],
    colunasIgnoradas: [],
    linhas: [],
    total: 0,
    validas: 0,
    comErro: 0,
    comAviso: 0,
  };
  if (!matriz.length) {
    return { ...vazio, colunasFaltando: [...IMPORT_REQUIRED] };
  }
  const { indices, ignoradas } = mapearColunas(matriz[0]);
  const faltando = IMPORT_REQUIRED.filter((c) => indices[c] === undefined);
  if (faltando.length > 0) {
    return { ...vazio, colunasFaltando: [...faltando], colunasIgnoradas: ignoradas };
  }

  const lotesPorNome = indexarPorNome(ctx.lotes);
  const pastosPorNome = indexarPorNome(ctx.pastos);
  const racasPorNome = new Map((ctx.racas ?? []).map((r) => [normalizarTexto(r), r]));
  const categoriasPermitidas = new Map<string, string>();
  const calculadas = categoriasDaEspecie(ctx.especieId)
    .filter((c) => c.papel !== 'adulto')
    .map((c) => c.nome);
  [...calculadas, ...(ctx.categorias ?? [])].forEach((c) =>
    categoriasPermitidas.set(normalizarTexto(c), c)
  );
  const femininas = categoriasDoSexo(true, ctx.especieId);
  const masculinas = categoriasDoSexo(false, ctx.especieId);
  const anoAtual = Number(ctx.hoje.slice(0, 4));

  const celula = (linha: unknown[], col: ImportColumn): unknown =>
    indices[col] === undefined ? '' : linha[indices[col] as number];

  // Passo 1: linhas com conteúdo (linhas em branco são ignoradas, mas o número da linha é mantido)
  const brutas: { linha: number; cels: unknown[] }[] = [];
  for (let i = 1; i < matriz.length; i++) {
    const cels = matriz[i] ?? [];
    if (cels.every((c) => texto(c) === '')) {
      continue;
    }
    brutas.push({ linha: i + 1, cels });
  }

  // Brincos repetidos na própria planilha
  const linhasPorBrinco = new Map<string, number[]>();
  brutas.forEach(({ linha, cels }) => {
    const b = texto(celula(cels, 'brinco'));
    if (b) {
      linhasPorBrinco.set(b, [...(linhasPorBrinco.get(b) ?? []), linha]);
    }
  });

  // RFID repetido na própria planilha (comparado só pelos dígitos)
  const linhasPorRfid = new Map<string, number[]>();
  brutas.forEach(({ linha, cels }) => {
    const r = normalizarRfid(celula(cels, 'brinco_eletronico'));
    if (r) {
      linhasPorRfid.set(r, [...(linhasPorRfid.get(r) ?? []), linha]);
    }
  });

  const linhas: ImportRowResult[] = brutas.map(({ linha, cels }) => {
    const erros: string[] = [];
    const avisos: string[] = [];
    const brinco = texto(celula(cels, 'brinco'));

    if (!brinco) {
      erros.push('Brinco obrigatório.');
    } else {
      if (brinco.length > BRINCO_MAX) {
        erros.push(`Brinco muito longo (máximo ${BRINCO_MAX} caracteres).`);
      }
      const repetidas = linhasPorBrinco.get(brinco) ?? [];
      if (repetidas.length > 1) {
        erros.push(`Brinco repetido na planilha (linhas ${repetidas.join(', ')}).`);
      }
    }

    const sexo = normalizarSexo(celula(cels, 'sexo'));
    if (!sexo) {
      erros.push('Sexo inválido (use M ou F).');
    }

    let raca = texto(celula(cels, 'raca'));
    if (!raca) {
      erros.push('Raça obrigatória.');
    } else if (ctx.racas && ctx.racas.length > 0) {
      const oficial = racasPorNome.get(normalizarTexto(raca));
      if (oficial) {
        raca = oficial;
      } else {
        avisos.push(`Raça "${raca}" não está cadastrada: será gravada como digitada.`);
      }
    }

    const nasc = parseData(celula(cels, 'data_nascimento'), anoAtual);
    if (!nasc.ok) {
      erros.push('Data de nascimento inválida (use DD/MM/AAAA).');
    } else if (nasc.value && nasc.value > ctx.hoje) {
      erros.push('Data de nascimento no futuro.');
    }

    const peso = parseNumero(celula(cels, 'peso_atual'));
    if (!peso.ok) {
      erros.push('Peso inválido (use número, ex.: 412,5).');
    } else if (
      peso.value !== null &&
      (peso.value < pesagemMinKg(ctx.especieId) || peso.value > PESO_IMPORT_MAX_KG)
    ) {
      erros.push(
        `Peso fora da faixa aceita (${String(pesagemMinKg(ctx.especieId)).replace('.', ',')} a ${PESO_IMPORT_MAX_KG} kg).`
      );
    }

    const dataPes = parseData(celula(cels, 'data_pesagem'), anoAtual);
    if (!dataPes.ok) {
      erros.push('Data da pesagem inválida (use DD/MM/AAAA).');
    } else if (dataPes.value) {
      if (dataPes.value > ctx.hoje) {
        erros.push('Data da pesagem no futuro.');
      } else if (nasc.ok && nasc.value && dataPes.value < nasc.value) {
        erros.push('Data da pesagem anterior ao nascimento.');
      }
    }
    if (peso.ok && peso.value !== null && dataPes.ok && !dataPes.value) {
      avisos.push('Sem data da pesagem: será usada a data da importação.');
    }
    if (peso.ok && peso.value === null && dataPes.ok && dataPes.value) {
      avisos.push('Data da pesagem ignorada porque não há peso.');
    }

    const entrada = parseData(celula(cels, 'data_entrada'), anoAtual);
    if (!entrada.ok) {
      erros.push('Data de entrada inválida (use DD/MM/AAAA).');
    } else if (entrada.value) {
      if (entrada.value > ctx.hoje) {
        erros.push('Data de entrada no futuro.');
      } else if (nasc.ok && nasc.value && entrada.value < nasc.value) {
        erros.push('Data de entrada anterior ao nascimento.');
      } else if (
        dataPes.ok &&
        dataPes.value &&
        peso.ok &&
        peso.value !== null &&
        dataPes.value < entrada.value
      ) {
        erros.push('Data da pesagem anterior à data de entrada.');
      }
    }
    const castradoTxt = normalizarTexto(celula(cels, 'castrado'));
    const castrado: 'S' | 'N' | null = !castradoTxt
      ? null
      : ['s', 'sim', '1', 'true', 'castrado'].includes(castradoTxt)
        ? 'S'
        : ['n', 'nao', '0', 'false', 'inteiro'].includes(castradoTxt)
          ? 'N'
          : null;
    if (castradoTxt && castrado === null) {
      erros.push('Castrado: use S ou N.');
    } else if (castrado === 'S' && sexo === 'F') {
      erros.push('Fêmea não pode ser marcada como castrada.');
    }

    const rfid = normalizarRfid(celula(cels, 'brinco_eletronico'));
    if (rfid && rfid.length !== RFID_DIGITOS) {
      erros.push(
        `Brinco eletrônico (RFID) deve ter ${RFID_DIGITOS} dígitos (veio com ${rfid.length}).`
      );
    } else if (rfid) {
      const iguais = (linhasPorRfid.get(rfid) ?? []).filter((l) => l !== linha);
      if (iguais.length > 0) {
        erros.push(`RFID repetido na planilha (linha ${iguais.join(', ')}).`);
      }
    }

    const valor = parseNumero(celula(cels, 'valor_compra'));
    if (!valor.ok) {
      erros.push('Valor de compra inválido.');
    } else if (valor.value !== null && valor.value < 0) {
      erros.push('Valor de compra negativo.');
    }

    let categoria: string | null = texto(celula(cels, 'categoria')) || null;
    if (categoria) {
      const oficial = categoriasPermitidas.get(normalizarTexto(categoria));
      if (!oficial) {
        erros.push(
          `Categoria "${categoria}" não reconhecida (ex.: ${[...categoriasPermitidas.values()].slice(0, 6).join(', ')}).`
        );
      } else {
        categoria = oficial;
        const n = normalizarTexto(oficial);
        if (sexo === 'M' && femininas.includes(n)) {
          erros.push(`Categoria "${oficial}" é de fêmea, mas o sexo é M.`);
        } else if (sexo === 'F' && masculinas.includes(n)) {
          erros.push(`Categoria "${oficial}" é de macho, mas o sexo é F.`);
        }
      }
    }

    let loteId: string | null = null;
    const loteNome = texto(celula(cels, 'lote'));
    if (loteNome) {
      const ids = lotesPorNome.get(normalizarTexto(loteNome)) ?? [];
      if (ids.length === 0) {
        erros.push(`Lote "${loteNome}" não encontrado (ou encerrado) nesta fazenda.`);
      } else if (ids.length > 1) {
        erros.push(`Há mais de um lote chamado "${loteNome}": renomeie um deles.`);
      } else {
        loteId = ids[0];
      }
    }

    let pastoId: string | null = null;
    const pastoNome = texto(celula(cels, 'pasto'));
    if (pastoNome) {
      const ids = pastosPorNome.get(normalizarTexto(pastoNome)) ?? [];
      if (ids.length === 0) {
        erros.push(`Pasto "${pastoNome}" não encontrado nesta fazenda.`);
      } else if (ids.length > 1) {
        erros.push(`Há mais de um pasto chamado "${pastoNome}": renomeie um deles.`);
      } else {
        pastoId = ids[0];
      }
    }

    const ok = erros.length === 0 && sexo !== null;
    const payload: ImportRowPayload | null = ok
      ? {
          linha,
          brinco,
          brinco_eletronico: rfid || null,
          sexo: sexo as 'M' | 'F',
          raca,
          data_nascimento: nasc.ok ? nasc.value : null,
          data_entrada: entrada.ok ? entrada.value : null,
          castrado,
          peso_atual: peso.ok ? peso.value : null,
          data_pesagem: dataPes.ok && peso.ok && peso.value !== null ? dataPes.value : null,
          categoria,
          lote_id: loteId,
          pasto_id: pastoId,
          mae_brinco: texto(celula(cels, 'mae_brinco')) || null,
          pai_brinco: texto(celula(cels, 'pai_brinco')) || null,
          origem: texto(celula(cels, 'origem')) || null,
          valor_compra: valor.ok ? valor.value : null,
          observacao: texto(celula(cels, 'observacao')) || null,
          nome: texto(celula(cels, 'nome')) || null,
          finalidade: texto(celula(cels, 'finalidade')) || null,
          pelagem: texto(celula(cels, 'pelagem')) || null,
          id_oficial: texto(celula(cels, 'id_oficial')).replace(/\D/g, '') || null,
          status: /^quarent/i.test(texto(celula(cels, 'status'))) ? 'QUARENTENA' : null,
        }
      : null;

    return { linha, brinco, erros, avisos, payload };
  });

  const comErro = linhas.filter((l) => l.erros.length > 0).length;
  return {
    colunasFaltando: [],
    colunasIgnoradas: ignoradas,
    linhas,
    total: linhas.length,
    validas: linhas.length - comErro,
    comErro,
    comAviso: linhas.filter((l) => l.erros.length === 0 && l.avisos.length > 0).length,
  };
}

// ─── Relatório de erros ───────────────────────────────────────────────────────

export interface FalhaImportacao {
  linha: number;
  brinco: string;
  erro: string;
}

/** CSV com uma linha por problema: erros da validação local + falhas devolvidas pelo servidor. */
export function relatorioErrosCsv(
  linhas: ImportRowResult[],
  falhasServidor: FalhaImportacao[] = []
): string {
  const rows: unknown[][] = [['linha', 'brinco', 'tipo', 'mensagem']];
  linhas.forEach((l) => {
    l.erros.forEach((e) => rows.push([l.linha, l.brinco, 'ERRO', e]));
    l.avisos.forEach((a) => rows.push([l.linha, l.brinco, 'AVISO', a]));
  });
  falhasServidor.forEach((f) => rows.push([f.linha, f.brinco, 'FALHA NA GRAVAÇÃO', f.erro]));
  return gerarCsv(rows);
}
