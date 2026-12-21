import { useEffect } from 'react';
import { useLocation } from 'react-router-dom';

/** Título e canonical das páginas públicas (LAN-15). Fora delas, o título segue o que o sistema define. */
export const META_ROTAS_PUBLICAS: Record<string, string> = {
  '/': 'Software de gestão de fazenda e pecuária de corte | Tauze ERP',
  '/login': 'Entrar | Tauze ERP',
  '/cadastro': 'Criar conta e testar grátis | Tauze ERP',
  '/termos': 'Termos de uso | Tauze ERP',
  '/privacidade': 'Política de privacidade | Tauze ERP',
};

export function tituloDaRotaPublica(pathname: string): string | null {
  const limpo = pathname.length > 1 ? pathname.replace(/\/+$/, '') : pathname;
  return META_ROTAS_PUBLICAS[limpo] ?? null;
}

export function useMetaDaRotaPublica(ativo: boolean) {
  const { pathname } = useLocation();
  useEffect(() => {
    if (!ativo) {
      return;
    }
    const titulo = tituloDaRotaPublica(pathname);
    if (titulo) {
      document.title = titulo;
    }
    const base = (import.meta.env.VITE_SITE_URL as string | undefined)?.replace(/\/+$/, '');
    if (base) {
      let link = document.querySelector<HTMLLinkElement>('link[rel="canonical"]');
      if (!link) {
        link = document.createElement('link');
        link.rel = 'canonical';
        document.head.appendChild(link);
      }
      link.href = `${base}${pathname === '/' ? '/' : pathname.replace(/\/+$/, '')}`;
    }
  }, [ativo, pathname]);
}
