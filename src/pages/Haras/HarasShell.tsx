import React, { useMemo } from 'react';
import { CriacaoDaRotaContext } from '../../lib/criacaoDaRota';
import { BovinoculturaShell } from '../Bovinocultura/components/BovinoculturaShell';

/** Casca das rotas do Haras: as telas de animais abrem sempre nos cavalos. */
export const HarasShell: React.FC = () => {
  const criacao = useMemo(() => ({ fixa: 'equino' }), []);
  return (
    <CriacaoDaRotaContext.Provider value={criacao}>
      <BovinoculturaShell />
    </CriacaoDaRotaContext.Provider>
  );
};
