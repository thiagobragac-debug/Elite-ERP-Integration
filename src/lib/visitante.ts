import { useSyncExternalStore } from 'react';

/** Quem está sem sessão guardada neste aparelho é visitante: vê o site, não o sistema. */
export const temSessaoGuardada = (): boolean => {
  try {
    return Object.keys(localStorage).some((k) => /^sb-.*-auth-token$/.test(k));
  } catch {
    return false;
  }
};

/** Endereço em que a página nova fica para aprovação. */
export const ROTA_PAGINA_NOVA = '/inicio-nova';

/** Troque para true quando a página nova for aprovada: ela passa a ser a de "/". */
export const PAGINA_NOVA_NO_AR = false;

/** Este endereço, para esta pessoa, é a página inicial nova? */
export const abrePaginaNova = (caminho: string): boolean => {
  const limpo = caminho.length > 1 ? caminho.replace(/\/+$/, '') : caminho;
  return limpo === ROTA_PAGINA_NOVA || (PAGINA_NOVA_NO_AR && limpo === '/' && !temSessaoGuardada());
};

const semAssinatura = () => () => undefined;

/** Valor que só existe no navegador; na página gravada pelo build vale o padrão, e as duas telas batem. */
export const useNoNavegador = <T extends string | boolean | null>(ler: () => T, noBuild: T): T =>
  useSyncExternalStore(semAssinatura, ler, () => noBuild);

let gravada: string | null = null;

/** Lê a página gravada pelo build antes de o React assumir a tela. Chamar uma vez, na abertura. */
export const guardarPaginaGravada = () => {
  gravada = document.getElementById('root')?.innerHTML.trim() || null;
};

/** HTML da página inicial gravado no build, só para visitante em "/". */
export const paginaGravada = (): string | null =>
  window.location.pathname === '/' && !temSessaoGuardada() ? gravada : null;

/** Aplicativo instalado no aparelho, aberto pelo ícone. */
export const abertoPeloIcone = (): boolean =>
  !!window.matchMedia?.('(display-mode: standalone)').matches ||
  (navigator as Navigator & { standalone?: boolean }).standalone === true;
