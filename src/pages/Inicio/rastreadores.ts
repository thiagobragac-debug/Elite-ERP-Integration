/**
 * Medição (Google Analytics, Meta Pixel) e chat do site público.
 * Só a landing chama, e só depois do aceite de cookies. Nada disto roda no sistema logado (LAND-01).
 */
interface ConfigRastreadores {
  landing_analytics_id?: string | null;
  landing_pixel_id?: string | null;
  landing_chat_script?: string | null;
}

const ID_GA = 'ga-script';
const ID_PIXEL = 'fb-pixel';
const ID_CHAT = 'landing-chat-container';

export const rastreadoresLigados = (): boolean =>
  !!document.querySelector(`#${ID_GA}, #${ID_PIXEL}, #${ID_CHAT}`);

function novoScript(id: string, codigo: string) {
  const s = document.createElement('script');
  s.id = id;
  s.innerHTML = codigo;
  document.head.appendChild(s);
}

export function ligarRastreadores(cfg: ConfigRastreadores): void {
  const ga = cfg.landing_analytics_id;
  if (ga && !document.getElementById(ID_GA)) {
    const script = document.createElement('script');
    script.id = ID_GA;
    script.async = true;
    script.src = `https://www.googletagmanager.com/gtag/js?id=${encodeURIComponent(ga)}`;
    document.head.appendChild(script);
    novoScript(
      'ga-inline',
      `window.dataLayer = window.dataLayer || [];
       function gtag(){dataLayer.push(arguments);}
       gtag('js', new Date());
       gtag('config', ${JSON.stringify(ga)});`
    );
  }

  const pixel = cfg.landing_pixel_id;
  if (pixel && !document.getElementById(ID_PIXEL)) {
    novoScript(
      ID_PIXEL,
      `!function(f,b,e,v,n,t,s)
       {if(f.fbq)return;n=f.fbq=function(){n.callMethod?
       n.callMethod.apply(n,arguments):n.queue.push(arguments)};
       if(!f._fbq)f._fbq=n;n.push=n;n.loaded=!0;n.version='2.0';
       n.queue=[];t=b.createElement(e);t.async=!0;
       t.src=v;s=b.getElementsByTagName(e)[0];
       s.parentNode.insertBefore(t,s)}(window, document,'script',
       'https://connect.facebook.net/en_US/fbevents.js');
       fbq('init', ${JSON.stringify(pixel)});
       fbq('track', 'PageView');`
    );
  }

  const chat = cfg.landing_chat_script;
  if (chat && !document.getElementById(ID_CHAT)) {
    const caixa = document.createElement('div');
    caixa.id = ID_CHAT;
    document.body.appendChild(caixa);
    const doc = new DOMParser().parseFromString(chat, 'text/html');
    // <script> solto cai no <head> do documento analisado; os demais elementos, no <body>
    for (const el of [...doc.head.childNodes, ...doc.body.childNodes]) {
      if (el.nodeName !== 'SCRIPT') {
        caixa.appendChild(document.importNode(el, true));
        continue;
      }
      // script vindo do analisador não executa: precisa ser recriado
      const s = document.createElement('script');
      for (const attr of (el as HTMLScriptElement).attributes) {
        s.setAttribute(attr.name, attr.value);
      }
      s.innerHTML = (el as HTMLScriptElement).innerHTML;
      caixa.appendChild(s);
    }
  }
}
