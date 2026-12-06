import { useSyncExternalStore } from 'react';

/**
 * Reage a uma media query do navegador (ex.: '(max-width: 767px)').
 * Em ambientes sem matchMedia (SSR / jsdom antigo) devolve `false`.
 */
export function useMediaQuery(query: string): boolean {
  return useSyncExternalStore(
    (onChange) => {
      if (typeof window === 'undefined' || !window.matchMedia) {
        return () => {};
      }
      const mql = window.matchMedia(query);
      mql.addEventListener?.('change', onChange);
      return () => mql.removeEventListener?.('change', onChange);
    },
    () =>
      typeof window !== 'undefined' && window.matchMedia ? window.matchMedia(query).matches : false,
    () => false
  );
}

/** Abaixo disso o shell usa a sidebar como gaveta. Manter igual ao @media dos CSS. */
export const MOBILE_SHELL_QUERY = '(max-width: 767px)';
