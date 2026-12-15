import React from 'react';
import { useFonteMercado } from '../../../hooks/useMercado';
import { dataBR } from '../../../lib/marketIndicators';

/** "Fonte: CEPEA/ESALQ-USP. Indicador de dd/mm/aaaa." em todas as telas do Mercado (D-03). */
export const FonteRodape: React.FC<{ data?: string | null; doCliente?: boolean }> = ({
  data,
  doCliente,
}) => {
  const { coletaAtiva, rotulo } = useFonteMercado();
  const proprio = doCliente || !coletaAtiva;
  return (
    <p style={{ margin: '24px 0 0', fontSize: '0.78rem', color: 'hsl(var(--text-muted))' }}>
      Fonte: {proprio ? 'preços lançados pela sua equipe' : rotulo}.
      {data ? ` ${proprio ? 'Preço' : 'Indicador'} de ${dataBR(data)}.` : ''}
    </p>
  );
};
