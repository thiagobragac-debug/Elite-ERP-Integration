import React from 'react';
import { NOME_DO_USO, type UsoDoCavalo } from '../../utils/haras';

export type FiltroDeUso = UsoDoCavalo | 'todos';

interface AbasLidaCriacaoProps {
  valor: FiltroDeUso;
  aoMudar: (uso: FiltroDeUso) => void;
}

/** Fica no lugar da barra de criações do Rebanho, logo abaixo do título. */
export const AbasLidaCriacao: React.FC<AbasLidaCriacaoProps> = ({ valor, aoMudar }) => (
  <div className="tauze-controls-row">
    <div className="tauze-tab-group" role="group" aria-label="Onde o cavalo fica">
      {(['todos', 'criacao', 'lida'] as const).map((u) => (
        <button
          key={u}
          type="button"
          className={`tauze-tab-item ${valor === u ? 'active' : ''}`}
          aria-pressed={valor === u}
          onClick={() => aoMudar(u)}
        >
          {u === 'todos' ? 'Todos os cavalos' : NOME_DO_USO[u]}
        </button>
      ))}
    </div>
  </div>
);
