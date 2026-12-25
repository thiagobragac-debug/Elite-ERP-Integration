import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { PeDoCampo } from '../../../components/Campo/MolduraDoCampo';
import { mudarDeLote } from '../../../lib/apartarCampo';
import { concordar } from '../../../lib/concordar';
import { hojeBrasilia } from '../../../utils/date';

interface Props {
  tenantId: string;
  animais: { id: string; lote_id?: string | null }[];
  lotes: { id: string; nome: string }[];
  onFeito: () => void;
  /** Tela larga: quem foi escolhido, à esquerda. */
  children?: React.ReactNode;
}

/** Mudar de lote: os animais escolhidos vão para outro lote (mesmas funções e fila das telas de lote). */
export const CampoApartar: React.FC<Props> = ({ tenantId, animais, lotes, onFeito, children }) => {
  const [destinoId, setDestinoId] = useState('');
  const [salvando, setSalvando] = useState(false);

  const salvar = async () => {
    const destino = lotes.find((l) => l.id === destinoId);
    if (!destino) {
      toast.error('Escolha o lote.');
      return;
    }
    setSalvando(true);
    try {
      const r = await mudarDeLote({
        tenantId,
        animais,
        destino,
        data: hojeBrasilia(),
        motivo: 'Apartação no Campo',
      });
      if (r === 'nada') {
        toast.error('Os animais escolhidos já estão nesse lote.');
        return;
      }
      toast.success(
        r === 'queued'
          ? 'Guardado neste aparelho: será enviado quando houver sinal.'
          : concordar(`${animais.length} animal(is) em ${destino.nome}.`)
      );
      onFeito();
    } catch (e: any) {
      toast.error(e?.message ?? 'Não foi possível mudar de lote.');
    } finally {
      setSalvando(false);
    }
  };

  return (
    <form
      className="campo-form campo-painel"
      onSubmit={(e) => {
        e.preventDefault();
        void salvar();
      }}
    >
      {children}
      <div className="campo-acao">
        <label>
          Para qual lote?
          <select
            className="tauze-input"
            value={destinoId}
            onChange={(e) => setDestinoId(e.target.value)}
          >
            <option value="">Escolha o lote</option>
            {lotes.map((l) => (
              <option key={l.id} value={l.id}>
                {l.nome}
              </option>
            ))}
          </select>
        </label>
      </div>
      <PeDoCampo>
        <button type="submit" className="primary-btn" disabled={salvando}>
          {salvando ? 'Salvando…' : concordar(`Mudar ${animais.length} animal(is)`)}
        </button>
      </PeDoCampo>
    </form>
  );
};
