import React, { useState } from 'react';
import { Link } from 'react-router-dom';
import { useSystemSettings } from '../../../contexts/SystemSettingsContext';
import { CTA_TESTE, textoCtaHeroi } from '../cta';
import type { TemaLanding } from '../../../lib/temaLanding';
import { Icone } from './icones';
import { CelularPesagem, PainelDemo } from './PainelDemo';

// ─── TAUZE SVG LOGO ──────────────────────────────────────────────────────────
export const TauzeLogo: React.FC<{ size?: number; color?: string }> = ({
  size = 32,
  color = 'rgb(var(--landing-brand))',
}) => {
  const { settings } = useSystemSettings();

  if (settings.logo_base64) {
    return (
      <img
        src={settings.logo_base64}
        alt="Logo do Sistema"
        style={{ width: size, height: size, objectFit: 'contain' }}
      />
    );
  }

  return (
    <svg
      viewBox="0 0 100 100"
      width={size}
      height={size}
      style={{ display: 'inline-block', flexShrink: 0 }}
    >
      <path
        d="M 46,75 C 46,63 45,42 42,34 C 38,24 28,18 12,21 C 6,22 2,25 0,27 C 4,21 12,13 26,13 C 40,13 46,24 46,41 L 46,75 Z"
        fill={color}
      />
      <path
        d="M 54,75 C 54,63 55,42 58,34 C 62,24 72,18 88,21 C 94,22 98,25 100,27 C 96,21 88,13 74,13 C 60,13 54,24 54,41 L 54,75 Z"
        fill={color}
      />
    </svg>
  );
};

interface HeroSectionProps {
  scrolled: boolean;
  theme: TemaLanding;
  setTheme: (t: TemaLanding) => void;
  temDemonstrativo: boolean;
}

/** O título vem do admin; as últimas palavras ganham o grifo. */
const partirTitulo = (titulo: string): [string, string] => {
  const palavras = titulo.trim().split(/\s+/);
  if (palavras.length < 3) {
    return ['', titulo];
  }
  const destaque = Math.max(1, Math.round(palavras.length / 2.5));
  return [palavras.slice(0, -destaque).join(' '), palavras.slice(-destaque).join(' ')];
};

export const HeroSection: React.FC<HeroSectionProps> = ({
  scrolled,
  theme,
  setTheme,
  temDemonstrativo,
}) => {
  const { settings } = useSystemSettings();
  const [menuAberto, setMenuAberto] = useState(false);
  const [inicio, destaque] = partirTitulo(settings.landing_hero_title || '');

  const links: [string, string][] = [
    ['Módulos', '#modulos'],
    ...(temDemonstrativo ? ([['Demonstrativo', '#demo']] as [string, string][]) : []),
    ['Como funciona', '#fluxo'],
    ['Planos', '#planos'],
    // sem a seção FAQ na página, o link ficaria morto
    ...(settings.landing_show_faq ? ([['FAQ', '#faq']] as [string, string][]) : []),
  ];

  return (
    <>
      <div className={`v2-nav-fixa${scrolled ? ' rolou' : ''}`}>
        <nav className="v2-nav" aria-label="Principal">
          <a href="#topo" className="v2-marca">
            <TauzeLogo size={26} />
            <strong>{settings.system_name}</strong>
          </a>

          <div className={`v2-nav-links${menuAberto ? ' aberto' : ''}`}>
            {links.map(([rotulo, href]) => (
              <a key={href} href={href} className="nav-link" onClick={() => setMenuAberto(false)}>
                {rotulo}
              </a>
            ))}
            <Link to="/login" className="nav-link v2-so-celular">
              Entrar
            </Link>
          </div>

          <div className="v2-nav-acoes">
            <button
              type="button"
              className="v2-icone-botao"
              onClick={() => setTheme(theme === 'dark' ? 'light' : 'dark')}
              title="Alternar tema"
              aria-label={theme === 'dark' ? 'Mudar para o tema claro' : 'Mudar para o tema escuro'}
            >
              <Icone nome={theme === 'dark' ? 'sol' : 'lua'} tamanho={19} />
            </button>
            <Link to="/login" className="nav-link v2-entrar">
              Entrar
            </Link>
            <Link to="/cadastro" className="btn-primary v2-nav-cta">
              {CTA_TESTE}
            </Link>
            <button
              type="button"
              className="v2-icone-botao v2-burger"
              aria-label={menuAberto ? 'Fechar menu' : 'Abrir menu'}
              aria-expanded={menuAberto}
              onClick={() => setMenuAberto((v) => !v)}
            >
              <Icone nome={menuAberto ? 'errado' : 'menu'} tamanho={20} />
            </button>
          </div>
        </nav>
      </div>

      <header id="topo" className="v2-hero">
        <div className="v2-hero-texto">
          <div>
            <p className="v2-sobretitulo">ERP rural nativo do campo</p>
            <h1>
              {inicio} <span className="v2-grifo">{destaque}</span>
            </h1>
          </div>
          <div className="v2-hero-lado">
            <p className="v2-hero-sub">{settings.landing_hero_subtitle}</p>
            <div className="v2-hero-botoes">
              <Link to="/cadastro" className="btn-primary v2-cta-grande">
                {textoCtaHeroi(settings.landing_hero_cta)}
              </Link>
              <a href={temDemonstrativo ? '#demo' : '#modulos'} className="v2-link-seta">
                Ver o sistema por dentro
                <Icone nome="seta" tamanho={17} espessura={2.2} />
              </a>
            </div>
            <p className="v2-garantias">
              Sem fidelidade · Suporte em PT-BR · Pesagem e manejo sem sinal · Sem cartão de crédito
            </p>
          </div>
        </div>

        <div className="v2-vitrine">
          <PainelDemo />
          <div className="v2-vitrine-celular">
            <CelularPesagem compacto />
          </div>
        </div>
      </header>
    </>
  );
};
