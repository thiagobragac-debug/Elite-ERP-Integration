import React from 'react';
import { Link } from 'react-router-dom';
import { TERMS_VERSION } from '../../lib/legal';

/** Moldura simples das páginas públicas de Termos e Privacidade. */
export const LegalLayout: React.FC<{ titulo: string; children: React.ReactNode }> = ({
  titulo,
  children,
}) => (
  <div style={{ minHeight: '100vh', background: '#f8fafc', color: '#0f172a' }}>
    <main style={{ maxWidth: 820, margin: '0 auto', padding: '40px 20px 80px', lineHeight: 1.65 }}>
      <nav style={{ marginBottom: 24, fontSize: 14, display: 'flex', gap: 16 }}>
        <Link to="/login">← Voltar</Link>
        <Link to="/termos">Termos de Uso</Link>
        <Link to="/privacidade">Política de Privacidade</Link>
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

export const Secao: React.FC<{ titulo: string; children: React.ReactNode }> = ({
  titulo,
  children,
}) => (
  <section style={{ marginBottom: 26 }}>
    <h2 style={{ fontSize: 18, marginBottom: 6 }}>{titulo}</h2>
    {children}
  </section>
);
