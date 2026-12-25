import React from 'react';
import { CampoMoeda } from '../Form/CampoNumero';
import type { UnidadeValor } from '../../utils/valorImplantacao';

interface Props {
  id: string;
  rotulo: string;
  preco: number | null;
  unidade: UnidadeValor;
  onChange: (preco: number | null, unidade: UnidadeValor) => void;
  ajuda: string;
  /** false na criação que não se vende por arroba. */
  comArroba?: boolean;
}

/** Preço em R$ por cabeça ou R$ por @ viva (30 kg). */
export const CampoValorImplantacao: React.FC<Props> = ({
  id,
  rotulo,
  preco,
  unidade,
  onChange,
  ajuda,
  comArroba = true,
}) => (
  <div className="tauze-field-group">
    <label className="tauze-label" htmlFor={id}>
      {rotulo}
    </label>
    <div style={{ display: 'flex', gap: 8 }}>
      <CampoMoeda
        id={id}
        value={preco ?? ''}
        min={0}
        placeholder="0,00"
        onChange={(e) => onChange(e.target.value === '' ? null : Number(e.target.value), unidade)}
      />
      <select
        className="tauze-input"
        aria-label="Unidade do valor"
        style={{ maxWidth: 150 }}
        value={unidade}
        onChange={(e) => onChange(preco, e.target.value as UnidadeValor)}
      >
        <option value="CAB">por cabeça</option>
        {comArroba && <option value="ARROBA">por @ viva</option>}
      </select>
    </div>
    <small style={{ color: 'hsl(var(--text-muted))' }}>{ajuda}</small>
  </div>
);
