import { useSyncExternalStore } from 'react';

/** Quem está sem sessão guardada neste aparelho é visitante: vê o site, não o sistema. */
export const temSessaoGuardada = (): boolean => {
  try {
    return Object.keys(localStorage).some((k) => /^sb-.*-auth-token$/.test(k));
  } catch {
    return false;
  }
};

/**
 * Volta do Google ou do link do e-mail: a sessão vem no endereço e só o sistema sabe lê-la.
 * "entrou" traz a sessão; "recusado" traz o motivo da recusa (a pessoa desistiu, o link venceu).
 */
export const voltaDoLogin = (): 'entrou' | 'recusado' | null => {
  const partes = [window.location.hash.slice(1), window.location.search.slice(1)].map(
    (p) => new URLSearchParams(p)
  );
  if (partes[0].has('access_token')) {
    return 'entrou';
  }
  return partes.some((p) => p.has('error') && p.has('error_description')) ? 'recusado' : null;
};

/** Este endereço, para esta pessoa, é a página inicial do site? */
export const abreInicio = (caminho: string): boolean =>
  caminho === '/' && !temSessaoGuardada() && voltaDoLogin() === null;

const semAssinatura = () => () => undefined;

/** Valor que só existe no navegador; na página gravada pelo build vale o padrão, e as duas telas batem. */
export const useNoNavegador = <T extends string | boolean | null>(ler: () => T, noBuild: T): T =>
  useSyncExternalStore(semAssinatura, ler, () => noBuild);

/** Aplicativo instalado no aparelho, aberto pelo ícone. */
export const abertoPeloIcone = (): boolean =>
  !!window.matchMedia?.('(display-mode: standalone)').matches ||
  (navigator as Navigator & { standalone?: boolean }).standalone === true;
