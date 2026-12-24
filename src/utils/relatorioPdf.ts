/**
 * REL-02/REL-04: o PDF dos relatórios é texto de verdade (dá para selecionar e procurar), com o cabeçalho repetido, as
 * páginas numeradas e quem emitiu. Baixar, imprimir e compartilhar usam este mesmo arquivo. jspdf é carregado sob demanda.
 */
import { formatCpfCnpj } from './validators';
import type { ColunaRelatorio } from '../types/reports';

export interface DocumentoRelatorio {
  titulo: string;
  empresa: { nome?: string | null; documento?: string | null } | null;
  /** "Fazenda Santa Rita · IE 123 · Uberaba/MG", "Todas as fazendas"... */
  fazenda: string;
  periodo: string;
  filtros: string[];
  resumo: { rotulo: string; valor: string }[];
  colunas: ColunaRelatorio[];
  linhas: Record<string, unknown>[];
  avisos: string[];
  /** sem todas as linhas não há total a mostrar */
  incompleto?: boolean;
  usuario?: string | null;
  emitidoEm: Date;
}

/** Só o que a fonte do PDF sabe escrever: sem emoji, seta ou espaço especial. */
export const textoSimples = (v: unknown): string =>
  String(v ?? '')
    .replace(/[\u00a0\u202f\u2009]/g, ' ')
    .replace(/\u2212/g, '-')
    .replace(/→/g, 'para')
    .replace(/≥/g, '>=')
    .replace(/≤/g, '<=')
    // sobra: emojis, símbolos e o que vai além do alfabeto ocidental
    .replace(/[^\n\u0020-\u00ff\u0152\u0153\u2013\u2014\u2018-\u201d\u2022\u2026\u20ac]/gu, '')
    .replace(/ +$/g, '');

/** Conteúdo de uma célula como texto, igual para PDF e planilha. Zero é zero, não vazio. */
export function textoDaCelula(coluna: ColunaRelatorio, linha: Record<string, unknown>): string {
  const v = typeof coluna.accessor === 'function' ? coluna.accessor(linha) : linha[coluna.accessor];
  if (v === null || v === undefined || typeof v === 'object') {
    return '';
  }
  return (
    typeof v === 'number' ? v.toLocaleString('pt-BR', { maximumFractionDigits: 2 }) : String(v)
  ).replace(/[\u00a0\u202f\u2009]/g, ' ');
}

const PARECE_NUMERO = /^(R\$ ?)?[-+]?[\d.]+(,\d+)?( ?(%|kg|kg\/dia|@|h|km|L|UA|dias?))?$/;
const VAZIO = new Set(['', '---', '—', '-']);

/** Colunas de número vão à direita: a que o relatório marcou ou a que só tem número nas primeiras linhas. */
export function colunasNumericas(colunas: ColunaRelatorio[], corpo: string[][]): boolean[] {
  return colunas.map((c, i) => {
    if (c.align) {
      return c.align === 'right';
    }
    const amostra = corpo
      .slice(0, 50)
      .map((l) => l[i])
      .filter((t) => !VAZIO.has(t));
    return amostra.length > 0 && amostra.every((t) => PARECE_NUMERO.test(t));
  });
}

/** Linha de totais, ou null quando nenhuma coluna soma. */
export function linhaDeTotais(
  colunas: ColunaRelatorio[],
  linhas: Record<string, unknown>[]
): string[] | null {
  if (!colunas.some((c) => c.soma)) {
    return null;
  }
  const totais = colunas.map((c) =>
    c.soma
      ? textoSimples(c.soma.como(linhas.reduce((t, l) => t + (Number(c.soma?.de(l) ?? 0) || 0), 0)))
      : ''
  );
  const livre = totais.indexOf('');
  if (livre >= 0) {
    totais[livre] = 'Total';
  }
  return totais;
}

const MARGEM = 12;

export async function montarRelatorioPdf(d: DocumentoRelatorio): Promise<Blob> {
  const [{ jsPDF }, { default: autoTable }] = await Promise.all([
    import('jspdf'),
    import('jspdf-autotable'),
  ]);
  const doc = new jsPDF({
    orientation: d.colunas.length > 6 ? 'landscape' : 'portrait',
    unit: 'mm',
    format: 'a4',
    compress: true,
  });
  const largura = doc.internal.pageSize.getWidth();
  const altura = doc.internal.pageSize.getHeight();
  const util = largura - 2 * MARGEM;
  let y = MARGEM + 4;
  const escrever = (texto: string, tamanho: number, negrito = false, cinza = false) => {
    doc.setFont('helvetica', negrito ? 'bold' : 'normal');
    doc.setFontSize(tamanho);
    doc.setTextColor(cinza ? 90 : 20);
    const partes = doc.splitTextToSize(textoSimples(texto), util) as string[];
    doc.text(partes, MARGEM, y);
    y += partes.length * tamanho * 0.42 + 1;
  };

  escrever(
    [
      d.empresa?.nome || 'Empresa',
      d.empresa?.documento && `CNPJ/CPF ${formatCpfCnpj(d.empresa.documento)}`,
    ]
      .filter(Boolean)
      .join(' · '),
    11,
    true
  );
  escrever(d.fazenda, 9, false, true);
  y += 2;
  escrever(d.titulo, 15, true);
  escrever(d.periodo, 10);
  if (d.filtros.length > 0) {
    escrever(`Filtros: ${d.filtros.join('; ')}`, 9);
  }
  doc.setDrawColor(150);
  doc.line(MARGEM, y, largura - MARGEM, y);
  y += 5;

  if (d.resumo.length > 0) {
    const porLinha = Math.min(d.resumo.length, 4);
    autoTable(doc, {
      startY: y - 2,
      margin: { left: MARGEM, right: MARGEM },
      theme: 'plain',
      styles: {
        fontSize: 10,
        cellPadding: { top: 0.5, bottom: 0.5, left: 0, right: 3 },
        textColor: 20,
      },
      body: Array.from({ length: Math.ceil(d.resumo.length / porLinha) }, (_, i) =>
        d.resumo.slice(i * porLinha, (i + 1) * porLinha)
      ).flatMap((grupo) => [
        grupo.map((r) => ({
          content: textoSimples(r.rotulo),
          styles: { fontSize: 8, textColor: 90 },
        })),
        grupo.map((r) => ({
          content: textoSimples(r.valor),
          styles: {
            fontStyle: 'bold' as const,
            cellPadding: { top: 0, bottom: 2, left: 0, right: 3 },
          },
        })),
      ]),
    });
    y = (doc as any).lastAutoTable.finalY + 3;
  }

  const corpo = d.linhas.map((l) => d.colunas.map((c) => textoSimples(textoDaCelula(c, l))));
  const direita = colunasNumericas(d.colunas, corpo);
  const totais = d.incompleto ? null : linhaDeTotais(d.colunas, d.linhas);
  // número não quebra de linha ("R$" em cima e o valor embaixo), se couber na página
  const fonte = d.colunas.length > 10 ? 7 : 8;
  doc.setFont('helvetica', 'bold');
  doc.setFontSize(fonte);
  const minimos = d.colunas.map((_, i) => {
    if (!direita[i]) {
      return 0;
    }
    const maior = [...corpo, totais ?? []].reduce((m, l) => {
      const t = String(l[i] ?? '');
      return t.length > m.length ? t : m;
    }, '');
    return doc.getTextWidth(maior) + 3.4;
  });
  const cabem = minimos.reduce((a, b) => a + b, 0) <= util * 0.75;
  autoTable(doc, {
    startY: y,
    margin: { left: MARGEM, right: MARGEM, top: MARGEM + 6, bottom: MARGEM + 6 },
    columnStyles: Object.fromEntries(
      minimos.flatMap((w, i) => (cabem && w > 0 ? [[i, { minCellWidth: w }]] : []))
    ),
    head: [d.colunas.map((c) => textoSimples(c.header))],
    body: corpo,
    foot: totais ? [totais] : undefined,
    showHead: 'everyPage',
    showFoot: 'lastPage',
    rowPageBreak: 'avoid',
    theme: 'grid',
    styles: {
      fontSize: fonte,
      cellPadding: 1.4,
      textColor: 20,
      lineColor: 200,
      lineWidth: 0.1,
      overflow: 'linebreak',
    },
    headStyles: { fillColor: [235, 238, 236], textColor: 20, fontStyle: 'bold' },
    footStyles: { fillColor: [245, 245, 245], textColor: 20, fontStyle: 'bold' },
    didParseCell: ({ cell, column }) => {
      if (direita[column.index]) {
        cell.styles.halign = 'right';
      }
    },
  });
  y = (doc as any).lastAutoTable.finalY + 6;
  for (const aviso of d.avisos) {
    if (y > altura - MARGEM - 14) {
      doc.addPage();
      y = MARGEM + 8;
    }
    escrever(`Observação: ${aviso}`, 8, false, true);
  }

  const paginas = doc.getNumberOfPages();
  const emissao = `Emitido em ${d.emitidoEm.toLocaleString('pt-BR', {
    timeZone: 'America/Sao_Paulo',
    dateStyle: 'short',
    timeStyle: 'short',
  })}${d.usuario ? ` por ${d.usuario}` : ''} · Tauze ERP`;
  for (let p = 1; p <= paginas; p++) {
    doc.setPage(p);
    doc.setFont('helvetica', 'normal');
    doc.setFontSize(8);
    doc.setTextColor(90);
    if (p > 1) {
      doc.text(textoSimples(`${d.titulo} · ${d.periodo}`), MARGEM, MARGEM + 2);
    }
    doc.text(textoSimples(emissao), MARGEM, altura - MARGEM + 2);
    doc.text(`Página ${p} de ${paginas}`, largura - MARGEM, altura - MARGEM + 2, {
      align: 'right',
    });
  }
  doc.setProperties({ title: textoSimples(d.titulo), author: textoSimples(d.empresa?.nome || '') });
  return doc.output('blob');
}

export function baixarArquivo(conteudo: Blob, nome: string) {
  const url = URL.createObjectURL(conteudo);
  const link = document.createElement('a');
  link.href = url;
  link.download = nome;
  document.body.appendChild(link);
  link.click();
  link.remove();
  setTimeout(() => URL.revokeObjectURL(url), 60_000);
}

/** Abre a impressão do navegador com o PDF. false = este aparelho não imprime por aqui (celular): baixe o arquivo. */
export function imprimirPdf(conteudo: Blob): Promise<boolean> {
  if (!navigator.pdfViewerEnabled) {
    return Promise.resolve(false);
  }
  document.getElementById('impressao-relatorio')?.remove();
  const url = URL.createObjectURL(conteudo);
  const quadro = document.createElement('iframe');
  quadro.id = 'impressao-relatorio';
  quadro.title = 'Impressão do relatório';
  quadro.style.cssText = 'position:fixed;right:0;bottom:0;width:1px;height:1px;border:0;opacity:0';
  return new Promise((resolve) => {
    quadro.onload = () => {
      try {
        quadro.contentWindow?.focus();
        quadro.contentWindow?.print();
        resolve(true);
      } catch {
        resolve(false);
      }
      setTimeout(() => URL.revokeObjectURL(url), 300_000);
    };
    quadro.src = url;
    document.body.appendChild(quadro);
  });
}

/** Entrega o arquivo ao WhatsApp, e-mail etc. do aparelho; onde não dá, baixa para a pessoa anexar. */
export async function compartilharPdf(
  conteudo: Blob,
  nome: string,
  titulo: string
): Promise<'compartilhado' | 'cancelado' | 'baixado'> {
  const arquivo = new File([conteudo], nome, { type: 'application/pdf' });
  if (navigator.canShare?.({ files: [arquivo] })) {
    try {
      await navigator.share({ files: [arquivo], title: titulo });
      return 'compartilhado';
    } catch (e) {
      if ((e as Error).name === 'AbortError') {
        return 'cancelado';
      }
      // o navegador exige toque recente e o relatório pode ter demorado: cai no arquivo baixado
    }
  }
  baixarArquivo(conteudo, nome);
  return 'baixado';
}
