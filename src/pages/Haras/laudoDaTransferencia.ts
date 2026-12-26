import { emitenteAtual } from '../../utils/export';
import { formatDateBR } from '../../utils/date';
import { textoSimples } from '../../utils/relatorioPdf';
import type { EmbriaoDaEstacao } from '../../utils/haras';

const A_PREENCHER = '________________________';
type GruposDoLaudo = [string, [string, string][]][];

/** O que vai no laudo, em grupos. O que falta sai como linha para preencher à mão. */
export const linhasDoLaudo = (e: EmbriaoDaEstacao): GruposDoLaudo => {
  const cavalo = (nome: string | null, registro: string | null): string =>
    [nome, registro && registro !== nome && `registro ou identificação ${registro}`]
      .filter(Boolean)
      .join(', ') || A_PREENCHER;
  return [
    [
      'Embrião',
      [
        ['Código', e.codigo ?? A_PREENCHER],
        ['Situação na transferência', e.congelado_em ? 'Congelado' : 'A fresco'],
        ...(e.congelado_em
          ? ([['Congelado em', formatDateBR(e.congelado_em)]] as [string, string][])
          : []),
      ],
    ],
    [
      'Coleta',
      [
        ['Data', e.coletado_em ? formatDateBR(e.coletado_em) : A_PREENCHER],
        ['Doadora', cavalo(e.doadora_nome, e.doadora_registro)],
        ['Garanhão', cavalo(e.garanhao_nome, e.garanhao_registro)],
        ['Veterinário', e.coleta_vet || A_PREENCHER],
      ],
    ],
    [
      'Transferência',
      [
        ['Data', e.transferido_em ? formatDateBR(e.transferido_em) : A_PREENCHER],
        ['Receptora', cavalo(e.receptora_nome, e.receptora_registro)],
        ['Veterinário', e.transferencia_vet || A_PREENCHER],
      ],
    ],
  ];
};

/** Coleta com embriões congelados: um laudo para todos, com o dia da cobertura de onde a associação conta o prazo. */
export const linhasDoLaudoDaColeta = (
  embrioes: EmbriaoDaEstacao[],
  cobertura: string | null
): GruposDoLaudo => {
  const [, coleta] = linhasDoLaudo(embrioes[0]);
  return [
    [
      'Embriões congelados',
      embrioes.map((e) => [
        e.codigo ?? A_PREENCHER,
        e.congelado_em ? `congelado em ${formatDateBR(e.congelado_em)}` : 'a fresco',
      ]),
    ],
    [
      coleta[0],
      [['Data da cobertura', cobertura ? formatDateBR(cobertura) : A_PREENCHER], ...coleta[1]],
    ],
  ];
};

/** Uma página, pronta para assinar. Não é formulário de associação: serve de base para o que ela pedir. */
const baixarLaudo = async (
  titulo: string,
  grupos: GruposDoLaudo,
  veterinario: string | null,
  arquivo: string
): Promise<void> => {
  const { jsPDF } = await import('jspdf');
  const doc = new jsPDF({ unit: 'mm', format: 'a4' });
  const emitente = emitenteAtual();
  const MARGEM = 20;
  let y = 24;
  doc.setFont('helvetica', 'bold');
  doc.setFontSize(16);
  doc.text(titulo, MARGEM, y);
  doc.setFont('helvetica', 'normal');
  doc.setFontSize(10);
  y += 7;
  doc.text(
    textoSimples(
      [emitente?.nome, emitente?.documento && `CNPJ/CPF ${emitente.documento}`]
        .filter(Boolean)
        .join(' - ')
    ),
    MARGEM,
    y
  );
  for (const [grupo, linhas] of grupos) {
    y += 13;
    doc.setFont('helvetica', 'bold');
    doc.setFontSize(12);
    doc.text(grupo, MARGEM, y);
    doc.setDrawColor(200);
    doc.line(MARGEM, y + 2, 210 - MARGEM, y + 2);
    doc.setFontSize(11);
    y += 2;
    for (const [rotulo, valor] of linhas) {
      y += 7;
      doc.setFont('helvetica', 'normal');
      doc.text(rotulo, MARGEM, y);
      const partes = doc.splitTextToSize(textoSimples(valor), 115) as string[];
      doc.text(partes, MARGEM + 55, y);
      y += (partes.length - 1) * 5;
    }
  }
  y += 40;
  doc.line(MARGEM, y, MARGEM + 85, y);
  doc.text(textoSimples(veterinario || 'Veterinário responsável'), MARGEM, y + 6);
  doc.text('CRMV:', MARGEM, y + 13);
  doc.text('Local e data:', MARGEM + 95, y + 6);
  doc.save(arquivo);
};

export const baixarLaudoDaTransferencia = (e: EmbriaoDaEstacao): Promise<void> =>
  baixarLaudo(
    'Laudo de transferência de embrião',
    linhasDoLaudo(e),
    e.transferencia_vet,
    `laudo_transferencia_${e.codigo ?? 'embriao'}.pdf`
  );

export const baixarLaudoDaColeta = (
  embrioes: EmbriaoDaEstacao[],
  cobertura: string | null
): Promise<void> =>
  baixarLaudo(
    'Laudo de coleta de embrião congelado',
    linhasDoLaudoDaColeta(embrioes, cobertura),
    embrioes[0].coleta_vet,
    `laudo_coleta_${embrioes[0].codigo ?? 'embriao'}.pdf`
  );
