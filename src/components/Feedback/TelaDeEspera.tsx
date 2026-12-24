import React from 'react';
import { paginaGravada } from '../../lib/visitante';

/**
 * Espera da abertura. Para o visitante em "/", mantém a página que o build gravou no HTML:
 * em celular lento ela não some nem pisca enquanto o sistema carrega. Nos outros casos, um aviso simples.
 */
export const TelaDeEspera: React.FC = () => {
  const html = paginaGravada();
  if (html) {
    return <div dangerouslySetInnerHTML={{ __html: html }} />;
  }
  return (
    <div
      role="status"
      style={{
        display: 'flex',
        minHeight: '100vh',
        alignItems: 'center',
        justifyContent: 'center',
        gap: 12,
        background: '#030711',
        color: '#b6c0cf',
        fontSize: 16,
      }}
    >
      <span
        aria-hidden="true"
        style={{
          width: 22,
          height: 22,
          border: '3px solid #243044',
          borderTopColor: '#00b865',
          borderRadius: '50%',
          animation: 'espera-gira 1s linear infinite',
        }}
      />
      Carregando
      <style>{`@keyframes espera-gira { to { transform: rotate(360deg); } }`}</style>
    </div>
  );
};
