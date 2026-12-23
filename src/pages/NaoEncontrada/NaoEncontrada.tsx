import React from 'react';
import { Link, useLocation } from 'react-router-dom';

/** Endereço que não existe: avisa em vez de mandar para o início sem explicar. */
export const NaoEncontrada: React.FC = () => {
  const { pathname } = useLocation();
  return (
    <main style={{ padding: 48, textAlign: 'center' }}>
      <h1 style={{ fontSize: 28, fontWeight: 800 }}>Página não encontrada</h1>
      <p>
        O endereço <code>{pathname}</code> não existe.
      </p>
      <Link to="/" style={{ fontWeight: 700 }}>
        Voltar para o início
      </Link>
    </main>
  );
};
