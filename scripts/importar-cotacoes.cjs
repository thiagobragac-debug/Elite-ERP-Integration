#!/usr/bin/env node
/**
 * Importa cotações históricas (planilha XLSX/CSV) para a tabela market_quotes.
 *
 * Uso:
 *   node scripts/importar-cotacoes.cjs <arquivo> [--aba "Nome"]            (SIMULAÇÃO: não grava nada)
 *   node scripts/importar-cotacoes.cjs <arquivo> --apply                   (grava)
 *
 * Formatos aceitos (cabeçalho na 1ª linha, nomes flexíveis):
 *   LONGO : data | indicador | valor            (uma linha por cotação)
 *   LARGO : data | boi gordo | bezerro ms | bezerro sp | milho   (uma coluna por indicador)
 *
 * Regras de segurança:
 *   - nunca sobrescreve cotação que já existe (indicador + data): só preenche buracos;
 *   - rejeita valores fora de faixa plausível, datas futuras/antigas demais e duplicatas na planilha;
 *   - --apply exige as variáveis SUPABASE_URL (ou VITE_SUPABASE_URL) e APP_SECRET_KEY no ambiente
 *     (a chave NUNCA é impressa nem lida de argumento de linha de comando);
 *   - registra a importação em market_import_logs com job_name 'importacao-planilha'
 *     (distinto de 'cepea-widget-scraper', que alimenta o aviso de falha da coleta).
 */
const fs = require('fs');
const path = require('path');

// ---------------------------------------------------------------- utilidades
const INDICADORES = {
  boi_gordo_cepea: { faixa: [50, 1000], nome: 'Boi gordo (R$/@)' },
  bezerro_ms_cepea: { faixa: [500, 10000], nome: 'Bezerro MS (R$/cab.)' },
  bezerro_sp_cepea: { faixa: [500, 10000], nome: 'Bezerro SP (R$/cab.)' },
  milho_cepea: { faixa: [10, 300], nome: 'Milho (R$/saca 60kg)' },
};

const semAcento = (s) =>
  String(s ?? '')
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, ' ')
    .trim();

/** Converte o nome escrito na planilha para o id do indicador (ou null se ambíguo/desconhecido). */
function resolverIndicador(texto) {
  const t = semAcento(texto);
  if (!t) return null;
  if (INDICADORES[t.replace(/ /g, '_')]) return t.replace(/ /g, '_');
  if (/\bmilho\b/.test(t)) return 'milho_cepea';
  if (/\bboi\b|\barroba\b/.test(t)) return 'boi_gordo_cepea';
  if (/\bbezerro\b/.test(t)) {
    if (/\bms\b|mato grosso do sul/.test(t)) return 'bezerro_ms_cepea';
    if (/\bsp\b|sao paulo/.test(t)) return 'bezerro_sp_cepea';
  }
  return null;
}

/** "397,50" | "R$ 1.234,56" | "1234.56" | 397.5 -> número (ou NaN). */
function lerNumero(v) {
  if (typeof v === 'number') return v;
  let s = String(v ?? '')
    .replace(/R\$|\s/g, '')
    .trim();
  if (!s) return NaN;
  const temPonto = s.includes('.');
  const temVirg = s.includes(',');
  if (temPonto && temVirg) {
    s =
      s.lastIndexOf(',') > s.lastIndexOf('.')
        ? s.replace(/\./g, '').replace(',', '.')
        : s.replace(/,/g, '');
  } else if (temVirg) {
    s = s.replace(',', '.');
  } else if (temPonto && /^\d{1,3}(\.\d{3})+$/.test(s)) {
    s = s.replace(/\./g, '');
  }
  return /^-?\d+(\.\d+)?$/.test(s) ? Number(s) : NaN;
}

const pad = (n) => String(n).padStart(2, '0');
const valida = (y, m, d) => {
  const dt = new Date(Date.UTC(y, m - 1, d));
  return dt.getUTCFullYear() === y && dt.getUTCMonth() === m - 1 && dt.getUTCDate() === d
    ? `${y}-${pad(m)}-${pad(d)}`
    : null;
};

/** dd/mm/aaaa | aaaa-mm-dd | serial do Excel -> 'AAAA-MM-DD' (ou null). */
function lerData(v, comSerial = true) {
  if (typeof v === 'number' && comSerial) {
    // número de série do Excel (1900): 25569 = 1970-01-01
    const d = new Date(Math.floor(v - 25569) * 86400000);
    return Number.isFinite(d.getTime())
      ? valida(d.getUTCFullYear(), d.getUTCMonth() + 1, d.getUTCDate())
      : null;
  }
  const s = String(v ?? '').trim();
  let m = s.match(/^(\d{4})-(\d{1,2})-(\d{1,2})/);
  if (m) return valida(+m[1], +m[2], +m[3]);
  m = s.match(/^(\d{1,2})[/.-](\d{1,2})[/.-](\d{2,4})/);
  if (m) {
    const ano = +m[3] < 100 ? 2000 + +m[3] : +m[3];
    return valida(ano, +m[2], +m[1]);
  }
  return null;
}

// ---------------------------------------------------------------- leitura
// exceljs lê só .xlsx (o .xls antigo não é suportado: salve como .xlsx).
function valorSimples(v) {
  if (v === null || v === undefined) return '';
  if (v instanceof Date) return v.getTime() / 86400000 + 25569; // data -> número de série
  if (typeof v === 'object') {
    if ('result' in v) return valorSimples(v.result);
    if (Array.isArray(v.richText)) return v.richText.map((p) => p.text || '').join('');
    if ('text' in v) return valorSimples(v.text);
    return '';
  }
  return v;
}

async function lerPlanilha(arquivo, aba) {
  const ExcelJS = require('exceljs');
  const wb = new ExcelJS.Workbook();
  if (/\.csv$/i.test(arquivo)) await wb.csv.readFile(arquivo);
  else await wb.xlsx.readFile(arquivo);
  const nomes = wb.worksheets.map((w) => w.name);
  const nomeAba = aba || nomes[0];
  const ws = wb.getWorksheet(nomeAba);
  if (!ws) {
    throw new Error(`Aba "${nomeAba}" não existe. Abas: ${nomes.join(', ')}`);
  }
  const linhas = [];
  for (let r = 1; r <= ws.rowCount; r++) {
    const row = ws.getRow(r);
    const cel = [];
    for (let c = 1; c <= ws.columnCount; c++) cel.push(valorSimples(row.getCell(c).value));
    linhas.push(cel);
  }
  while (linhas.length && linhas[0].every((c) => c === '')) linhas.shift();
  return { nomeAba, linhas };
}

/** Transforma as linhas cruas em registros {linha, data, indicador, valor} + rejeições. */
function interpretar(linhas, comSerial, hoje = new Date()) {
  const rejeitadas = [];
  const registros = [];
  if (linhas.length < 2) {
    return { registros, rejeitadas, formato: 'vazio' };
  }
  const cab = linhas[0].map(semAcento);
  const iData = cab.findIndex((c) => ['data', 'date', 'dia'].includes(c));
  if (iData < 0) {
    throw new Error('Não achei a coluna de data (cabeçalho "data").');
  }
  const iInd = cab.findIndex((c) => ['indicador', 'indicator', 'produto', 'serie'].includes(c));
  const iVal = cab.findIndex((c) => ['valor', 'preco', 'cotacao', 'value', 'price'].includes(c));
  const limiteHoje = `${hoje.getFullYear()}-${pad(hoje.getMonth() + 1)}-${pad(hoje.getDate())}`;

  const colunasLargo = cab
    .map((c, i) => ({ i, id: i === iData ? null : resolverIndicador(c) }))
    .filter((c) => c.id);

  let formato;
  if (iInd >= 0 && iVal >= 0) {
    formato = 'longo';
  } else if (colunasLargo.length > 0) {
    formato = 'largo';
  } else {
    throw new Error(
      'Cabeçalho não reconhecido. Use "data | indicador | valor" ou "data | boi gordo | bezerro ms | bezerro sp | milho".'
    );
  }

  const checar = (n, dataRaw, indTxt, id, valRaw) => {
    const data = lerData(dataRaw, comSerial);
    if (!data) return rejeitadas.push({ linha: n, motivo: `data inválida (${dataRaw})` });
    if (data > limiteHoje) return rejeitadas.push({ linha: n, motivo: `data futura (${data})` });
    if (data < '2015-01-01')
      return rejeitadas.push({ linha: n, motivo: `data antiga demais (${data})` });
    if (!id)
      return rejeitadas.push({ linha: n, motivo: `indicador desconhecido ou ambíguo (${indTxt})` });
    const valor = lerNumero(valRaw);
    if (!Number.isFinite(valor) || valor <= 0) {
      return rejeitadas.push({ linha: n, motivo: `valor inválido (${valRaw})` });
    }
    const [min, max] = INDICADORES[id].faixa;
    if (valor < min || valor > max) {
      return rejeitadas.push({
        linha: n,
        motivo: `valor fora da faixa ${min}–${max} (${valor}) em ${id}`,
      });
    }
    registros.push({ linha: n, data, indicador: id, valor: Math.round(valor * 100) / 100 });
  };

  for (let r = 1; r < linhas.length; r++) {
    const l = linhas[r];
    if (l.every((c) => c === '' || c == null)) continue;
    if (formato === 'longo') {
      checar(r + 1, l[iData], l[iInd], resolverIndicador(l[iInd]), l[iVal]);
    } else {
      for (const c of colunasLargo) {
        if (l[c.i] === '' || l[c.i] == null) continue; // célula vazia = sem cotação naquele dia
        checar(r + 1, l[iData], cab[c.i], c.id, l[c.i]);
      }
    }
  }

  // duplicatas dentro da própria planilha
  const vistos = new Map();
  const unicos = [];
  for (const reg of registros) {
    const k = `${reg.indicador}|${reg.data}`;
    if (vistos.has(k)) {
      const antes = vistos.get(k);
      rejeitadas.push({
        linha: reg.linha,
        motivo:
          antes.valor === reg.valor
            ? `duplicada da linha ${antes.linha}`
            : `conflito com a linha ${antes.linha} (${antes.valor} x ${reg.valor}) em ${k}`,
      });
    } else {
      vistos.set(k, reg);
      unicos.push(reg);
    }
  }
  return { registros: unicos, rejeitadas, formato };
}

/** Dias úteis (seg–sex) sem cotação dentro do intervalo de cada indicador — informativo (há feriados). */
function diasUteisFaltando(registros) {
  const porInd = {};
  for (const r of registros) (porInd[r.indicador] ||= []).push(r.data);
  const saida = {};
  for (const [id, datas] of Object.entries(porInd)) {
    const set = new Set(datas);
    const ord = [...set].sort();
    const faltam = [];
    const d = new Date(`${ord[0]}T00:00:00Z`);
    const fim = new Date(`${ord[ord.length - 1]}T00:00:00Z`);
    for (; d <= fim; d.setUTCDate(d.getUTCDate() + 1)) {
      const dow = d.getUTCDay();
      const iso = d.toISOString().slice(0, 10);
      if (dow !== 0 && dow !== 6 && !set.has(iso)) faltam.push(iso);
    }
    saida[id] = { de: ord[0], ate: ord[ord.length - 1], total: ord.length, faltam };
  }
  return saida;
}

// ---------------------------------------------------------------- execução
async function main() {
  const args = process.argv.slice(2);
  const apply = args.includes('--apply');
  const iAba = args.indexOf('--aba');
  const aba = iAba >= 0 ? args[iAba + 1] : undefined;
  const arquivo = args.find((a, i) => !a.startsWith('--') && args[i - 1] !== '--aba');
  if (!arquivo) {
    console.error(
      'Uso: node scripts/importar-cotacoes.cjs <arquivo.xlsx|csv> [--aba "Nome"] [--apply]'
    );
    process.exit(2);
  }
  if (!fs.existsSync(arquivo)) {
    console.error(`Arquivo não encontrado: ${arquivo}`);
    process.exit(2);
  }

  const { nomeAba, linhas } = await lerPlanilha(arquivo, aba);
  const { registros, rejeitadas, formato } = interpretar(linhas, true);
  const cobertura = registros.length ? diasUteisFaltando(registros) : {};

  console.log(`Arquivo: ${path.basename(arquivo)} | aba: ${nomeAba} | formato: ${formato}`);
  console.log(`Linhas válidas: ${registros.length} | rejeitadas: ${rejeitadas.length}`);
  for (const [id, c] of Object.entries(cobertura)) {
    console.log(
      `  ${INDICADORES[id].nome}: ${c.total} cotações de ${c.de} a ${c.ate}; dias úteis sem cotação: ${c.faltam.length}` +
        (c.faltam.length ? ` (ex.: ${c.faltam.slice(0, 5).join(', ')})` : '')
    );
  }
  if (rejeitadas.length) {
    console.log('Rejeitadas (até 30):');
    rejeitadas.slice(0, 30).forEach((r) => console.log(`  linha ${r.linha}: ${r.motivo}`));
  }

  if (!apply) {
    console.log('\nSIMULAÇÃO: nada foi gravado. Rode de novo com --apply para gravar.');
    return;
  }
  if (rejeitadas.length) {
    console.error(
      '\nHá linhas rejeitadas. Corrija a planilha antes de usar --apply (nada foi gravado).'
    );
    process.exit(1);
  }
  const url = process.env.SUPABASE_URL || process.env.VITE_SUPABASE_URL;
  const chave = process.env.APP_SECRET_KEY;
  if (!url || !chave) {
    console.error('Defina SUPABASE_URL e APP_SECRET_KEY no ambiente para usar --apply.');
    process.exit(2);
  }
  const { createClient } = require('@supabase/supabase-js');
  const sb = createClient(url, chave, { auth: { persistSession: false } });

  // o que já existe (por indicador) no intervalo da planilha
  const existentes = new Set();
  for (const id of Object.keys(cobertura)) {
    const { de, ate } = cobertura[id];
    const { data, error } = await sb
      .from('market_quotes')
      .select('indicator,date')
      .eq('indicator', id)
      .gte('date', de)
      .lte('date', ate)
      .limit(5000);
    if (error) throw error;
    (data || []).forEach((r) => existentes.add(`${r.indicator}|${r.date}`));
  }
  const novos = registros.filter((r) => !existentes.has(`${r.indicador}|${r.data}`));
  console.log(
    `\nJá existentes (preservados): ${registros.length - novos.length} | novos a gravar: ${novos.length}`
  );

  let gravados = 0;
  for (let i = 0; i < novos.length; i += 500) {
    const lote = novos
      .slice(i, i + 500)
      .map((r) => ({ indicator: r.indicador, date: r.data, value: r.valor, fonte: 'PLANILHA' }));
    const { error } = await sb
      .from('market_quotes')
      .upsert(lote, { onConflict: 'indicator,date', ignoreDuplicates: true });
    if (error) throw error;
    gravados += lote.length;
  }
  await sb.from('market_import_logs').insert({
    job_name: 'importacao-planilha',
    status: 'success',
    indicators_ok: gravados,
    indicators_failed: 0,
    indicators_skipped: registros.length - novos.length,
    details: { arquivo: path.basename(arquivo), aba: nomeAba, formato, cobertura },
  });
  console.log(
    `Gravados: ${gravados}. Importação registrada em market_import_logs (importacao-planilha).`
  );
}

module.exports = { lerNumero, lerData, resolverIndicador, interpretar, diasUteisFaltando };

if (require.main === module) {
  main().catch((e) => {
    console.error('ERRO:', e.message || e);
    process.exit(1);
  });
}
