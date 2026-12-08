import React, { useState } from 'react';
import { Search } from 'lucide-react';
import toast from 'react-hot-toast';
import { buscarCodigoMunicipioIBGE } from '../../../utils/ibge';
import { soDigitos, validarCodMunIbge } from '../../../utils/lcdprCadastro';

interface CodMunIbgeFieldProps {
  value: string;
  onChange: (valor: string) => void;
  /** UF e município usados na busca automática do código */
  uf: string;
  cidade: string;
  label?: string;
  hint?: string;
}

/** Campo do código IBGE do município (7 dígitos) com busca opcional pelo nome + UF. */
export const CodMunIbgeField: React.FC<CodMunIbgeFieldProps> = ({
  value,
  onChange,
  uf,
  cidade,
  label = 'Código IBGE do município',
  hint = 'Usado no LCDPR (7 dígitos)',
}) => {
  const [buscando, setBuscando] = useState(false);
  const erro = validarCodMunIbge(value);

  const buscar = async () => {
    setBuscando(true);
    try {
      onChange(await buscarCodigoMunicipioIBGE(uf, cidade));
    } catch (err) {
      toast.error(err instanceof Error ? err.message : 'Não foi possível buscar o código IBGE.');
    } finally {
      setBuscando(false);
    }
  };

  return (
    <div className="tauze-field-group">
      <label className="tauze-label">{label}</label>
      <div style={{ display: 'flex', gap: 8 }}>
        <input
          type="text"
          inputMode="numeric"
          className="tauze-input"
          placeholder="Ex: 5103403"
          maxLength={7}
          value={value}
          aria-invalid={!!erro}
          data-testid="cod-mun-ibge"
          onChange={(e) => onChange(soDigitos(e.target.value).slice(0, 7))}
        />
        <button
          type="button"
          className="glass-btn secondary sm"
          onClick={buscar}
          disabled={buscando || !uf.trim() || !cidade.trim()}
          title="Buscar o código pelo município e UF"
        >
          <Search size={14} /> {buscando ? '...' : 'Buscar'}
        </button>
      </div>
      {erro ? (
        <small style={{ display: 'block', marginTop: 4, fontSize: 11, color: '#ef4444' }}>
          {erro}
        </small>
      ) : (
        <small
          style={{
            display: 'block',
            marginTop: 4,
            fontSize: 11,
            fontStyle: 'italic',
            color: 'hsl(var(--text-muted))',
          }}
        >
          {hint}
        </small>
      )}
    </div>
  );
};
