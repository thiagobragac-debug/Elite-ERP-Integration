// exceljs, jspdf e jspdf-autotable (~700 KB) são carregados só quando o usuário exporta.
import toast from 'react-hot-toast';
import { hojeBrasilia } from './date';
import { textoDaCelula } from './relatorioPdf';
import type { ColunaRelatorio } from '../types/reports';

/** Data de hoje (AAAA-MM-DD) no fuso local — toISOString() usa UTC e, no Brasil, vira "amanhã" após as 21h. */
const hojeLocal = (): string => {
  const d = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
};

/**
 * Neutraliza "injeção de fórmula" em planilhas: texto digitado por usuário que começa
 * com = + - @ (ou TAB/CR) é executado como fórmula pelo Excel/Calc. O prefixo `'`
 * força texto. Números de verdade (tipo number ou texto numérico simples, ex. "-5,2")
 * não são alterados.
 */
const neutralizarFormula = (val: unknown): string => {
  const s = String(val);
  // Excel brasileiro lê 15.2 como texto ou data: o decimal sai com vírgula
  if (typeof val === 'number') {
    return s.replace('.', ',');
  }
  // traços ("sem valor") e números formatados, com ou sem R$ e unidade, não são fórmula
  const numeroOuTraco = /^(-+|[-+]?(R\$ ?)?\d[\d.]*(,\d+)?( ?[a-z%@/]{1,8})?)$/i;
  if (/^[=+\-@\t\r]/.test(s) && !numeroOuTraco.test(s)) {
    return `'${s}`;
  }
  return s;
};

/**
 * Utility to export data to CSV format
 *
 * Formato para o Excel brasileiro: BOM UTF-8 (senão "ç/ã" abrem quebrados) e ponto e
 * vírgula como separador (com vírgula o Excel pt-BR joga tudo numa coluna só).
 */
export const exportToCSV = (data: any[], filename: string) => {
  if (!data || data.length === 0) {
    toast.error('Não há dados para exportar.');
    return;
  }

  const SEP = ';';
  const headers = Object.keys(data[0]);
  const csvRows = [];
  csvRows.push(headers.join(SEP));

  for (const row of data) {
    const values = headers.map((header) => {
      const val = row[header];
      if (val === null || val === undefined) {
        return '""';
      }
      const stringVal = neutralizarFormula(val).replace(/"/g, '""');
      return `"${stringVal}"`;
    });
    csvRows.push(values.join(SEP));
  }

  const csvContent = `\uFEFF${csvRows.join('\n')}`;
  const blob = new Blob([csvContent], { type: 'text/csv;charset=utf-8;' });
  const url = URL.createObjectURL(blob);
  const link = document.createElement('a');

  link.setAttribute('href', url);
  link.setAttribute('download', `${filename}_${hojeLocal()}.csv`);
  link.style.visibility = 'hidden';

  document.body.appendChild(link);
  link.click();
  document.body.removeChild(link);
};

/**
 * Utility to export data to Excel format (.xlsx)
 */
export const exportToExcel = async (data: any[], filename: string): Promise<void> => {
  if (!data || data.length === 0) {
    toast.error('Não há dados para exportar.');
    return;
  }

  const { montarXlsx } = await import('./planilha');
  const bytes = await montarXlsx(data, 'Dados');

  // Download file
  const blob = new Blob([bytes], {
    type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  });
  const url = URL.createObjectURL(blob);
  const link = document.createElement('a');
  link.href = url;
  link.download = `${filename}_${hojeLocal()}.xlsx`;
  document.body.appendChild(link);
  link.click();
  document.body.removeChild(link);
  URL.revokeObjectURL(url);
};

/** Empresa que aparece no cabeçalho dos PDFs (definida pelo TenantContext). */
let emitente: { nome?: string | null; documento?: string | null } | null = null;
export const definirEmitente = (e: typeof emitente) => {
  emitente = e;
};
export const emitenteAtual = () => emitente;

/**
 * Utility to export data to a professional PDF format
 */
export const exportToPDF = async (data: any[], filename: string, title: string): Promise<void> => {
  if (!data || data.length === 0) {
    toast.error('Não há dados para exportar.');
    return;
  }

  const [{ jsPDF }, { default: autoTable }] = await Promise.all([
    import('jspdf'),
    import('jspdf-autotable'),
  ]);
  const doc = new jsPDF({
    orientation: 'landscape',
    unit: 'mm',
    format: 'a4',
  });

  // Header Design
  doc.setFillColor(15, 23, 42); // Navy blue
  doc.rect(0, 0, 297, 40, 'F');

  doc.setTextColor(255, 255, 255);
  doc.setFontSize(22);
  doc.text(emitente?.nome || 'Tauze ERP', 14, 18);

  doc.setFontSize(10);
  doc.text(
    `RELATÓRIO: ${title.toUpperCase()}${emitente?.documento ? `  ·  CNPJ/CPF ${emitente.documento}` : ''}`,
    14,
    28
  );
  doc.text(`GERADO EM: ${new Date().toLocaleString('pt-BR')}`, 14, 34);

  // Table
  const headers = Object.keys(data[0]);
  const rows = data.map((obj) => headers.map((header) => obj[header]));

  autoTable(doc, {
    head: [headers],
    body: rows,
    startY: 45,
    theme: 'striped',
    headStyles: {
      fillColor: [15, 23, 42],
      textColor: [255, 255, 255],
      fontSize: 10,
      fontStyle: 'bold',
      halign: 'center',
    },
    styles: {
      fontSize: 9,
      cellPadding: 3,
    },
    alternateRowStyles: {
      fillColor: [248, 250, 252],
    },
  });

  // Footer
  const pageCount = (doc as any).internal.getNumberOfPages();
  for (let i = 1; i <= pageCount; i++) {
    doc.setPage(i);
    doc.setFontSize(8);
    doc.setTextColor(148, 163, 184);
    doc.text(
      `Página ${i} de ${pageCount}`,
      doc.internal.pageSize.getWidth() / 2,
      doc.internal.pageSize.getHeight() - 10,
      { align: 'center' }
    );
  }

  doc.save(`${filename}_${hojeLocal()}.pdf`);
};

/**
 * Special CSV export configured for Brazilian Excel compatibility
 * Uses BOM and ';' column separators
 *
 * `contexto`: linhas [rótulo, valor] antes da tabela (empresa, fazenda, período): quem recebe o arquivo por e-mail
 * não tem o sistema para saber de onde e de quando são os números.
 */
export const exportToBrazilianCSV = <T extends object>(
  data: T[],
  columns: ColunaRelatorio[],
  title: string,
  contexto: string[][] = []
) => {
  if (!data || data.length === 0) {
    toast.error('Nenhum dado para exportar');
    return;
  }

  // BOM para garantir que o Excel reconheça UTF-8 (acentos brasileiros)
  const BOM = '\uFEFF';

  // Cabeçalho das colunas separado por ponto e vírgula (padrão Excel Brasil)
  // menos tipográfico e espaço rígido de "R$ 10,00" fazem o Excel ler o número como texto
  const celula = (texto: string) =>
    `"${neutralizarFormula(
      texto.replace(/[\u00a0\u202f]/g, ' ').replace(/\u2212(?=\s?(R\$)?\s?\d)/g, '-')
    )
      .replace(/"/g, '""')
      .replace(/\r?\n/g, ' ')}"`;
  const cabecalho = contexto.length
    ? `${[...contexto, ['Gerado em', new Date().toLocaleString('pt-BR')]]
        .map((linha) => linha.map(celula).join(';'))
        .join('\n')}\n\n`
    : '';
  const csvHeader = `${columns.map((col) => celula(col.header)).join(';')}\n`;

  // Linhas de dados
  const csvRows = data
    .map((item) =>
      columns.map((col) => celula(textoDaCelula(col, item as Record<string, unknown>))).join(';')
    )
    .join('\n');

  const csvContent = BOM + cabecalho + csvHeader + csvRows;
  const blob = new Blob([csvContent], { type: 'text/csv;charset=utf-8;' });
  const url = URL.createObjectURL(blob);
  const link = document.createElement('a');

  const fileName = `${title.replace(/\s+/g, '_')}_${hojeBrasilia()}.csv`;

  link.setAttribute('href', url);
  link.setAttribute('download', fileName);
  link.style.visibility = 'hidden';
  document.body.appendChild(link);
  link.click();
  document.body.removeChild(link);
  URL.revokeObjectURL(url);
};
