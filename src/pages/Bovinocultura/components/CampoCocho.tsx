import React, { useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { enfileirarOuExecutar, type SobraTratoPayload } from '../../../lib/offlineJobHandlers';
import { LeituraCochoPanel } from './LeituraCochoPanel';
import { SobraTratoModal, type SobraAlvo } from './SobraTratoModal';

interface Props {
  tenantId: string;
  fazendaId: string | null;
}

/** Leitura de cocho e sobra, com o mesmo quadro da tela de Nutrição. */
export const CampoCocho: React.FC<Props> = ({ tenantId, fazendaId }) => {
  const navigate = useNavigate();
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
        onLancarTrato={() => navigate('/bovinocultura/nutricao?tab=COCHO&lancar=1')}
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
