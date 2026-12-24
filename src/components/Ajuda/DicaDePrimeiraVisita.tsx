import React, { useState } from 'react';
import { Lightbulb } from 'lucide-react';

const chave = (tela: string) => `tauze_dica_vista_${tela}`;

const jaVista = (tela: string): boolean => {
  try {
    return localStorage.getItem(chave(tela)) !== null;
  } catch {
    // sem armazenamento a dica voltaria a cada visita: melhor não mostrar
    return true;
  }
};

/** Dica curta na primeira vez que a pessoa abre a tela neste aparelho (UX-09); fechada, não volta. */
export const DicaDePrimeiraVisita: React.FC<{ tela: string; children: React.ReactNode }> = ({
  tela,
  children,
}) => {
  const [vista, setVista] = useState(() => jaVista(tela));
  if (vista) {
    return null;
  }
  const fechar = () => {
    try {
      localStorage.setItem(chave(tela), '1');
    } catch {
      // só não lembra
    }
    setVista(true);
  };
  return (
    <aside className="dica-primeira-visita" aria-label="Dica desta tela">
      <Lightbulb size={18} aria-hidden="true" />
      <p>{children}</p>
      <div>
        <button
          type="button"
          className="secondary-btn"
          onClick={() => {
            fechar();
            window.dispatchEvent(new CustomEvent('abrir-ajuda'));
          }}
        >
          Ver passo a passo
        </button>
        <button type="button" className="secondary-btn" onClick={fechar}>
          Entendi
        </button>
      </div>
    </aside>
  );
};
