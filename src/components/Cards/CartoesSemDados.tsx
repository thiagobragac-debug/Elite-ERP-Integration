import React from 'react';
import { KPISkeleton } from '../Feedback/Skeleton';
import { TauzeStatCard } from './TauzeStatCard';
import { cartaoSemDados } from './cartaoSemDados';

interface Props {
  /** Os 4 rótulos da tela, na mesma ordem dos cartões com número. */
  rotulos: [string, string, string, string];
  carregando?: boolean;
  falhou?: boolean;
}

/** A linha dos 4 cartões enquanto a tela não tem números: carregando, sem dados ou com falha. */
export const CartoesSemDados: React.FC<Props> = ({ rotulos, carregando, falhou }) => (
  <div className="next-gen-kpi-grid" aria-busy={carregando}>
    {rotulos.map((label) =>
      carregando ? (
        <KPISkeleton key={label} />
      ) : (
        <TauzeStatCard key={label} {...cartaoSemDados({ label }, falhou)} />
      )
    )}
  </div>
);
