import React, { useEffect, useRef, useState } from 'react';
import { Link } from 'react-router-dom';
import { useLimiteAnimais } from '../../../hooks/useLimiteAnimais';

/** Uso do plano ao lado do título "Animais", na criação que a tela mostra. Só de 90% em diante; o clique explica. */
export const SeloDoLimite: React.FC<{ criacao?: string }> = ({ criacao = 'bovinos' }) => {
  const limite = useLimiteAnimais().find((l) => l.criacao === criacao);
  const [aberto, setAberto] = useState(false);
  const caixa = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!aberto) {
      return;
    }
    const fechar = (e: Event) => {
      const tecla = e instanceof KeyboardEvent;
      if (tecla ? e.key === 'Escape' : !caixa.current?.contains(e.target as Node)) {
        setAberto(false);
      }
    };
    document.addEventListener('mousedown', fechar);
    document.addEventListener('keydown', fechar);
    return () => {
      document.removeEventListener('mousedown', fechar);
      document.removeEventListener('keydown', fechar);
    };
  }, [aberto]);

  if (!limite) {
    return null;
  }
  const atual = limite.atual.toLocaleString('pt-BR');
  // sem limite quando a criação está fora do plano: "3/0" não diz nada
  const uso = limite.limite > 0 ? `${atual}/${limite.limite.toLocaleString('pt-BR')}` : atual;
  return (
    <div ref={caixa} className="selo-do-limite">
      <button
        type="button"
        className={`status-pill ${limite.situacao === 'bloqueado' ? 'danger' : 'pending'}`}
        style={{ border: 'none', cursor: 'pointer', textTransform: 'none' }}
        aria-expanded={aberto}
        aria-label={`Uso do plano: ${uso} animais`}
        onClick={() => setAberto((v) => !v)}
      >
        {uso}
      </button>
      {aberto && (
        <div className="selo-explica" role="status">
          <strong>{limite.titulo}</strong>
          <p>{limite.texto}</p>
          <Link to="/admin/assinatura">Ver planos</Link>
        </div>
      )}
    </div>
  );
};
