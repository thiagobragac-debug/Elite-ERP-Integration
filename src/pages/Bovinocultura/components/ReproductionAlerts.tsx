import React from 'react';
import { AlertTriangle } from 'lucide-react';
import type { AlertaRepro, TipoAlertaRepro } from '../../../utils/reproducao';

const ROTULOS: Record<TipoAlertaRepro, { titulo: string; detalhe: (dias: number) => string }> = {
  PARTO_ATRASADO: {
    titulo: 'Parto atrasado',
    detalhe: (d) => `previsão vencida há ${d} dia(s)`,
  },
  PARTO_PROXIMO: {
    titulo: 'Parto próximo',
    detalhe: (d) => (d === 0 ? 'previsto para hoje' : `previsto em ${d} dia(s)`),
  },
  DIAGNOSTICO_PENDENTE: {
    titulo: 'Diagnóstico pendente',
    detalhe: (d) => `coberta há ${d} dias, sem toque`,
  },
  RETOQUE: {
    titulo: 'Repetir o toque',
    detalhe: (d) => (d === 0 ? 'duvidosa hoje' : `duvidosa há ${d} dia(s)`),
  },
  SEM_RECOBERTURA: {
    titulo: 'Sem nova cobertura',
    detalhe: (d) => `há ${d} dias sem cobertura`,
  },
};

const ORDEM: TipoAlertaRepro[] = [
  'PARTO_ATRASADO',
  'PARTO_PROXIMO',
  'DIAGNOSTICO_PENDENTE',
  'RETOQUE',
  'SEM_RECOBERTURA',
];

/**
 * Pendências de manejo da matriz (calculadas no servidor sobre o histórico completo do
 * rebanho ativo): parto atrasado/próximo, cobertura sem diagnóstico e vaca parada.
 */
export const ReproductionAlerts: React.FC<{ alertas?: AlertaRepro[] }> = ({ alertas }) => {
  const grupos = React.useMemo(
    () =>
      ORDEM.map((tipo) => ({
        tipo,
        itens: (alertas || []).filter((a) => a.tipo === tipo).sort((a, b) => b.dias - a.dias),
      })).filter((g) => g.itens.length > 0),
    [alertas]
  );

  if (grupos.length === 0) {
    return null;
  }

  return (
    <section
      aria-label="Pendências de manejo reprodutivo"
      style={{
        margin: '0 0 16px',
        padding: '12px 16px',
        borderRadius: 12,
        border: '1px solid hsl(var(--border))',
        background: 'hsl(var(--bg-card))',
        display: 'flex',
        flexWrap: 'wrap',
        gap: 16,
      }}
    >
      {grupos.map((g) => (
        <div key={g.tipo} style={{ minWidth: 200, flex: '1 1 220px' }}>
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: 6,
              fontSize: 11,
              fontWeight: 800,
              letterSpacing: '0.04em',
              textTransform: 'uppercase',
              color: g.tipo === 'PARTO_ATRASADO' ? '#dc2626' : '#d97706',
              marginBottom: 6,
            }}
          >
            <AlertTriangle size={12} aria-hidden="true" />
            {ROTULOS[g.tipo].titulo} ({g.itens.length})
          </div>
          <ul style={{ listStyle: 'none', margin: 0, padding: 0, display: 'grid', gap: 2 }}>
            {g.itens.slice(0, 4).map((i) => (
              <li
                key={`${g.tipo}-${i.animal_id}`}
                style={{ fontSize: 12, color: 'hsl(var(--text-main))' }}
              >
                <strong>#{i.brinco}</strong>{' '}
                <span style={{ color: 'hsl(var(--text-muted))' }}>
                  · {ROTULOS[g.tipo].detalhe(i.dias)}
                </span>
              </li>
            ))}
            {g.itens.length > 4 && (
              <li style={{ fontSize: 11, color: 'hsl(var(--text-muted))' }}>
                +{g.itens.length - 4} outra(s)
              </li>
            )}
          </ul>
        </div>
      ))}
    </section>
  );
};
