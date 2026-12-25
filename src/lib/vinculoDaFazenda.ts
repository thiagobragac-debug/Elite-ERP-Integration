interface ComVinculo {
  is_global?: boolean | null;
  fazenda_id?: string | null;
  unidade_id?: string | null;
  fazendas_vinculadas?: string[] | null;
}

/** Aviso dos cadastros que ninguém ligou a uma fazenda: aparecem na lista para serem completados. */
export const SEM_FAZENDA = 'Sem fazenda';
export const DICA_SEM_FAZENDA = 'Edite o cadastro e escolha a fazenda ou marque para todas';

/** Cadastro que não é de todas as fazendas nem de alguma: escondido, ninguém perceberia a falta. */
export const semFazenda = (c: ComVinculo): boolean =>
  !c.is_global && !c.fazenda_id && !c.unidade_id && !c.fazendas_vinculadas?.length;

/** Cliente que a lista da fazenda mostra: dela, de todas, ou ainda sem fazenda (com aviso). */
export const clienteNaFazenda = (c: ComVinculo, fazendaId?: string | null): boolean =>
  !!c.is_global || semFazenda(c) || (!!fazendaId && !!c.fazendas_vinculadas?.includes(fazendaId));

/**
 * Contas bancárias que a fazenda enxerga: a mesma regra do saldo (get_banking_consolidated_balance).
 * A conta costuma ser da empresa; filtrar só por um dos vínculos deixava a lista vazia.
 */
export const filtroDeContas = (fazendaId: string, unidadeId?: string | null): string =>
  [
    `fazenda_id.eq.${fazendaId}`,
    'is_global.is.true',
    'and(fazenda_id.is.null,unidade_id.is.null)',
    ...(unidadeId ? [`unidade_id.eq.${unidadeId}`] : []),
  ].join(',');
