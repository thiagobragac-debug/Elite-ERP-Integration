import { concordar } from '../../../lib/concordar';
import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { enfileirarOuExecutar, novaChave, usuarioAtualId } from '../../../lib/offlineJobHandlers';
import { gruposDeApartacao } from '../../../lib/apartarCampo';
import { hojeBrasilia } from '../../../utils/date';

interface Props {
  tenantId: string;
  animais: { id: string; lote_id?: string | null }[];
  lotes: { id: string; nome: string }[];
  onFeito: () => void;
}

/** Apartar: os animais escolhidos vão para outro lote (mesmas funções e fila das telas de lote). */
export const CampoApartar: React.FC<Props> = ({ tenantId, animais, lotes, onFeito }) => {
  const [destino, setDestino] = useState('');
  const [salvando, setSalvando] = useState(false);

  const salvar = async () => {
    const grupos = gruposDeApartacao(animais, destino);
    if (grupos.length === 0) {
      toast.error('Os animais escolhidos já estão nesse lote.');
      return;
    }
    setSalvando(true);
    try {
      const userId = (await usuarioAtualId()) ?? '';
      const nome = lotes.find((l) => l.id === destino)?.nome ?? '';
      const data = hojeBrasilia();
      const motivo = 'Apartação no Modo Campo';
      let naFila = false;
      for (const g of grupos) {
        const chave = novaChave();
        const ctx = {
          tenantId,
          chave,
          label: concordar(`Apartar ${g.ids.length} animal(is) para ${nome}`),
        };
        // eslint-disable-next-line no-await-in-loop
        const r = await (g.origem
          ? enfileirarOuExecutar('remanejar_animais', {
              ...ctx,
              payload: {
                chave,
                animalIds: g.ids,
                sourceLotId: g.origem,
                targetLotId: destino,
                date: data,
                motivo,
                tenantId,
                userId,
                gtaConfirmada: false,
              },
            })
          : enfileirarOuExecutar('associar_lote', {
              ...ctx,
              payload: {
                chave,
                animalIds: g.ids,
                loteDestinoId: destino,
                data,
                motivo,
                tenantId,
                userId,
              },
            }));
        naFila = naFila || r === 'queued';
      }
      toast.success(
        naFila ? 'Guardado neste aparelho: será enviado quando houver sinal.' : 'Animais apartados.'
      );
      onFeito();
    } catch (e: any) {
      toast.error(e?.message ?? 'Não foi possível apartar.');
    } finally {
      setSalvando(false);
    }
  };

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
      <select
        className="tauze-input"
        style={{ fontSize: 16, minHeight: 48 }}
        aria-label="Lote de destino"
        value={destino}
        onChange={(e) => setDestino(e.target.value)}
      >
        <option value="">Para qual lote?</option>
        {lotes.map((l) => (
          <option key={l.id} value={l.id}>
            {l.nome}
          </option>
        ))}
      </select>
      <button
        type="button"
        className="primary-btn"
        style={{ minHeight: 52 }}
        disabled={salvando || !destino || animais.length === 0}
        onClick={() => void salvar()}
      >
        {salvando ? 'Salvando…' : concordar(`Apartar ${animais.length} animal(is)`)}
      </button>
    </div>
  );
};
