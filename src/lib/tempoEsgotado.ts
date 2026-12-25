/** O banco interrompe o que passa do limite de tempo e desfaz tudo: nada daquele envio ficou gravado. */
export const TEMPO_ESGOTADO = /statement timeout|canceling statement due to/i;

export const SERVIDOR_DEMOROU =
  'o servidor demorou demais e cancelou esta operação. Nada dela foi gravado: tente de novo em instantes.';

export const foiTempoEsgotado = (erro: { code?: string; message?: string } | null): boolean =>
  erro?.code === '57014' || TEMPO_ESGOTADO.test(erro?.message ?? '');
