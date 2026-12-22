import React, { useEffect, useState } from 'react';
import { useLandingPageData } from './LandingPage/hooks/useLandingPageData';
import { TickerSection } from './LandingPage/components/TickerSection';
import { HeroSection } from './LandingPage/components/HeroSection';
import { InteractiveAppMockup } from './LandingPage/components/InteractiveAppMockup';
import { FeaturesSection } from './LandingPage/components/FeaturesSection';
import { WorkflowSection } from './LandingPage/components/WorkflowSection';
import { PricingSection } from './LandingPage/components/PricingSection';
import { FAQSection } from './LandingPage/components/FAQSection';
import { FooterSection } from './LandingPage/components/FooterSection';
import { FloatingWhatsApp } from './LandingPage/components/FloatingWhatsApp';
import { trackLanding, eventoDoLink } from '../lib/landingTrack';
import { CookieConsent } from './LandingPage/components/CookieConsent';
import {
  ABRIR_COOKIES_EVENT,
  lerConsentimento,
  temRastreador,
  type ConsentValue,
} from '../lib/consent';
import { temaInicial, TEMA_LANDING_KEY, type TemaLanding } from '../lib/temaLanding';
import { useSystemSettings } from '../contexts/SystemSettingsContext';
import './LandingPage/LandingPage.css';

/** Aceita só link do YouTube ou Vimeo (ou o iframe colado do admin) e devolve a URL de incorporação. */
const urlVideoSegura = (bruto: string | null | undefined): string | null => {
  if (!bruto) {
    return null;
  }
  const yt = bruto.match(/(?:youtube\.com\/(?:embed\/|watch\?v=)|youtu\.be\/)([\w-]{6,})/);
  if (yt) {
    return `https://www.youtube.com/embed/${yt[1]}`;
  }
  const vm = bruto.match(/vimeo\.com\/(?:video\/)?(\d+)/);
  return vm ? `https://player.vimeo.com/video/${vm[1]}` : null;
};

export const LandingPage: React.FC = () => {
  const { settings } = useSystemSettings();
  const [consent, setConsent] = useState<ConsentValue>(() => lerConsentimento());
  const temRastreio = temRastreador(settings);
  const [reabrirAviso, setReabrirAviso] = useState(false);
  useEffect(() => {
    const abrir = () => setReabrirAviso(true);
    window.addEventListener(ABRIR_COOKIES_EVENT, abrir);
    return () => window.removeEventListener(ABRIR_COOKIES_EVENT, abrir);
  }, []);
  const mostrarAviso = temRastreio && (consent === null || reabrirAviso);
  const escolherCookies = (v: ConsentValue) => {
    setConsent(v);
    setReabrirAviso(false);
    // quem revoga precisa descarregar os scripts já injetados
    if (v !== 'all' && document.querySelector('#ga-script, #fb-pixel')) {
      window.location.reload();
    }
  };
  const {
    scrolled,
    activeTab,
    setActiveTab,
    faqOpen,
    setFaqOpen,
    weighing,
    weight,
    purchaseStep,
    setPurchaseStep,
    fuelPct,
    plans,
    loadingPlans,
    activeCampaign,
    tickerData,
    handleWeigh,
  } = useLandingPageData();

  const [theme, setTheme] = useState<TemaLanding>(temaInicial);
  // só grava quando a pessoa escolhe: sem isso o padrão viraria "escolha" na primeira visita
  const escolherTema = (t: TemaLanding) => {
    localStorage.setItem(TEMA_LANDING_KEY, t);
    setTheme(t);
  };

  useEffect(() => {
    if (settings.landing_seo_description) {
      let meta = document.querySelector('meta[name="description"]');
      if (!meta) {
        meta = document.createElement('meta');
        meta.setAttribute('name', 'description');
        document.head.appendChild(meta);
      }
      meta.setAttribute('content', settings.landing_seo_description);
    }

    if (settings.landing_seo_keywords) {
      let meta = document.querySelector('meta[name="keywords"]');
      if (!meta) {
        meta = document.createElement('meta');
        meta.setAttribute('name', 'keywords');
        document.head.appendChild(meta);
      }
      meta.setAttribute('content', settings.landing_seo_keywords);
    }

    // Rastreamento só depois do aceite explícito (LGPD).
    if (consent === 'all' && settings.landing_analytics_id) {
      const existingGa = document.getElementById('ga-script');
      if (!existingGa) {
        const script = document.createElement('script');
        script.id = 'ga-script';
        script.async = true;
        script.src = `https://www.googletagmanager.com/gtag/js?id=${settings.landing_analytics_id}`;
        document.head.appendChild(script);

        const scriptInline = document.createElement('script');
        scriptInline.id = 'ga-inline';
        scriptInline.innerHTML = `
          window.dataLayer = window.dataLayer || [];
          function gtag(){dataLayer.push(arguments);}
          gtag('js', new Date());
          gtag('config', '${settings.landing_analytics_id}');
        `;
        document.head.appendChild(scriptInline);
      }
    }

    if (consent === 'all' && settings.landing_pixel_id) {
      const existingPixel = document.getElementById('fb-pixel');
      if (!existingPixel) {
        const scriptInline = document.createElement('script');
        scriptInline.id = 'fb-pixel';
        scriptInline.innerHTML = `
          !function(f,b,e,v,n,t,s)
          {if(f.fbq)return;n=f.fbq=function(){n.callMethod?
          n.callMethod.apply(n,arguments):n.queue.push(arguments)};
          if(!f._fbq)f._fbq=n;n.push=n;n.loaded=!0;n.version='2.0';
          n.queue=[];t=b.createElement(e);t.async=!0;
          t.src=v;s=b.getElementsByTagName(e)[0];
          s.parentNode.insertBefore(t,s)}(window, document,'script',
          'https://connect.facebook.net/en_US/fbevents.js');
          fbq('init', '${settings.landing_pixel_id}');
          fbq('track', 'PageView');
        `;
        document.head.appendChild(scriptInline);
      }
    }
  }, [
    settings.landing_seo_description,
    settings.landing_seo_keywords,
    settings.landing_analytics_id,
    settings.landing_pixel_id,
    consent,
  ]);

  // o link "Demonstrativo" só existe se alguma das três variações for renderizada
  const temDemonstrativo =
    !!settings.landing_show_mockup &&
    (settings.landing_mockup_type === 'video'
      ? !!urlVideoSegura(settings.landing_mockup_video_embed)
      : settings.landing_mockup_type === 'imagem'
        ? !!settings.landing_mockup_image_url
        : !settings.landing_mockup_type || settings.landing_mockup_type === 'simulador');

  return (
    <div
      data-theme={theme}
      onClick={(e) => {
        const link = (e.target as HTMLElement).closest('a');
        const href = link?.getAttribute('href');
        const ev = href ? eventoDoLink(href) : null;
        if (ev) {
          trackLanding(ev.nome, ev.params);
        }
      }}
      style={{
        background: 'rgb(var(--landing-bg-main))',
        minHeight: '100vh',
        fontFamily: "'Inter', sans-serif",
        color: 'rgb(var(--landing-text-main))',
        overflowX: 'clip',
        transition: 'background 0.3s ease, color 0.3s ease',
      }}
    >
      {settings.landing_show_ticker && tickerData.length > 0 && (
        <TickerSection tickerData={tickerData} />
      )}

      <a href="#conteudo" className="lp-skip-link">
        Pular para o conteúdo
      </a>

      <HeroSection
        scrolled={scrolled}
        theme={theme}
        setTheme={escolherTema}
        temDemonstrativo={temDemonstrativo}
      />

      <main id="conteudo" tabIndex={-1} style={{ outline: 'none' }}>
        <FeaturesSection />

        <style>{`
        .video-embed-container iframe {
          position: absolute;
          top: 0;
          left: 0;
          width: 100%;
          height: 100%;
          border: none;
        }
      `}</style>

        {settings.landing_show_mockup &&
          (!settings.landing_mockup_type || settings.landing_mockup_type === 'simulador') && (
            <InteractiveAppMockup
              activeTab={activeTab}
              setActiveTab={setActiveTab}
              weighing={weighing}
              weight={weight}
              handleWeigh={handleWeigh}
              fuelPct={fuelPct}
              purchaseStep={purchaseStep}
              setPurchaseStep={setPurchaseStep}
            />
          )}

        {settings.landing_show_mockup &&
          settings.landing_mockup_type === 'video' &&
          urlVideoSegura(settings.landing_mockup_video_embed) && (
            <section
              id="demo"
              style={{
                padding: '80px 40px',
                background: 'var(--landing-glass-01)',
                borderTop: '1px solid var(--landing-glass-05)',
              }}
            >
              <div style={{ maxWidth: 1020, margin: '0 auto', textAlign: 'center' }}>
                <div
                  style={{
                    fontSize: 11,
                    fontWeight: 800,
                    color: 'rgb(var(--landing-brand))',
                    letterSpacing: '0.1em',
                    marginBottom: 14,
                  }}
                >
                  DEMONSTRAÇÃO EM VÍDEO
                </div>
                <h2
                  style={{
                    fontSize: 'clamp(24px, 3.5vw, 38px)',
                    fontWeight: 900,
                    marginBottom: 30,
                    letterSpacing: '-0.02em',
                    color: 'rgb(var(--landing-text-main))',
                  }}
                >
                  Conheça o sistema em ação
                </h2>
                <div
                  className="glass-card"
                  style={{
                    padding: '16px',
                    borderRadius: '24px',
                    overflow: 'hidden',
                    background: 'var(--landing-glass-015)',
                    border: '1px solid var(--landing-glass-08)',
                    boxShadow: '0 20px 40px rgba(0, 0, 0, 0.3)',
                  }}
                >
                  <div
                    className="video-embed-container"
                    style={{
                      position: 'relative',
                      paddingBottom: '56.25%',
                      height: 0,
                      overflow: 'hidden',
                      borderRadius: '16px',
                    }}
                  >
                    <iframe
                      src={urlVideoSegura(settings.landing_mockup_video_embed) ?? undefined}
                      title="Demonstração em vídeo"
                      allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture"
                      allowFullScreen
                      loading="lazy"
                    />
                  </div>
                </div>
              </div>
            </section>
          )}

        {settings.landing_show_mockup &&
          settings.landing_mockup_type === 'imagem' &&
          settings.landing_mockup_image_url && (
            <section
              id="demo"
              style={{
                padding: '80px 40px',
                background: 'var(--landing-glass-01)',
                borderTop: '1px solid var(--landing-glass-05)',
              }}
            >
              <div style={{ maxWidth: 1020, margin: '0 auto', textAlign: 'center' }}>
                <div
                  style={{
                    fontSize: 11,
                    fontWeight: 800,
                    color: 'rgb(var(--landing-brand))',
                    letterSpacing: '0.1em',
                    marginBottom: 14,
                  }}
                >
                  PREVIEW DA PLATAFORMA
                </div>
                <h2
                  style={{
                    fontSize: 'clamp(24px, 3.5vw, 38px)',
                    fontWeight: 900,
                    marginBottom: 30,
                    letterSpacing: '-0.02em',
                    color: 'rgb(var(--landing-text-main))',
                  }}
                >
                  Interface moderna e intuitiva
                </h2>
                <div
                  className="glass-card"
                  style={{
                    padding: '12px',
                    borderRadius: '24px',
                    background: 'var(--landing-glass-015)',
                    border: '1px solid var(--landing-glass-08)',
                    boxShadow: '0 20px 40px rgba(0, 0, 0, 0.3)',
                    display: 'flex',
                    justifyContent: 'center',
                    alignItems: 'center',
                  }}
                >
                  <img
                    src={settings.landing_mockup_image_url ?? undefined}
                    alt="Captura de tela do sistema"
                    loading="lazy"
                    decoding="async"
                    style={{
                      width: '100%',
                      height: 'auto',
                      borderRadius: '16px',
                      border: '1px solid var(--landing-glass-06)',
                    }}
                  />
                </div>
              </div>
            </section>
          )}

        <WorkflowSection />

        <PricingSection plans={plans} activeCampaign={activeCampaign} loadingPlans={loadingPlans} />

        <FAQSection
          faqOpen={faqOpen}
          setFaqOpen={setFaqOpen}
          mostrarFaq={!!settings.landing_show_faq}
        />
      </main>

      <FooterSection />

      {/* Botão de Contato Rápido (Exibido apenas se o número for cadastrado no Admin) */}
      {/* escondido enquanto o aviso de cookies ocupa o mesmo canto */}
      {!mostrarAviso && <FloatingWhatsApp phoneNumber={settings.landing_whatsapp || ''} />}

      {mostrarAviso && <CookieConsent onChange={escolherCookies} />}
    </div>
  );
};
