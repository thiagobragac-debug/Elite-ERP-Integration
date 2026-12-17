const UNIDADES = ['bytes', 'KB', 'MB', 'GB', 'TB'];
const BYTES_POR_GB = 1024 ** 3;

/** "6,2 KB", "340 MB", "1,5 GB". Em GB fixo, tudo abaixo de 5 MB aparecia como "0 GB". */
export const formatarBytes = (bytes: number): string => {
  if (!Number.isFinite(bytes) || bytes <= 0) {
    return '0 MB';
  }
  const i = Math.min(UNIDADES.length - 1, Math.floor(Math.log(bytes) / Math.log(1024)));
  const n = bytes / 1024 ** i;
  return `${n.toLocaleString('pt-BR', { maximumFractionDigits: i === 0 || n >= 100 ? 0 : 1 })} ${UNIDADES[i]}`;
};

export const bytesParaGb = (bytes: number): number => bytes / BYTES_POR_GB;
