/** REL-04: período escolhido na tela de Relatórios → filtros de data que os relatórios entendem. */
export interface PeriodoRelatorio {
  dateStart?: string;
  dateEnd?: string;
  rotulo: string;
}

const iso = (d: Date) =>
  `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
const br = (s: string) => s.split('-').reverse().join('/');

export function resolverPeriodo(id: string, hoje: Date = new Date()): PeriodoRelatorio {
  const a = hoje.getFullYear();
  const m = hoje.getMonth();
  const faixa = (ini: Date, fim: Date, nome: string): PeriodoRelatorio => ({
    dateStart: iso(ini),
    dateEnd: iso(fim),
    rotulo: `${nome}: ${br(iso(ini))} a ${br(iso(fim))}`,
  });
  if (id === 'mes_atual') {
    return faixa(new Date(a, m, 1), new Date(a, m + 1, 0), 'Mês atual');
  }
  if (id === 'mes_passado') {
    return faixa(new Date(a, m - 1, 1), new Date(a, m, 0), 'Mês passado');
  }
  if (id === 'trimestre') {
    const ini = new Date(hoje);
    ini.setDate(ini.getDate() - 90);
    return faixa(ini, hoje, 'Últimos 90 dias');
  }
  if (id === 'ano_civil') {
    return faixa(new Date(a, 0, 1), new Date(a, 11, 31), `Ano ${a}`);
  }
  if (id.startsWith('custom:')) {
    const [, ini, fim] = id.split(':');
    if (
      /^\d{4}-\d{2}-\d{2}$/.test(ini || '') &&
      /^\d{4}-\d{2}-\d{2}$/.test(fim || '') &&
      ini <= fim
    ) {
      return { dateStart: ini, dateEnd: fim, rotulo: `Período: ${br(ini)} a ${br(fim)}` };
    }
  }
  return { rotulo: 'Posição de hoje (sem filtro de período)' };
}

/** Relatórios de fechamento só existem com período: sem escolha, abrem no mês atual. */
export function periodoEfetivo(periodoId: string, obrigatorio: boolean): string {
  return obrigatorio && periodoId === 'todos' ? 'mes_atual' : periodoId;
}
