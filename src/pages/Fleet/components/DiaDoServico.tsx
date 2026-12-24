import React from 'react';
import { DateInput } from '../../../components/Form/DateInput';
import { getTodayStr } from '../../../utils/date';

const ontem = (hoje: string) => {
  const d = new Date(`${hoje}T12:00:00`);
  d.setDate(d.getDate() - 1);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
};

/** Hoje, Ontem ou outra data: quem lança depois não grava o serviço no dia errado. */
export const DiaDoServico: React.FC<{ valor: string; onChange: (data: string) => void }> = ({
  valor,
  onChange,
}) => {
  const hoje = getTodayStr();
  const [outra, setOutra] = React.useState(false);
  const atalhos = [
    ['Hoje', hoje],
    ['Ontem', ontem(hoje)],
  ] as const;
  const mostrarData = outra || !atalhos.some(([, d]) => d === valor);
  const estilo = { minHeight: 48, fontSize: 16, borderRadius: 10, padding: '0 14px' };
  return (
    <div style={{ marginBottom: 12 }}>
      <span className="tauze-label">Dia</span>
      <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8 }}>
        {atalhos.map(([rotulo, d]) => (
          <button
            key={rotulo}
            type="button"
            aria-pressed={!mostrarData && valor === d}
            className={!mostrarData && valor === d ? 'primary-btn' : 'glass-btn secondary'}
            style={estilo}
            onClick={() => {
              setOutra(false);
              onChange(d);
            }}
          >
            {rotulo}
          </button>
        ))}
        <button
          type="button"
          aria-pressed={mostrarData}
          className={mostrarData ? 'primary-btn' : 'glass-btn secondary'}
          style={estilo}
          onClick={() => setOutra(true)}
        >
          Outra data
        </button>
      </div>
      {mostrarData && (
        <div style={{ marginTop: 8 }}>
          <DateInput
            aria-label="Data do serviço"
            value={valor}
            max={hoje}
            onChange={(e) => onChange(e.target.value)}
          />
        </div>
      )}
    </div>
  );
};
