import { concordar, quantos } from '../../../lib/concordar';
import React from 'react';
import { AlertTriangle, Download, ListChecks } from 'lucide-react';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { exportToCSV } from '../../../utils/export';
import type { AlertaRepro, TipoAlertaRepro } from '../../../utils/reproducao';

const ROTULOS: Record<TipoAlertaRepro, { titulo: string; detalhe: (dias: number) => string }> = {
  PARTO_ATRASADO: {
    titulo: 'Parto atrasado',
    detalhe: (d) => concordar(`previsão vencida há ${d} dia(s)`),
  },
  PARTO_PROXIMO: {
    titulo: 'Parto próximo',
    detalhe: (d) => (d === 0 ? 'previsto para hoje' : concordar(`previsto em ${d} dia(s)`)),
  },
  DIAGNOSTICO_PENDENTE: {
    titulo: 'Diagnóstico pendente',
    detalhe: (d) =>
      d > 120
        ? `CRÍTICO: diagnóstico atrasado há ${quantos(d, 'dia', 'dias')}`
        : `coberta há ${quantos(d, 'dia', 'dias')}, sem toque`,
  },
  RETOQUE: {
    titulo: 'Repetir o toque',
    detalhe: (d) => (d === 0 ? 'duvidosa hoje' : concordar(`duvidosa há ${d} dia(s)`)),
  },
  SEM_RECOBERTURA: {
    titulo: 'Sem nova cobertura',
    detalhe: (d) => `há ${quantos(d, 'dia', 'dias')} sem cobertura`,
  },
};

const ORDEM: TipoAlertaRepro[] = [
  'PARTO_ATRASADO',
  'PARTO_PROXIMO',
  'DIAGNOSTICO_PENDENTE',
  'RETOQUE',
  'SEM_RECOBERTURA',
];

/** Manejo que resolve cada grupo (abre o lançamento em lote já com as matrizes do grupo). */
export const EVENTO_DO_ALERTA: Record<TipoAlertaRepro, string> = {
  PARTO_ATRASADO: 'Parto',
  PARTO_PROXIMO: 'Parto',
  DIAGNOSTICO_PENDENTE: 'Palpação',
  RETOQUE: 'Palpação',
  SEM_RECOBERTURA: 'IATF',
};

/**
 * Pendências de manejo da matriz (calculadas no servidor sobre o histórico completo do
 * rebanho ativo): parto atrasado/próximo, cobertura sem diagnóstico e vaca parada.
 */
export const ReproductionAlerts: React.FC<{
  alertas?: AlertaRepro[];
  onLancarLote?: (tipoEvento: string, animalIds: string[], rotulo: string) => void;
}> = ({ alertas, onLancarLote }) => {
  const [aberto, setAberto] = React.useState<TipoAlertaRepro | null>(null);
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
  const grupoAberto = grupos.find((g) => g.tipo === aberto) ?? null;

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
          <button
            type="button"
            onClick={() => setAberto(g.tipo)}
            title="Abrir a lista completa"
            style={{
              background: 'none',
              border: 0,
              padding: 0,
              cursor: 'pointer',
              display: 'flex',
              alignItems: 'center',
              gap: 6,
              fontSize: 11,
              fontWeight: 800,
              color: g.tipo === 'PARTO_ATRASADO' ? '#dc2626' : '#d97706',
              marginBottom: 6,
            }}
          >
            <AlertTriangle size={12} aria-hidden="true" />
            {ROTULOS[g.tipo].titulo} ({g.itens.length})
          </button>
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
                {concordar(`+${g.itens.length - 4} outra(s)`)}
              </li>
            )}
          </ul>
        </div>
      ))}
      <SidePanel
        isOpen={!!grupoAberto}
        onClose={() => setAberto(null)}
        onSubmit={(e) => {
          e.preventDefault();
          if (grupoAberto && onLancarLote) {
            const ids = grupoAberto.itens.map((i) => i.animal_id);
            const rotulo = ROTULOS[grupoAberto.tipo].titulo;
            setAberto(null);
            onLancarLote(EVENTO_DO_ALERTA[grupoAberto.tipo], ids, rotulo);
          }
        }}
        title={
          grupoAberto ? `${ROTULOS[grupoAberto.tipo].titulo} (${grupoAberto.itens.length})` : ''
        }
        subtitle="Lista completa das matrizes do grupo"
        icon={ListChecks}
        submitLabel={
          grupoAberto
            ? `Lançar ${EVENTO_DO_ALERTA[grupoAberto.tipo] === 'Palpação' ? 'toque' : EVENTO_DO_ALERTA[grupoAberto.tipo] === 'Parto' ? 'parto' : 'cobertura'} em lote`
            : ''
        }
        hideSubmit={!onLancarLote}
        size="medium"
      >
        {grupoAberto && (
          <div style={{ gridColumn: 'span 2' }}>
            <button
              type="button"
              className="glass-btn secondary"
              onClick={() =>
                exportToCSV(
                  grupoAberto.itens.map((i) => ({
                    Brinco: i.brinco,
                    Situação: ROTULOS[grupoAberto.tipo].detalhe(i.dias),
                    Dias: i.dias,
                    Data: i.data ?? '',
                  })),
                  `alerta-${grupoAberto.tipo.toLowerCase()}`
                )
              }
            >
              <Download size={14} /> Exportar lista
            </button>
            <ul
              style={{ listStyle: 'none', margin: '12px 0 0', padding: 0, display: 'grid', gap: 4 }}
            >
              {grupoAberto.itens.map((i) => (
                <li key={i.animal_id} style={{ fontSize: 13 }}>
                  <strong>#{i.brinco}</strong>{' '}
                  <span style={{ color: 'hsl(var(--text-muted))' }}>
                    · {ROTULOS[grupoAberto.tipo].detalhe(i.dias)}
                  </span>
                </li>
              ))}
            </ul>
          </div>
        )}
      </SidePanel>
    </section>
  );
};
