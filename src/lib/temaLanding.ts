export type TemaLanding = 'light' | 'dark';

export const TEMA_LANDING_KEY = '@tauze_landing_theme';

/** Escolha do visitante; sem ela, a preferência do sistema (LAN-25). */
export const temaInicial = (): TemaLanding => {
  try {
    const salvo = localStorage.getItem(TEMA_LANDING_KEY);
    if (salvo === 'light' || salvo === 'dark') {
      return salvo;
    }
  } catch {
    // armazenamento bloqueado: segue o sistema
  }
  // na pré-renderização do build não existe janela: sai no tema escuro
  if (typeof window === 'undefined') {
    return 'dark';
  }
  return window.matchMedia?.('(prefers-color-scheme: light)')?.matches ? 'light' : 'dark';
};
