import { useSyncExternalStore } from 'react';

/** Quem está sem sessão guardada neste aparelho é visitante: vê o site, não o sistema. */
export const temSessaoGuardada = (): boolean => {
  try {
    return Object.keys(localStorage).some((k) => /^sb-.*-auth-token$/.test(k));
  } catch {
    return false;
  }
};

/** Este endereço, para esta pessoa, é a página inicial do site? */
export const abreInicio = (caminho: string): boolean => caminho === '/' && !temSessaoGuardada();

const semAssinatura = () => () => undefined;

/** Valor que só existe no navegador; na página gravada pelo build vale o padrão, e as duas telas batem. */
export const useNoNavegador = <T extends string | boolean | null>(ler: () => T, noBuild: T): T =>
  useSyncExternalStore(semAssinatura, ler, () => noBuild);

/** Aplicativo instalado no aparelho, aberto pelo ícone. */
export const abertoPeloIcone = (): boolean =>
  !!window.matchMedia?.('(display-mode: standalone)').matches ||
  (navigator as Navigator & { standalone?: boolean }).standalone === true;
