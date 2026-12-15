import React, { useEffect, useState } from 'react';
import { DateInput } from '../../../components/Form/DateInput';
import { toLocalISODate } from '../../../utils/zootecnia';
import { NutricaoDialogo } from './NutricaoDialogo';

export interface DataTratoAlvo {
  trato_id: string;
  dieta: string;
  destino: string;
  /** yyyy-mm-dd */
  data: string;
}

interface DataTratoModalProps {
  alvo: DataTratoAlvo | null;
  ocupado: boolean;
  onCancel: () => void;
  onConfirm: (novaData: string) => void;
}

export const DataTratoModal: React.FC<DataTratoModalProps> = ({
  alvo,
  ocupado,
  onCancel,
  onConfirm,
}) => {
  const [data, setData] = useState('');
  useEffect(() => {
    if (alvo) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- carrega a data do trato ao abrir
      setData(alvo.data);
    }
  }, [alvo]);

  if (!alvo) {
    return null;
  }
  const hoje = toLocalISODate(new Date());

  return (
    <NutricaoDialogo
      titulo="Mudar a data do trato"
      subtitulo={`${alvo.dieta} · ${alvo.destino} · lançado em ${alvo.data.split('-').reverse().join('/')}`}
      confirmar="Mudar data"
      ocupado={ocupado}
      valido={!!data && data !== alvo.data && data <= hoje}
      onCancel={onCancel}
      onConfirm={() => onConfirm(data)}
    >
      <div className="tauze-field-group">
        <label className="tauze-label">Data em que o trato foi fornecido</label>
        <DateInput
          className="tauze-input"
          value={data}
          max={hoje}
          onChange={(e) => setData(e.target.value)}
        />
        <span style={{ fontSize: '12px', marginTop: '6px', color: 'hsl(var(--text-muted))' }}>
          A saída do estoque vai junto para a nova data e o custo passa a ser o custo médio do
          insumo naquele dia.
        </span>
      </div>
    </NutricaoDialogo>
  );
};
