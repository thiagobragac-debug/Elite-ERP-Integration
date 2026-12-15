import React from 'react';
import { Calendar } from 'lucide-react';
import { useCepea } from '../../contexts/CepeaContext';
import './CepeaBadge.css';

/**
 * Badge do header que exibe a cotação ao vivo do Boi Gordo (CEPEA).
 * A captura e persistência no banco são feitas pelo CepeaProvider (App.tsx).
 */
export const CepeaBadge: React.FC = () => {
  const { live, loading } = useCepea();

  // Cotação defasada: o badge não pode parecer "de hoje" quando a última do banco é antiga.
  const diasDefasada = (() => {
    if (!live?.isoDate) {
      return null;
    }
    const d = new Date(`${live.isoDate}T00:00:00`);
    if (Number.isNaN(d.getTime())) {
      return null;
    }
    const hoje = new Date();
    hoje.setHours(0, 0, 0, 0);
    return Math.round((hoje.getTime() - d.getTime()) / 86400000);
  })();
  const defasada = diasDefasada !== null && diasDefasada > 7;

  return (
    <div
      className="cepea-badge"
      title={
        defasada
          ? `Última cotação disponível, de ${diasDefasada} dias atrás · CEPEA/ESALQ. Pode não refletir o mercado de hoje.`
          : live?.doCliente
            ? 'Último preço do boi gordo lançado pela sua equipe'
            : 'Última cotação Boi Gordo · CEPEA/ESALQ'
      }
    >
      <div className="cepea-badge-icon">@</div>

      <div className="cepea-badge-content">
        <span className="cepea-badge-label">
          {live?.doCliente ? 'BOI GORDO · SEU PREÇO' : 'BOI GORDO · CEPEA'}
        </span>

        {loading ? (
          <span className="cepea-badge-value loading">
            <span className="cepea-dot" />
            <span className="cepea-dot" />
            <span className="cepea-dot" />
          </span>
        ) : live ? (
          <>
            <span className="cepea-badge-value">R$ {live.valor}</span>
            {live.data && (
              <span className="cepea-badge-date">
                <Calendar size={9} />
                {live.data}
                {defasada && (
                  <span style={{ color: '#f59e0b', fontWeight: 700, marginLeft: 4 }}>
                    · há {diasDefasada} d
                  </span>
                )}
              </span>
            )}
          </>
        ) : (
          <a
            href="https://www.cepea.esalq.usp.br/br/indicador/boi-gordo.aspx"
            target="_blank"
            rel="noopener noreferrer"
            className="cepea-badge-link"
          >
            Ver CEPEA ↗
          </a>
        )}
      </div>
    </div>
  );
};
