/**
 * O que a ficha do animal diz sobre carência de abate. Carência vem sempre antes de "em quarentena", e sem resposta
 * do servidor a ficha diz que não conferiu: nunca "liberado".
 */
export interface SituacaoSanitaria {
  status: 'a_chegar' | 'fora' | 'desconhecida' | 'carencia' | 'quarentena' | 'liberado' | 'livre';
  text: string;
  /** palavra do cartão Segurança Sanitária */
  valor: string;
  color: string;
  bg: string;
}

const CINZA = { color: '#64748b', bg: 'rgba(100, 116, 139, 0.12)' };
const AMBAR = { color: '#b45309', bg: 'rgba(245, 158, 11, 0.15)' };
const VERDE = { color: '#10b981', bg: 'rgba(16, 185, 129, 0.1)' };

export function situacaoSanitaria(a: {
  status?: string | null;
  /** resposta do servidor; `undefined` = ainda não respondeu, `null` = o animal não está na lista dele */
  carencia:
    | { em_carencia_abate: boolean | null; carencia_abate_ate: string | null }
    | null
    | undefined;
  falhou: boolean;
  prontoParaAbate: boolean;
}): SituacaoSanitaria {
  const status = String(a.status || '').toUpperCase();
  if (status === 'A_CHEGAR') {
    return { status: 'a_chegar', text: 'Comprado, ainda não chegou', valor: 'A CHEGAR', ...CINZA };
  }
  if (!['ATIVO', 'QUARENTENA', ''].includes(status)) {
    return { status: 'fora', text: 'Fora do rebanho', valor: 'FORA DO REBANHO', ...CINZA };
  }
  const quarentena = status === 'QUARENTENA';
  if (!a.falhou && a.carencia?.em_carencia_abate) {
    const ate = String(a.carencia.carencia_abate_ate || '')
      .slice(0, 10)
      .split('-')
      .reverse()
      .join('/');
    return {
      status: 'carencia',
      text: `Em carência até ${ate || 'data não informada'}${quarentena ? ', em quarentena' : ''}`,
      valor: 'BLOQUEADO',
      ...AMBAR,
    };
  }
  if (a.falhou || !a.carencia) {
    const conferindo = !a.falhou && a.carencia === undefined;
    return {
      status: 'desconhecida',
      text: conferindo ? 'Conferindo a carência' : 'Carência não conferida',
      valor: conferindo ? 'CONFERINDO' : 'NÃO CONFERIDO',
      ...AMBAR,
    };
  }
  if (quarentena) {
    return { status: 'quarentena', text: 'Em quarentena', valor: 'EM QUARENTENA', ...CINZA };
  }
  return a.prontoParaAbate
    ? { status: 'liberado', text: 'Pronto para abate', valor: 'LIBERADO', ...VERDE }
    : { status: 'livre', text: 'Sem carência sanitária', valor: 'LIBERADO', ...CINZA };
}
