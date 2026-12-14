/**
 * Eventos de funil da landing (cadastro, plano escolhido, WhatsApp, lead).
 * Só dispara depois do aceite de cookies de medição, e só se houver Analytics/Pixel configurado.
 */
const CONSENT_KEY = '@tauze_cookie_consent';

type GtagFn = (cmd: 'event', nome: string, params?: Record<string, unknown>) => void;
type FbqFn = (cmd: 'trackCustom', nome: string, params?: Record<string, unknown>) => void;

export const trackLanding = (evento: string, params: Record<string, unknown> = {}): void => {
  try {
    if (localStorage.getItem(CONSENT_KEY) !== 'all') {
      return;
    }
    const w = window as unknown as { gtag?: GtagFn; fbq?: FbqFn };
    w.gtag?.('event', evento, params);
    w.fbq?.('trackCustom', evento, params);
  } catch {
    // medição nunca pode quebrar a página
  }
};

/** Converte o clique em um link da landing no evento de funil correspondente (ou null). */
export const eventoDoLink = (
  href: string
): { nome: string; params: Record<string, unknown> } | null => {
  if (href.includes('wa.me')) {
    return { nome: 'whatsapp_click', params: {} };
  }
  if (href.includes('#lead-contact-form')) {
    return { nome: 'cta_falar_especialista', params: {} };
  }
  if (href.includes('/cadastro')) {
    const plano = new URL(href, window.location.origin).searchParams.get('plan');
    return plano
      ? { nome: 'plano_escolhido', params: { plano } }
      : { nome: 'cta_teste_gratis', params: {} };
  }
  if (href.includes('/login')) {
    return { nome: 'cta_entrar', params: {} };
  }
  return null;
};
