import React from 'react';

export type PublicoEtapa = 'TODAS' | 'VAZIAS' | 'PRENHAS';

interface EtapaBase {
  tipo_acao: string;
  publico?: PublicoEtapa;
  encerra_prenhas?: boolean;
}

const temDiagnosticoAntes = (etapas: EtapaBase[], idx: number) =>
  etapas.slice(0, idx).some((e) => e.tipo_acao === 'diagnostico');

/**
 * Etapa "só vazias"/"só prenhas" sem diagnóstico antes (removido ou fora de ordem). Nunca vira "todas"
 * sozinha: prostaglandina em prenha provoca aborto. A tela avisa e o servidor recusa salvar.
 */
export const faltaDiagnostico = (etapas: EtapaBase[], idx: number): boolean =>
  (etapas[idx].publico ?? 'TODAS') !== 'TODAS' && !temDiagnosticoAntes(etapas, idx);

interface Props {
  etapas: EtapaBase[];
  idx: number;
  onPublico: (p: PublicoEtapa) => void;
  onEncerra: (v: boolean) => void;
}

/** Condição da etapa pelo toque: em quem ela é aplicada e se o diagnóstico encerra as prenhas. */
export const EtapaCondicao: React.FC<Props> = ({ etapas, idx, onPublico, onEncerra }) => {
  const etapa = etapas[idx];
  const depoisDeDiagnostico = temDiagnosticoAntes(etapas, idx);
  const ehDiagnostico = etapa.tipo_acao === 'diagnostico';
  const falta = faltaDiagnostico(etapas, idx);
  if (!depoisDeDiagnostico && !ehDiagnostico && !falta) {
    return null;
  }
  return (
    <div
      style={{
        display: 'flex',
        gap: 16,
        alignItems: 'center',
        flexWrap: 'wrap',
        fontSize: 13,
        color: 'hsl(var(--text-muted))',
      }}
    >
      {(depoisDeDiagnostico || falta) && (
        <label style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
          Aplicar em
          <select
            className="tauze-input"
            style={{ width: 'auto', fontSize: 13 }}
            value={etapa.publico ?? 'TODAS'}
            onChange={(e) => onPublico(e.target.value as PublicoEtapa)}
          >
            <option value="TODAS">Todas</option>
            <option value="VAZIAS">Só vazias</option>
            <option value="PRENHAS">Só prenhas</option>
          </select>
        </label>
      )}
      {falta && (
        <span role="alert" style={{ color: '#b45309', fontWeight: 600 }}>
          Falta um diagnóstico antes desta etapa.
        </span>
      )}
      {ehDiagnostico && (
        <label style={{ display: 'flex', alignItems: 'center', gap: 8, cursor: 'pointer' }}>
          <input
            type="checkbox"
            style={{ width: 16, height: 16, flex: 'none' }}
            checked={!!etapa.encerra_prenhas}
            onChange={(e) => onEncerra(e.target.checked)}
          />
          Prenhas encerram o protocolo aqui
        </label>
      )}
    </div>
  );
};
