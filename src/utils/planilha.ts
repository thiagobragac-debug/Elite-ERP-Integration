/**
 * Leitura e escrita de planilhas .xlsx (exceljs).
 *
 * Substitui o `xlsx` (SheetJS 0.18.5), que tem vulnerabilidades sem correção no npm
 * (prototype pollution e ReDoS ao ler arquivo do usuário). O exceljs só lê/grava .xlsx:
 * o formato antigo .xls NÃO é suportado (peça ao usuário para "Salvar como .xlsx").
 *
 * O exceljs é pesado: carregue sempre por `import()` dinâmico, só quando alguém importa/exporta.
 */

/** Dia do calendário Unix (1970-01-01) no sistema de séries do Excel (1900). */
const SERIAL_DO_EPOCH_UNIX = 25569;
const MS_POR_DIA = 86400000;

/** Valor de uma célula do exceljs -> valor simples (número, texto, booleano ou ''). */
function valorSimples(v: unknown): unknown {
  if (v === null || v === undefined) {
    return '';
  }
  if (v instanceof Date) {
    // Mesmo comportamento do SheetJS com raw:true: data vira número de série do Excel
    // (tratado em parseData), sem depender do fuso horário do navegador.
    return v.getTime() / MS_POR_DIA + SERIAL_DO_EPOCH_UNIX;
  }
  if (typeof v === 'object') {
    const o = v as Record<string, unknown>;
    if ('result' in o) {
      return valorSimples(o.result); // fórmula: vale o resultado calculado
    }
    if (Array.isArray(o.richText)) {
      return (o.richText as Array<{ text?: string }>).map((p) => p.text ?? '').join('');
    }
    if ('text' in o) {
      return valorSimples(o.text); // hiperlink
    }
    if ('error' in o) {
      return '';
    }
    return '';
  }
  return v;
}

/**
 * Lê a primeira aba de um .xlsx e devolve a matriz bruta (linha 0 = primeira linha com dados;
 * células vazias = ''; todas as linhas com a mesma largura). Datas viram número de série.
 * Retorna [] se a planilha não tem nenhuma aba/linha.
 */
export async function lerMatrizXlsx(buf: ArrayBuffer, aba?: string): Promise<unknown[][]> {
  const ExcelJS = (await import('exceljs')).default;
  const wb = new ExcelJS.Workbook();
  await wb.xlsx.load(buf);
  const ws = aba ? wb.getWorksheet(aba) : wb.worksheets[0];
  if (!ws) {
    return [];
  }
  const linhas: unknown[][] = [];
  const largura = ws.columnCount;
  for (let r = 1; r <= ws.rowCount; r++) {
    const row = ws.getRow(r);
    const celulas: unknown[] = [];
    for (let c = 1; c <= largura; c++) {
      celulas.push(valorSimples(row.getCell(c).value));
    }
    linhas.push(celulas);
  }
  // SheetJS começava na primeira linha usada: descarta linhas totalmente vazias do topo
  let ini = 0;
  while (ini < linhas.length && linhas[ini].every((c) => c === '')) {
    ini++;
  }
  return linhas.slice(ini);
}

/** Nomes das abas de um .xlsx (para scripts que escolhem a aba). */
export async function nomesDasAbasXlsx(buf: ArrayBuffer): Promise<string[]> {
  const ExcelJS = (await import('exceljs')).default;
  const wb = new ExcelJS.Workbook();
  await wb.xlsx.load(buf);
  return wb.worksheets.map((w) => w.name);
}

function valorDeCelula(v: unknown): string | number | boolean | Date | null {
  if (v === null || v === undefined) {
    return null;
  }
  if (typeof v === 'number' || typeof v === 'boolean' || typeof v === 'string') {
    return v;
  }
  if (v instanceof Date) {
    return v;
  }
  return JSON.stringify(v);
}

/**
 * Monta um .xlsx com uma aba a partir de objetos (mesma regra do antigo json_to_sheet):
 * cabeçalho = chaves na ordem em que aparecem; null/undefined = célula vazia.
 */
export async function montarXlsx(
  dados: Array<Record<string, unknown>>,
  nomeAba = 'Dados'
): Promise<ArrayBuffer> {
  const ExcelJS = (await import('exceljs')).default;
  const wb = new ExcelJS.Workbook();
  const ws = wb.addWorksheet(nomeAba);
  const colunas: string[] = [];
  for (const linha of dados) {
    for (const k of Object.keys(linha)) {
      if (!colunas.includes(k)) {
        colunas.push(k);
      }
    }
  }
  ws.addRow(colunas);
  for (const linha of dados) {
    ws.addRow(colunas.map((k) => valorDeCelula(linha[k])));
  }
  const out = await wb.xlsx.writeBuffer();
  return out as ArrayBuffer;
}
