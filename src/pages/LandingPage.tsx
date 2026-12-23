import React, { useEffect, useState } from 'react';
import { useLandingPageData } from './LandingPage/hooks/useLandingPageData';
import { TickerSection } from './LandingPage/components/TickerSection';
import { HeroSection } from './LandingPage/components/HeroSection';
import { InteractiveAppMockup } from './LandingPage/components/InteractiveAppMockup';
import { PricingSection } from './LandingPage/components/PricingSection';
import { FAQSection } from './LandingPage/components/FAQSection';
import { FooterSection } from './LandingPage/components/FooterSection';
import { FloatingWhatsApp } from './LandingPage/components/FloatingWhatsApp';
import { Icone } from './LandingPage/components/icones';
import {
  AntesDepois,
  DemoMidia,
  FaixaNumeros,
  Fluxo,
  Modulos,
  PorQue,
  urlVideoSegura,
  useModulos,
} from './LandingPage/components/Secoes';
import { trackLanding, eventoDoLink } from '../lib/landingTrack';
import { CookieConsent } from './LandingPage/components/CookieConsent';
import { ligarRastreadores, rastreadoresLigados } from './LandingPage/rastreadores';
import {
  ABRIR_COOKIES_EVENT,
  lerConsentimento,
  temRastreador,
  type ConsentValue,
} from '../lib/consent';
import { useTemaPublico } from './LandingPage/hooks/useTemaPublico';
import { useSystemSettings } from '../contexts/SystemSettingsContext';
import './LandingPage/LandingPage.css';
import './LandingPage/LandingVisual.css';

// abas do demonstrativo: bovinocultura, frota, finanças e compras
const ICONES_DEMO = ['boi', 'trator', 'financeiro', 'caixa'].map((nome) => (
  <Icone key={nome} nome={nome} tamanho={22} />
));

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
    if (v !== 'all' && rastreadoresLigados()) {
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
  const modulos = useModulos();

  const [theme, escolherTema] = useTemaPublico();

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
  }, [settings.landing_seo_description, settings.landing_seo_keywords]);

  // Medição e chat só depois do aceite explícito (LGPD).
  const { landing_analytics_id, landing_pixel_id, landing_chat_script } = settings;
  useEffect(() => {
    if (consent === 'all') {
      ligarRastreadores({ landing_analytics_id, landing_pixel_id, landing_chat_script });
    }
  }, [consent, landing_analytics_id, landing_pixel_id, landing_chat_script]);

  // Medição e chat ficam só no site: ao sair para o login ou para o sistema com algo já carregado,
  // a página de destino é recarregada, porque script injetado não sai da memória de outro jeito.
  useEffect(() => {
    const origem = window.location.pathname;
    return () => {
      if (window.location.pathname !== origem && rastreadoresLigados()) {
        window.location.reload();
      }
    };
  }, []);

  // o link "Demonstrativo" só existe se alguma das três variações for renderizada
  const tipo = settings.landing_mockup_type;
  const video = tipo === 'video' ? urlVideoSegura(settings.landing_mockup_video_embed) : null;
  const imagem = tipo === 'imagem' ? settings.landing_mockup_image_url : null;
  const simulador = !tipo || tipo === 'simulador';
  const temDemonstrativo = !!settings.landing_show_mockup && (simulador || !!video || !!imagem);

  return (
    <div
      data-theme={theme}
      className="lpv2"
      onClick={(e) => {
        const link = (e.target as HTMLElement).closest('a');
        const href = link?.getAttribute('href');
        const ev = href ? eventoDoLink(href) : null;
        if (ev) {
          trackLanding(ev.nome, ev.params);
        }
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
        <FaixaNumeros modulos={modulos.length} />

        <Modulos />

        {temDemonstrativo && simulador && (
          <InteractiveAppMockup
            activeTab={activeTab}
            setActiveTab={setActiveTab}
            weighing={weighing}
            weight={weight}
            handleWeigh={handleWeigh}
            fuelPct={fuelPct}
            purchaseStep={purchaseStep}
            setPurchaseStep={setPurchaseStep}
            iconesAbas={ICONES_DEMO}
          />
        )}
        {temDemonstrativo && !simulador && <DemoMidia video={video} imagem={imagem} />}

        <AntesDepois />

        <Fluxo />

        <PorQue />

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

      {mostrarAviso && (
        <CookieConsent onChange={escolherCookies} temChat={!!settings.landing_chat_script} />
      )}
    </div>
  );
};
