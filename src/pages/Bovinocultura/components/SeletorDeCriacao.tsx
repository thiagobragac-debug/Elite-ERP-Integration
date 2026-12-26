import React from 'react';
import { nomeDaEspecie } from '../../../constants/telasPorEspecie';
import { useCriacao } from '../../../hooks/useCriacao';

/** Barra com as criações da fazenda, logo abaixo do título. Com uma criação só, não aparece. */
export const SeletorDeCriacao: React.FC = () => {
  const { especies, escolhida, escolher } = useCriacao();
  if (especies.length < 2) {
    return null;
  }
  return (
    <div className="tauze-controls-row">
      <div className="tauze-tab-group" role="group" aria-label="Criação">
        {especies.map((id) => (
          <button
            key={id}
            type="button"
            className={`tauze-tab-item ${id === escolhida ? 'active' : ''}`}
            aria-pressed={id === escolhida}
            onClick={() => escolher(id)}
          >
            {nomeDaEspecie(id)}
          </button>
        ))}
      </div>
    </div>
  );
};
