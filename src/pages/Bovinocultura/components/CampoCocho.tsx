import React, { useState } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { enfileirarOuExecutar, type SobraTratoPayload } from '../../../lib/offlineJobHandlers';
import { LeituraCochoPanel } from './LeituraCochoPanel';
import { SobraTratoModal, type SobraAlvo } from './SobraTratoModal';

interface Props {
  tenantId: string;
  fazendaId: string | null;
}

/** Nota e sobra do cocho, com os mesmos dados da tela de Nutrição em lista de tocar. */
export const CampoCocho: React.FC<Props> = ({ tenantId, fazendaId }) => {
  const queryClient = useQueryClient();
  const [alvo, setAlvo] = useState<SobraAlvo | null>(null);
  const [ocupado, setOcupado] = useState(false);

  const salvarSobra = async (sobraKg: number | null) => {
    if (!alvo) {
      return;
    }
    const chave = `sobra:${alvo.trato_id}:${new Date().toISOString()}`;
    const payload: SobraTratoPayload = { chave, tenantId, tratoId: alvo.trato_id, sobraKg };
    setOcupado(true);
    try {
      const r = await enfileirarOuExecutar('sobra_trato', {
        tenantId,
        chave,
        label: 'Sobra de cocho',
        payload,
      });
      toast.success(r === 'queued' ? 'Sobra guardada neste aparelho.' : 'Sobra registrada.');
      setAlvo(null);
      void queryClient.invalidateQueries({ queryKey: ['cochoDia'] });
    } catch (e: any) {
      toast.error(e?.message ?? 'Não foi possível salvar a sobra.');
    } finally {
      setOcupado(false);
    }
  };

  return (
    <>
      <LeituraCochoPanel
        tenantId={tenantId}
        fazendaId={fazendaId}
        podeEscrever
        onSobra={setAlvo}
        emCampo
      />
      <SobraTratoModal
        alvo={alvo}
        ocupado={ocupado}
        onCancel={() => setAlvo(null)}
        onConfirm={(kg) => void salvarSobra(kg)}
      />
    </>
  );
};
