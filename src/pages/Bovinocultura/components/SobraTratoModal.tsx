import React, { useEffect, useState } from 'react';
import { NutricaoDialogo } from './NutricaoDialogo';
import { CampoNumero } from '../../../components/Form/CampoNumero';

export interface SobraAlvo {
  trato_id: string;
  destino: string;
  data: string;
  numero: number | null;
  fornecido_kg: number;
  sobra_kg: number | null;
}

interface SobraTratoModalProps {
  alvo: SobraAlvo | null;
  ocupado: boolean;
  onCancel: () => void;
  /** null limpa a sobra lançada por engano. */
  onConfirm: (sobraKg: number | null) => void;
}

export const SobraTratoModal: React.FC<SobraTratoModalProps> = ({
  alvo,
  ocupado,
  onCancel,
  onConfirm,
}) => {
  const [valor, setValor] = useState('');
  useEffect(() => {
    if (alvo) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- carrega a sobra do trato ao abrir
      setValor(alvo.sobra_kg == null ? '' : String(alvo.sobra_kg));
    }
  }, [alvo]);

  if (!alvo) {
    return null;
  }
  const vazio = valor.trim() === '';
  const n = Number(valor);
  const valido = vazio ? alvo.sobra_kg != null : n >= 0 && n <= alvo.fornecido_kg;

  return (
    <NutricaoDialogo
      titulo="Sobra de cocho"
      subtitulo={`${alvo.destino} · ${alvo.data}${alvo.numero ? ` · trato ${alvo.numero}` : ''} · fornecido ${alvo.fornecido_kg.toLocaleString('pt-BR', { maximumFractionDigits: 1 })} kg`}
      confirmar={vazio ? 'Limpar sobra' : 'Salvar sobra'}
      ocupado={ocupado}
      valido={valido}
      onCancel={onCancel}
      onConfirm={() => onConfirm(vazio ? null : n)}
    >
      <div className="tauze-field-group">
        <label className="tauze-label" htmlFor="sobra-kg">
          Sobra pesada (kg)
        </label>
        <CampoNumero
          id="sobra-kg"
          min={0}
          max={alvo.fornecido_kg}
          autoFocus
          className="tauze-input"
          value={valor}
          onChange={(e) => setValor(e.target.value)}
        />
        <span style={{ fontSize: '12px', marginTop: '6px', color: 'hsl(var(--text-muted))' }}>
          {!vazio && valido
            ? `Consumo do lote: ${(alvo.fornecido_kg - n).toLocaleString('pt-BR', { maximumFractionDigits: 1 })} kg. `
            : !vazio
              ? 'A sobra não pode passar do que foi fornecido. '
              : ''}
          A sobra é descartada: não volta ao estoque e continua no custo do lote.
        </span>
      </div>
    </NutricaoDialogo>
  );
};
