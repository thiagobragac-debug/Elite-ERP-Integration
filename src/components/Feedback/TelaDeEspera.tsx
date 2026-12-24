import React from 'react';

/** Espera da abertura do sistema. */
export const TelaDeEspera: React.FC = () => {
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
