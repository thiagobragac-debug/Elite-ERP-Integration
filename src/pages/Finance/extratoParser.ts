/**
 * Leitura de extrato bancário (OFX e CSV) no navegador.
 *
 * Cada linha devolvida tem uma `chave` estável: o FITID do banco (OFX) ou data|valor|descrição|nº
 * de ocorrência no arquivo (CSV). A chave evita importar o mesmo lançamento duas vezes quando o
 * usuário reenvia o arquivo, sem apagar dois lançamentos legítimos iguais no mesmo dia.
 */

export interface LinhaExtrato {
  data: string; // YYYY-MM-DD
  descricao: string;
  valor: number; // com sinal: negativo = saída
  chave: string;
}

export interface ResultadoExtrato {
  linhas: LinhaExtrato[];
  ignoradas: number;
  formato: 'OFX' | 'CSV';
  saldoFinal?: { valor: number; data: string } | null;
}

const pad = (n: number) => String(n).padStart(2, '0');

/** Número em formato brasileiro ("1.234,56", "-R$ 50,00") ou internacional ("1234.56"). */
export function lerValor(bruto: string): number | null {
  let s = String(bruto ?? '').trim();
  if (!s) {
    return null;
  }
  const negativo = /^\(.*\)$/.test(s) || /^-/.test(s) || /-\s*$/.test(s) || /\bD\b$/i.test(s);
  s = s.replace(/[()R$\sCD]/gi, '').replace(/^-+|-+$/g, '');
  if (!s) {
    return null;
  }
  const temVirgula = s.includes(',');
  const temPonto = s.includes('.');
  if (temVirgula && temPonto) {
    // o último separador é o decimal
    s =
      s.lastIndexOf(',') > s.lastIndexOf('.')
        ? s.replace(/\./g, '').replace(',', '.')
        : s.replace(/,/g, '');
  } else if (temVirgula) {
    s = s.replace(',', '.');
  } else if (temPonto && /^\d{1,3}(\.\d{3})+$/.test(s)) {
    s = s.replace(/\./g, ''); // "1.234" = mil duzentos e trinta e quatro
  }
  const n = Number(s);
  if (!Number.isFinite(n)) {
    return null;
  }
  return negativo ? -Math.abs(n) : n;
}

/** Data em AAAAMMDD..., DD/MM/AAAA, DD-MM-AAAA ou AAAA-MM-DD → AAAA-MM-DD (ou null). */
export function lerData(bruto: string): string | null {
  const s = String(bruto ?? '').trim();
  let m = s.match(/^(\d{4})(\d{2})(\d{2})/);
  if (!m) {
    m = s.match(/^(\d{4})-(\d{2})-(\d{2})/);
  }
  if (m) {
    return valida(Number(m[1]), Number(m[2]), Number(m[3]));
  }
  const br = s.match(/^(\d{1,2})[/.-](\d{1,2})[/.-](\d{4}|\d{2})/);
  if (br) {
    const ano = br[3].length === 2 ? 2000 + Number(br[3]) : Number(br[3]);
    return valida(ano, Number(br[2]), Number(br[1]));
  }
  return null;
}

function valida(a: number, m: number, d: number): string | null {
  if (a < 2000 || a > 2100 || m < 1 || m > 12 || d < 1 || d > 31) {
    return null;
  }
  const dt = new Date(a, m - 1, d);
  if (dt.getFullYear() !== a || dt.getMonth() !== m - 1 || dt.getDate() !== d) {
    return null;
  }
  return `${a}-${pad(m)}-${pad(d)}`;
}

const tag = (bloco: string, nome: string): string | null => {
  const m = bloco.match(new RegExp(`<${nome}>([^<\\r\\n]*)`, 'i'));
  return m ? m[1].trim() : null;
};

function numerarChaves(
  linhas: Omit<LinhaExtrato, 'chave'>[],
  prefixo: (l: Omit<LinhaExtrato, 'chave'>) => string
): LinhaExtrato[] {
  const vistos = new Map<string, number>();
  return linhas.map((l) => {
    const base = prefixo(l);
    const n = (vistos.get(base) || 0) + 1;
    vistos.set(base, n);
    return { ...l, chave: `${base}|${n}` };
  });
}

export function lerOFX(texto: string): ResultadoExtrato {
  const blocos = texto.split(/<STMTTRN>/i).slice(1);
  const brutas: (Omit<LinhaExtrato, 'chave'> & { fitid: string | null })[] = [];
  let ignoradas = 0;
  for (const b of blocos) {
    const data = lerData(tag(b, 'DTPOSTED') || '');
    const valor = lerValor(tag(b, 'TRNAMT') || '');
    const descricao = (tag(b, 'MEMO') || tag(b, 'NAME') || 'Sem descrição').replace(/\s+/g, ' ');
    if (!data || valor === null || valor === 0) {
      ignoradas++;
      continue;
    }
    brutas.push({ data, valor, descricao, fitid: tag(b, 'FITID') });
  }
  // FITID repetido no mesmo arquivo (alguns bancos reaproveitam) cai no contador de ocorrência
  const vistos = new Map<string, number>();
  const linhas = brutas.map(({ fitid, ...l }) => {
    const base = fitid ? `fitid:${fitid}` : `${l.data}|${l.valor.toFixed(2)}|${l.descricao}`;
    const n = (vistos.get(base) || 0) + 1;
    vistos.set(base, n);
    return { ...l, chave: n === 1 && fitid ? base : `${base}|${n}` };
  });

  const bal = texto.match(/<LEDGERBAL>[\s\S]*?<BALAMT>([^<\r\n]*)[\s\S]*?<DTASOF>([^<\r\n]*)/i);
  const saldoFinal =
    bal && lerValor(bal[1]) !== null && lerData(bal[2])
      ? { valor: lerValor(bal[1]) as number, data: lerData(bal[2]) as string }
      : null;
  return { linhas, ignoradas, formato: 'OFX', saldoFinal };
}

/** Divide uma linha de CSV respeitando aspas. */
function dividir(linha: string, sep: string): string[] {
  const out: string[] = [];
  let atual = '';
  let aspas = false;
  for (let i = 0; i < linha.length; i++) {
    const c = linha[i];
    if (c === '"') {
      if (aspas && linha[i + 1] === '"') {
        atual += '"';
        i++;
      } else {
        aspas = !aspas;
      }
    } else if (c === sep && !aspas) {
      out.push(atual);
      atual = '';
    } else {
      atual += c;
    }
  }
  out.push(atual);
  return out.map((x) => x.trim());
}

const norm = (s: string) => s.toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '').trim();

export function lerCSV(texto: string): ResultadoExtrato {
  const bom = String.fromCharCode(0xfeff); // marca de ordem de bytes que o Excel põe no início do CSV
  const semBom = texto.startsWith(bom) ? texto.slice(1) : texto;
  const linhasTexto = semBom.split(/\r?\n/).filter((l) => l.trim() !== '');
  if (linhasTexto.length === 0) {
    return { linhas: [], ignoradas: 0, formato: 'CSV' };
  }
  const sep =
    (linhasTexto[0].match(/;/g) || []).length >= (linhasTexto[0].match(/,/g) || []).length
      ? ';'
      : ',';

  // cabeçalho = primeira linha em que alguma célula parece data? Não: procura palavras-chave.
  let idxCab = linhasTexto.findIndex((l) => {
    const cels = dividir(l, sep).map(norm);
    return (
      cels.some((c) => c.startsWith('data')) &&
      cels.some((c) => /valor|credito|debito|entrada|saida/.test(c))
    );
  });
  let cab: string[] = [];
  if (idxCab >= 0) {
    cab = dividir(linhasTexto[idxCab], sep).map(norm);
  } else {
    idxCab = -1; // sem cabeçalho: data, descrição, valor nessa ordem
  }
  const col = (re: RegExp, padrao: number) => {
    const i = cab.findIndex((c) => re.test(c));
    return i >= 0 ? i : padrao;
  };
  const iData = col(/^data/, 0);
  const iDesc = col(/descri|historico|lancamento|memo|detalhe/, 1);
  const iValor =
    cab.findIndex((c) => /^valor/.test(c)) >= 0
      ? cab.findIndex((c) => /^valor/.test(c))
      : cab.length
        ? -1
        : 2;
  const iCred = cab.findIndex((c) => /credito|entrada/.test(c));
  const iDeb = cab.findIndex((c) => /debito|saida/.test(c));

  const brutas: Omit<LinhaExtrato, 'chave'>[] = [];
  let ignoradas = 0;
  for (const l of linhasTexto.slice(idxCab + 1)) {
    const c = dividir(l, sep);
    const data = lerData(c[iData] || '');
    let valor: number | null = null;
    if (iValor >= 0) {
      valor = lerValor(c[iValor] || '');
    } else if (iCred >= 0 || iDeb >= 0) {
      const cr = iCred >= 0 ? lerValor(c[iCred] || '') : null;
      const de = iDeb >= 0 ? lerValor(c[iDeb] || '') : null;
      valor = (cr ? Math.abs(cr) : 0) - (de ? Math.abs(de) : 0);
    }
    if (!data || valor === null || valor === 0) {
      ignoradas++;
      continue;
    }
    brutas.push({ data, valor, descricao: (c[iDesc] || 'Sem descrição').replace(/\s+/g, ' ') });
  }
  return {
    linhas: numerarChaves(brutas, (l) => `${l.data}|${l.valor.toFixed(2)}|${l.descricao}`),
    ignoradas,
    formato: 'CSV',
    saldoFinal: null,
  };
}

export function lerExtrato(nomeArquivo: string, texto: string): ResultadoExtrato {
  const ehOFX = /\.ofx$/i.test(nomeArquivo) || /<OFX>|<STMTTRN>/i.test(texto.slice(0, 4000));
  return ehOFX ? lerOFX(texto) : lerCSV(texto);
}

// ------------------------------------------------------------------ sugestão de conciliação
export interface TituloAberto {
  id: string;
  tipo: 'PAGAR' | 'RECEBER';
  descricao: string | null;
  valor_total: number;
  data_vencimento: string;
  parceiro?: string | null;
}

const diasEntre = (a: string, b: string) =>
  Math.abs(
    Math.round(
      (new Date(`${a}T12:00:00`).getTime() - new Date(`${b}T12:00:00`).getTime()) / 86400000
    )
  );

const palavras = (s: string) =>
  norm(s)
    .split(/[^a-z0-9]+/)
    .filter((w) => w.length >= 4);

/** 0–100: o quanto o título em aberto parece ser a linha do extrato. */
export function pontuar(
  linha: Pick<LinhaExtrato, 'data' | 'descricao' | 'valor'>,
  t: TituloAberto
): number {
  if (linha.valor < 0 !== (t.tipo === 'PAGAR')) {
    return 0;
  }
  const valorLinha = Math.abs(linha.valor);
  let pts = 0;
  const dif = Math.abs(valorLinha - Number(t.valor_total));
  if (dif < 0.005) {
    pts += 60;
  } else if (dif / Number(t.valor_total) <= 0.02) {
    pts += 30;
  } else {
    return 0;
  }
  const dias = diasEntre(linha.data, t.data_vencimento);
  pts += dias <= 2 ? 25 : dias <= 7 ? 15 : dias <= 30 ? 5 : 0;
  const alvo = new Set(palavras(`${t.descricao || ''} ${t.parceiro || ''}`));
  if (palavras(linha.descricao).some((p) => alvo.has(p))) {
    pts += 15;
  }
  return Math.min(100, pts);
}

/** Movimento já lançado no sistema (Liquidar, transferência, ajuste) que ainda não tem linha do extrato. */
export interface MovimentoLivre {
  id: string;
  data: string;
  tipo: 'DEBITO' | 'CREDITO';
  valor: number;
  descricao: string | null;
}

/** Quantos dias de diferença entre a linha do banco e o lançamento do sistema ainda contam como o mesmo. */
export const JANELA_MOVIMENTO_DIAS = 3;

/**
 * FIN-06: para cada linha pendente do extrato, o movimento do sistema com o mesmo sentido, o mesmo valor
 * (ao centavo) e a data a até 3 dias. Um movimento só serve a uma linha; vale o par de data mais próxima.
 */
export function casarComMovimentos(
  linhas: { id: string; data: string; valor: number }[],
  movimentos: MovimentoLivre[]
): Map<string, MovimentoLivre> {
  const pares: { id: string; mov: MovimentoLivre; dias: number }[] = [];
  for (const l of linhas) {
    for (const m of movimentos) {
      if (l.valor < 0 !== (m.tipo === 'DEBITO')) {
        continue;
      }
      if (Math.round(Math.abs(l.valor) * 100) !== Math.round(Math.abs(Number(m.valor)) * 100)) {
        continue;
      }
      const dias = diasEntre(l.data, m.data);
      if (dias <= JANELA_MOVIMENTO_DIAS) {
        pares.push({ id: l.id, mov: m, dias });
      }
    }
  }
  pares.sort((a, b) => a.dias - b.dias);
  const usadas = new Set<string>();
  const usados = new Set<string>();
  const out = new Map<string, MovimentoLivre>();
  for (const p of pares) {
    if (usadas.has(p.id) || usados.has(p.mov.id)) {
      continue;
    }
    usadas.add(p.id);
    usados.add(p.mov.id);
    out.set(p.id, p.mov);
  }
  return out;
}
