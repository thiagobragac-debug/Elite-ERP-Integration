import React from 'react';
import { DateInput } from '../../components/Form/DateInput';
import { getTodayStr } from '../../utils/date';

/* Campos que se repetem nos painéis da reprodução do Haras. */

export const EscolhaDaEgua: React.FC<{
  eguas: { id: string; nome: string }[];
  valor: string;
  aoMudar: (id: string) => void;
  rotulo?: string;
}> = ({ eguas, valor, aoMudar, rotulo = 'Égua' }) => (
  <div className="tauze-field-group">
    <label className="tauze-label" htmlFor="painel-egua">
      {rotulo}
    </label>
    <select
      id="painel-egua"
      className="tauze-input"
      value={valor}
      onChange={(e) => aoMudar(e.target.value)}
    >
      <option value="">Escolha</option>
      {[...eguas]
        .sort((a, b) => a.nome.localeCompare(b.nome, 'pt-BR'))
        .map((e) => (
          <option key={e.id} value={e.id}>
            {e.nome}
          </option>
        ))}
    </select>
  </div>
);

export const Dia: React.FC<{ valor: string; aoMudar: (dia: string) => void }> = ({
  valor,
  aoMudar,
}) => (
  <div className="tauze-field-group">
    <label className="tauze-label" htmlFor="painel-dia">
      Dia
    </label>
    <DateInput
      id="painel-dia"
      className="tauze-input"
      value={valor}
      max={getTodayStr()}
      onChange={(e) => aoMudar(e.target.value)}
    />
  </div>
);

export const Observacao: React.FC<{ valor: string; aoMudar: (texto: string) => void }> = ({
  valor,
  aoMudar,
}) => (
  <div>
    <label className="tauze-label" htmlFor="painel-observacao">
      Observação (opcional)
    </label>
    <textarea
      id="painel-observacao"
      className="tauze-input"
      rows={2}
      maxLength={500}
      value={valor}
      onChange={(e) => aoMudar(e.target.value)}
    />
  </div>
);
