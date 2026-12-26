import type { FormatoExportacao } from '../../components/DataTable/BotaoExportar';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';

export const exportarLista = (
  formato: FormatoExportacao,
  linhas: Record<string, unknown>[],
  arquivo: string,
  titulo: string
) => {
  if (formato === 'csv') {
    exportToCSV(linhas, arquivo);
  } else if (formato === 'excel') {
    void exportToExcel(linhas, arquivo);
  } else {
    void exportToPDF(linhas, arquivo, titulo);
  }
};
