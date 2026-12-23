import React from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { TERMS_VERSION } from '../../lib/legal';
import { temaInicial } from '../../lib/temaLanding';

/** Moldura simples das páginas públicas de Termos e Privacidade. */
export const LegalLayout: React.FC<{ titulo: string; children: React.ReactNode }> = ({
  titulo,
  children,
}) => {
  // mesmo tema da landing (escolha do visitante ou do sistema) - LAN-25
  const escuro = temaInicial() === 'dark';
  const navigate = useNavigate();
  return (
    <div
      style={{
        minHeight: '100vh',
        background: escuro ? '#0b1220' : '#f8fafc',
        color: escuro ? '#e2e8f0' : '#0f172a',
        colorScheme: escuro ? 'dark' : 'light',
      }}
    >
      <main
        style={{ maxWidth: 820, margin: '0 auto', padding: '40px 20px 80px', lineHeight: 1.65 }}
      >
        <nav style={{ marginBottom: 24, fontSize: 14, display: 'flex', gap: 16 }}>
          <Link
            to="/"
            style={{ color: 'inherit' }}
            onClick={(e) => {
              // idx 0 = primeira página desta aba: não há para onde voltar, segue para o início do site
              if ((window.history.state?.idx ?? 0) > 0) {
                e.preventDefault();
                navigate(-1);
              }
            }}
          >
            ← Voltar
          </Link>
          <Link to="/termos" replace style={{ color: 'inherit' }}>
            Termos de Uso
          </Link>
          <Link to="/privacidade" replace style={{ color: 'inherit' }}>
            Política de Privacidade
          </Link>
        </nav>
        <h1 style={{ fontSize: 28, marginBottom: 4 }}>{titulo}</h1>
        <p style={{ fontSize: 13, opacity: 0.7, marginTop: 0 }}>Versão {TERMS_VERSION}</p>
        <div
          role="note"
          style={{
            background: '#fef3c7',
            border: '1px solid #f59e0b',
            color: '#78350f',
            padding: '10px 14px',
            borderRadius: 8,
            fontSize: 13,
            margin: '16px 0 28px',
          }}
        >
          Minuta em revisão jurídica. O texto descreve o funcionamento real do sistema, mas ainda
          precisa ser validado por advogado antes de valer como contrato.
        </div>
        {children}
      </main>
    </div>
  );
};

export const Secao: React.FC<{ titulo: string; children: React.ReactNode }> = ({
  titulo,
  children,
}) => (
  <section style={{ marginBottom: 26 }}>
    <h2 style={{ fontSize: 18, marginBottom: 6 }}>{titulo}</h2>
    {children}
  </section>
);
