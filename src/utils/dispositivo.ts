// Nome amigável do aparelho a partir do user-agent gravado na sessão ("Chrome em Windows").

export const nomeDoDispositivo = (userAgent?: string | null): string => {
  if (!userAgent) {
    return 'Aparelho desconhecido';
  }
  const ua = userAgent;
  const navegador = /Edg\//.test(ua)
    ? 'Edge'
    : /OPR\/|Opera/.test(ua)
      ? 'Opera'
      : /Firefox\//.test(ua)
        ? 'Firefox'
        : /Chrome\//.test(ua)
          ? 'Chrome'
          : /Safari\//.test(ua)
            ? 'Safari'
            : 'Navegador';
  const sistema = /Android/.test(ua)
    ? 'Android'
    : /iPhone|iPad|iPod/.test(ua)
      ? 'iOS'
      : /Windows/.test(ua)
        ? 'Windows'
        : /Mac OS X|Macintosh/.test(ua)
          ? 'macOS'
          : /Linux/.test(ua)
            ? 'Linux'
            : null;
  return sistema ? `${navegador} em ${sistema}` : navegador;
};
