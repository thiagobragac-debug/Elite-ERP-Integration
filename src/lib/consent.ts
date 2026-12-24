/** Consentimento de cookies/medição (LGPD). Nada de rastreador carrega sem 'all' (LAN-04). */
export type ConsentValue = 'all' | 'essential' | null;

const CONSENT_KEY = '@tauze_cookie_consent';
/** Disparado quando a escolha muda (detail = 'all' | 'essential'). */
export const CONSENT_EVENT = 'tauze:consentimento';
/** Pede para reabrir o aviso (link "Preferências de cookies"). */
export const ABRIR_COOKIES_EVENT = 'tauze:abrir-cookies';

/** Há algum rastreador configurado (GA, Pixel, chat do site ou PostHog)? Se sim, o aviso aparece. */
export const temRastreador = (s: {
  landing_analytics_id?: string | null;
  landing_pixel_id?: string | null;
  landing_chat_script?: string | null;
}): boolean =>
  !!(
    s.landing_analytics_id ||
    s.landing_pixel_id ||
    s.landing_chat_script ||
    import.meta.env.VITE_POSTHOG_KEY
  );

export const lerConsentimento = (): ConsentValue => {
  try {
    const v = localStorage.getItem(CONSENT_KEY);
    return v === 'all' || v === 'essential' ? v : null;
  } catch {
    return null;
  }
};

export const gravarConsentimento = (v: 'all' | 'essential'): void => {
  try {
    localStorage.setItem(CONSENT_KEY, v);
  } catch {
    // armazenamento bloqueado: vale só para esta visita
  }
  window.dispatchEvent(new CustomEvent(CONSENT_EVENT, { detail: v }));
};
