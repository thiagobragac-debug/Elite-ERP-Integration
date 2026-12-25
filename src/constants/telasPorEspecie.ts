import { regrasDaEspecie } from './especies';

/** Telas do Rebanho que a espécie não usa: somem do menu e da busca. Espécie fora da lista usa todas. */
const TELAS_QUE_NAO_USA: Record<string, Record<string, string>> = {
  equino: {
    '/rebanho/lote': 'Lotes',
    '/rebanho/pesagem': 'Pesagens & GMD',
    '/rebanho/nutricao': 'Nutrição',
    '/rebanho/confinamento': 'Confinamento',
  },
  ovino: { '/rebanho/confinamento': 'Confinamento' },
  caprino: { '/rebanho/confinamento': 'Confinamento' },
};

/** Limite do plano em que a espécie conta. Igual a `especies.criacao_limite`. */
const LIMITE_POR_ESPECIE: Record<string, string> = {
  bovino: 'bovinos',
  bubalino: 'bufalos',
  equino: 'tropa',
  ovino: 'ovinos_caprinos',
  caprino: 'ovinos_caprinos',
};

export const limiteDaEspecie = (especieId?: string | null): string =>
  LIMITE_POR_ESPECIE[especieId || 'bovino'] ?? String(especieId);

/** Nome da tela que a espécie não usa, ou null quando a tela serve para ela. */
export const telaForaDaEspecie = (caminho: string, especieId?: string | null): string | null =>
  Object.entries(TELAS_QUE_NAO_USA[especieId ?? ''] ?? {}).find(
    ([tela]) => caminho === tela || caminho.startsWith(`${tela}/`)
  )?.[1] ?? null;

/** Espécie que esta versão ainda não conhece aparece pelo código, com a primeira letra maiúscula. */
export const nomeDaEspecie = (especieId: string): string =>
  regrasDaEspecie(especieId)?.nome ?? especieId.charAt(0).toUpperCase() + especieId.slice(1);
