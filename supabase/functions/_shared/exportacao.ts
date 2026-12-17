// SAAS-10 · exportação completa dos dados do cliente (LGPD: portabilidade). Parte pura, sem Deno nem rede,
// para o vitest cobrir: monta o CSV (Excel em português: separador ";", UTF-8 com BOM) e o texto de leitura.

export const SEPARADOR = ';';
const BOM = '﻿';

/** Valor de uma célula: vazio para nulo, JSON para objeto/lista, aspas duplicadas e proteção contra fórmula. */
export function celulaCsv(valor: unknown): string {
  if (valor === null || valor === undefined) {
    return '';
  }
  let txt: string;
  if (typeof valor === 'object') {
    txt = JSON.stringify(valor);
  } else {
    txt = String(valor);
  }
  // Planilha executa texto que começa com = + - @ como fórmula; o apóstrofo mantém o texto como texto.
  // Número de verdade (-5, 3.2) não leva apóstrofo.
  if (/^[=+\-@\t\r]/.test(txt) && !(typeof valor === 'number' || typeof valor === 'bigint')) {
    txt = `'${txt}`;
  }
  return /[";\r\n]/.test(txt) ? `"${txt.replace(/"/g, '""')}"` : txt;
}

export function linhaCsv(valores: unknown[]): string {
  return valores.map(celulaCsv).join(SEPARADOR);
}

/** Primeira parte de um CSV: BOM + cabeçalho com as colunas na ordem do catálogo. */
export function cabecalhoCsv(colunas: string[]): string {
  return `${BOM}${linhaCsv(colunas)}\r\n`;
}

/** Um pedaço do corpo do CSV (uma página de linhas): cada linha termina em CRLF. Permite montar o arquivo aos poucos. */
export function linhasCsv(colunas: string[], linhas: Array<Record<string, unknown>>): string {
  return linhas.map((l) => `${linhaCsv(colunas.map((c) => l[c]))}\r\n`).join('');
}

/** CSV completo de uma tabela: cabeçalho com as colunas na ordem do catálogo. */
export function montarCsv(colunas: string[], linhas: Array<Record<string, unknown>>): string {
  return cabecalhoCsv(colunas) + linhasCsv(colunas, linhas);
}

/**
 * Exportação em fluxo (conta grande): grava cada arquivo do ZIP aos poucos, comprimindo página a página, em vez de
 * juntar todas as tabelas em memória antes de compactar. `zip` é o Zip do fflate; `novoArquivo` cria a entrada
 * (ZipDeflate). Aqui só entra a ordem das chamadas, para o vitest cobrir sem a biblioteca.
 */
export interface EntradaZip {
  push(dados: Uint8Array, final?: boolean): void;
}
export interface ZipEmFluxo {
  add(entrada: EntradaZip): void;
}
export async function gravarArquivoEmFluxo(
  zip: ZipEmFluxo,
  novoArquivo: (nome: string) => EntradaZip,
  nome: string,
  codificar: (texto: string) => Uint8Array,
  partes: AsyncIterable<string>
): Promise<void> {
  const entrada = novoArquivo(nome);
  zip.add(entrada);
  try {
    for await (const parte of partes) {
      if (parte.length > 0) {
        entrada.push(codificar(parte), false);
      }
    }
  } finally {
    // fecha a entrada mesmo se a leitura falhar no meio: o ZIP continua válido (o arquivo fica só com o que foi lido)
    entrada.push(new Uint8Array(0), true);
  }
}

/** Nome do arquivo dentro do ZIP: só letras minúsculas, números e sublinhado. */
export function nomeDoCsv(tabela: string): string {
  return `${tabela.toLowerCase().replace(/[^a-z0-9_]/g, '_')}.csv`;
}

export function carimboDeArquivo(d: Date): string {
  const p = (n: number) => String(n).padStart(2, '0');
  return `${d.getUTCFullYear()}${p(d.getUTCMonth() + 1)}${p(d.getUTCDate())}-${p(d.getUTCHours())}${p(d.getUTCMinutes())}${p(d.getUTCSeconds())}`;
}

export interface ResumoTabela {
  tabela: string;
  linhas: number;
  erro?: string;
}

export function textoLeiaMe(empresa: string, geradoEm: Date, tabelas: ResumoTabela[]): string {
  const comDados = tabelas.filter((t) => t.linhas > 0);
  const comErro = tabelas.filter((t) => t.erro);
  const linhas = [
    `Exportação dos dados de "${empresa}"`,
    `Gerada em ${geradoEm.toISOString()}.`,
    '',
    'Cada arquivo .csv é uma tabela do sistema, com todas as linhas da sua empresa.',
    'Abra no Excel: separador ponto e vírgula (;), texto em UTF-8. Campos com lista ou objeto vêm como JSON.',
    'O arquivo manifesto.csv traz a quantidade de linhas de cada tabela, para você conferir com as telas.',
    '',
    `Tabelas com dados: ${comDados.length}. Linhas no total: ${comDados.reduce((s, t) => s + t.linhas, 0)}.`,
    'Não fazem parte da exportação: senhas, certificado digital, chaves de acesso e dados técnicos do sistema.',
  ];
  if (comErro.length > 0) {
    linhas.push(
      '',
      'ATENÇÃO: estas tabelas não puderam ser lidas por inteiro e podem estar ausentes ou incompletas. Gere a exportação de novo ou fale com o suporte:',
      ...comErro.map((t) => `  - ${t.tabela}: ${t.erro}`)
    );
  }
  return `${linhas.join('\r\n')}\r\n`;
}

export function manifestoCsv(tabelas: ResumoTabela[]): string {
  return montarCsv(
    ['tabela', 'linhas', 'situacao'],
    tabelas.map((t) => ({
      tabela: t.tabela,
      linhas: t.linhas,
      situacao: t.erro ? `ERRO: ${t.erro}` : 'ok',
    }))
  );
}
