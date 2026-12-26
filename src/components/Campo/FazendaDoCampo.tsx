import React from 'react';
import { useTenantFarm } from '../../contexts/TenantContext';

/** Sem o menu na tela, a fazenda se escolhe no início do Campo. Com uma fazenda só, não aparece. */
export const FazendaDoCampo: React.FC = () => {
  const { farms, activeFarm, isGlobalMode, canGlobalView, setActiveFarm, setGlobalMode } =
    useTenantFarm();
  if (farms.length < 2) {
    return null;
  }
  return (
    <select
      className="tauze-input"
      aria-label="Fazenda ativa"
      value={isGlobalMode ? '' : (activeFarm?.id ?? '')}
      onChange={(e) => {
        const fazenda = farms.find((f) => f.id === e.target.value);
        if (fazenda) {
          setActiveFarm(fazenda);
        } else {
          setGlobalMode(true);
        }
      }}
    >
      {canGlobalView && <option value="">Todas as fazendas</option>}
      {farms.map((f) => (
        <option key={f.id} value={f.id}>
          {f.name}
        </option>
      ))}
    </select>
  );
};
