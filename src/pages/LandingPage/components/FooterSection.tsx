import React from 'react';
import { Link } from 'react-router-dom';
import { TauzeLogo } from './HeroSection';
import { ABRIR_COOKIES_EVENT, temRastreador } from '../../../lib/consent';
import { useSystemSettings } from '../../../contexts/SystemSettingsContext';

const InstagramIcon: React.FC<{ size?: number }> = ({ size = 24 }) => (
  <svg
    xmlns="http://www.w3.org/2000/svg"
    width={size}
    height={size}
    viewBox="0 0 24 24"
    fill="none"
    stroke="currentColor"
    strokeWidth="2"
    strokeLinecap="round"
    strokeLinejoin="round"
  >
    <rect width="20" height="20" x="2" y="2" rx="5" ry="5" />
    <path d="M16 11.37A4 4 0 1 1 12.63 8 4 4 0 0 1 16 11.37z" />
    <line x1="17.5" x2="17.51" y1="6.5" y2="6.5" />
  </svg>
);

const LinkedinIcon: React.FC<{ size?: number }> = ({ size = 24 }) => (
  <svg
    xmlns="http://www.w3.org/2000/svg"
    width={size}
    height={size}
    viewBox="0 0 24 24"
    fill="none"
    stroke="currentColor"
    strokeWidth="2"
    strokeLinecap="round"
    strokeLinejoin="round"
  >
    <path d="M16 8a6 6 0 0 1 6 6v7h-4v-7a2 2 0 0 0-2-2 2 2 0 0 0-2 2v7h-4v-7a6 6 0 0 1 6-6z" />
    <rect width="4" height="12" x="2" y="9" />
    <circle cx="4" cy="4" r="2" />
  </svg>
);

const YoutubeIcon: React.FC<{ size?: number }> = ({ size = 24 }) => (
  <svg
    xmlns="http://www.w3.org/2000/svg"
    width={size}
    height={size}
    viewBox="0 0 24 24"
    fill="none"
    stroke="currentColor"
    strokeWidth="2"
    strokeLinecap="round"
    strokeLinejoin="round"
  >
    <path d="M2.5 17a24.12 24.12 0 0 1 0-10 2 2 0 0 1 1.4-1.4 49.56 49.56 0 0 1 16.2 0A2 2 0 0 1 21.5 7a24.12 24.12 0 0 1 0 10 2 2 0 0 1-1.4 1.4 49.55 49.55 0 0 1-16.2 0A2 2 0 0 1 2.5 17" />
    <polygon points="10 15 15 12 10 9" />
  </svg>
);

export const FooterSection: React.FC = () => {
  const { settings } = useSystemSettings();

  return (
    <footer style={{ borderTop: '1px solid var(--landing-glass-06)', padding: '48px 40px' }}>
      <div
        style={{
          maxWidth: 1280,
          margin: '0 auto',
          display: 'flex',
          justifyContent: 'space-between',
          alignItems: 'center',
          flexWrap: 'wrap',
          gap: 24,
        }}
      >
        <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
          <div
            style={{
              width: 32,
              height: 32,
              background: 'rgba(var(--brand-rgb, 0,184,101), 0.12)',
              borderRadius: 8,
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
              border: '1px solid rgba(var(--brand-rgb, 0,184,101), 0.2)',
              overflow: 'hidden',
            }}
          >
            {settings.logo_base64 ? (
              <img
                src={settings.logo_base64}
                alt="Logo"
                style={{ width: '100%', height: '100%', objectFit: 'contain' }}
              />
            ) : (
              <TauzeLogo size={18} color="var(--brand)" />
            )}
          </div>
          <div>
            <div style={{ fontSize: 16, fontWeight: 900, color: 'rgb(var(--landing-text-main))' }}>
              {settings.system_name}
            </div>
            <div style={{ fontSize: 10, color: 'var(--landing-glass-60)', fontWeight: 600 }}>
              Sistemas de Gestão Rural
            </div>
          </div>
        </div>
        <div style={{ display: 'flex', gap: 28, flexWrap: 'wrap' }}>
          {['Bovinocultura', 'Frota', 'Finanças', 'Compras', 'Estoque', 'Vendas', 'Mercado'].map(
            (l) => (
              <a
                key={l}
                href="#modulos"
                style={{
                  fontSize: 13,
                  color: 'var(--landing-glass-60)',
                  fontWeight: 600,
                  textDecoration: 'none',
                  transition: 'color 0.2s',
                }}
                onMouseEnter={(e) =>
                  ((e.target as HTMLElement).style.color = 'rgb(var(--landing-text-main))')
                }
                onMouseLeave={(e) =>
                  ((e.target as HTMLElement).style.color = 'var(--landing-glass-60)')
                }
              >
                {l}
              </a>
            )
          )}
        </div>
        <div style={{ display: 'flex', alignItems: 'center', gap: '16px' }}>
          {settings.landing_social_instagram && (
            <a
              href={settings.landing_social_instagram}
              aria-label="Instagram (abre em nova aba)"
              target="_blank"
              rel="noopener noreferrer"
              style={{ color: 'var(--landing-glass-60)', transition: 'color 0.2s' }}
              onMouseEnter={(e) => (e.currentTarget.style.color = 'rgb(var(--landing-text-main))')}
              onMouseLeave={(e) => (e.currentTarget.style.color = 'var(--landing-glass-60)')}
            >
              <InstagramIcon size={18} />
            </a>
          )}
          {settings.landing_social_linkedin && (
            <a
              href={settings.landing_social_linkedin}
              aria-label="LinkedIn (abre em nova aba)"
              target="_blank"
              rel="noopener noreferrer"
              style={{ color: 'var(--landing-glass-60)', transition: 'color 0.2s' }}
              onMouseEnter={(e) => (e.currentTarget.style.color = 'rgb(var(--landing-text-main))')}
              onMouseLeave={(e) => (e.currentTarget.style.color = 'var(--landing-glass-60)')}
            >
              <LinkedinIcon size={18} />
            </a>
          )}
          {settings.landing_social_youtube && (
            <a
              href={settings.landing_social_youtube}
              aria-label="YouTube (abre em nova aba)"
              target="_blank"
              rel="noopener noreferrer"
              style={{ color: 'var(--landing-glass-60)', transition: 'color 0.2s' }}
              onMouseEnter={(e) => (e.currentTarget.style.color = 'rgb(var(--landing-text-main))')}
              onMouseLeave={(e) => (e.currentTarget.style.color = 'var(--landing-glass-60)')}
            >
              <YoutubeIcon size={18} />
            </a>
          )}
          <Link
            to="/termos"
            style={{ fontSize: 12, color: 'var(--landing-glass-60)', textDecoration: 'none' }}
          >
            Termos de Uso
          </Link>
          <Link
            to="/privacidade"
            style={{ fontSize: 12, color: 'var(--landing-glass-60)', textDecoration: 'none' }}
          >
            Privacidade
          </Link>
          {temRastreador(settings) && (
            <button
              type="button"
              onClick={() => window.dispatchEvent(new Event(ABRIR_COOKIES_EVENT))}
              style={{
                fontSize: 12,
                color: 'var(--landing-glass-60)',
                background: 'none',
                border: 'none',
                padding: 0,
                cursor: 'pointer',
              }}
            >
              Preferências de cookies
            </button>
          )}
          {settings.landing_contact_email && (
            <a
              href={`mailto:${settings.landing_contact_email}`}
              style={{ fontSize: 12, color: 'var(--landing-glass-60)', textDecoration: 'none' }}
            >
              {settings.landing_contact_email}
            </a>
          )}
          <span style={{ fontSize: 12, color: 'var(--landing-glass-60)', marginLeft: '8px' }}>
            © {new Date().getFullYear()} {settings.system_name} · Todos os direitos reservados
          </span>
        </div>
      </div>
    </footer>
  );
};
