import React, { useEffect, useRef } from 'react';
import { Link } from 'react-router-dom';
import { gravarConsentimento, type ConsentValue } from '../../../lib/consent';

interface CookieConsentProps {
  onChange: (value: ConsentValue) => void;
  /** Há chat de atendimento configurado no site? Ele também depende do aceite. */
  temChat?: boolean;
}

/** Aviso de cookies: analytics, pixel e chat só são carregados depois do "Aceitar" (LGPD). */
export const CookieConsent: React.FC<CookieConsentProps> = ({ onChange, temChat }) => {
  const caixa = useRef<HTMLDivElement>(null);
  // leitor de tela e teclado começam no aviso, sem rolar a página
  useEffect(() => caixa.current?.focus({ preventScroll: true }), []);

  const escolher = (v: 'all' | 'essential') => {
    gravarConsentimento(v);
    onChange(v);
  };

  return (
    <div
      ref={caixa}
      tabIndex={-1}
      role="dialog"
      aria-label="Aviso de cookies"
      style={{
        position: 'fixed',
        left: 16,
        right: 16,
        bottom: 16,
        zIndex: 9999,
        maxWidth: 720,
        margin: '0 auto',
        padding: '16px 20px',
        borderRadius: 16,
        background: 'rgba(8,13,20,0.96)',
        border: '1px solid rgba(255,255,255,0.12)',
        color: '#e2e8f0',
        fontSize: 13,
        lineHeight: 1.5,
        display: 'flex',
        flexWrap: 'wrap',
        gap: 12,
        alignItems: 'center',
        justifyContent: 'space-between',
        boxShadow: '0 20px 50px rgba(0,0,0,0.5)',
      }}
    >
      <span style={{ flex: '1 1 320px' }}>
        {temChat
          ? 'Usamos cookies de medição para entender como o site é usado e um chat de atendimento de terceiros. Se recusar, o site funciona igual, só o chat não aparece.'
          : 'Usamos cookies de medição para entender como o site é usado. Você pode recusar sem perder nenhuma função.'}{' '}
        Veja a{' '}
        <Link to="/privacidade" style={{ color: '#34d399', textDecoration: 'underline' }}>
          Política de Privacidade
        </Link>
        .
      </span>
      <span style={{ display: 'flex', gap: 8 }}>
        <button
          type="button"
          onClick={() => escolher('essential')}
          style={{
            padding: '9px 16px',
            borderRadius: 10,
            border: '1px solid rgba(255,255,255,0.2)',
            background: 'transparent',
            color: '#e2e8f0',
            fontWeight: 700,
            cursor: 'pointer',
          }}
        >
          Só essenciais
        </button>
        <button
          type="button"
          onClick={() => escolher('all')}
          style={{
            padding: '9px 16px',
            borderRadius: 10,
            border: 'none',
            background: '#10b981',
            color: '#04130d',
            fontWeight: 800,
            cursor: 'pointer',
          }}
        >
          Aceitar
        </button>
      </span>
    </div>
  );
};
