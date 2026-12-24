import { concordar } from '../../../lib/concordar';
import React, { useState } from 'react';
import { Undo2 } from 'lucide-react';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { supabase } from '../../../lib/supabase';

interface DesfazerBaixaModalProps {
  isOpen: boolean;
  onClose: () => void;
  animals: { id: string; brinco?: string }[];
  activeTenantId: string;
  onSuccess: (estornados: number, semLote: number) => void;
}

/**
 * Desfaz uma baixa manual (morte, extravio, abate interno, doação): o animal volta ATIVO, ao lote e ao
 * pasto de antes quando ainda aceitarem (senão fica sem lote). Exige o motivo; o servidor grava o
 * histórico "ESTORNO DE BAIXA" e recusa mês de rebanho fechado e baixa feita por romaneio.
 */
export const DesfazerBaixaModal: React.FC<DesfazerBaixaModalProps> = ({
  isOpen,
  onClose,
  animals,
  activeTenantId,
  onSuccess,
}) => {
  const [motivo, setMotivo] = useState('');
  const [salvando, setSalvando] = useState(false);
  const [erro, setErro] = useState<string | null>(null);

  const [abertoAntes, setAbertoAntes] = useState(false);
  if (abertoAntes !== isOpen) {
    setAbertoAntes(isOpen);
    if (isOpen) {
      setMotivo('');
      setErro(null);
    }
  }

  const bloqueado = animals.length === 0 || motivo.trim().length < 5;

  const handleSubmit = async (e?: React.FormEvent) => {
    e?.preventDefault();
    if (bloqueado || salvando) {
      return;
    }
    setSalvando(true);
    setErro(null);
    try {
      const { data, error } = await supabase.rpc('rpc_estornar_baixa', {
        p_tenant_id: activeTenantId,
        p_animal_ids: animals.map((a) => a.id),
        p_motivo: motivo.trim(),
      });
      if (error) {
        throw error;
      }
      const r = data as { estornados?: number; sem_lote?: number } | null;
      onSuccess(Number(r?.estornados ?? animals.length), Number(r?.sem_lote ?? 0));
    } catch (err: any) {
      setErro(err?.message || 'Não foi possível desfazer a baixa.');
    } finally {
      setSalvando(false);
    }
  };

  return (
    <SidePanel
      size="medium"
      isOpen={isOpen}
      onClose={onClose}
      onCancel={onClose}
      onSubmit={handleSubmit}
      title="Desfazer baixa"
      subtitle={concordar(`${animals.length} animal(is)`)}
      icon={Undo2}
      iconSubmit={Undo2}
      submitLabel="Desfazer baixa"
      loading={salvando}
      submitDisabled={bloqueado}
      submitDisabledHint="Informe o motivo do estorno (mínimo 5 letras)"
    >
      <div style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
        <div style={{ fontSize: '13px', lineHeight: 1.6 }}>
          O animal volta a ficar <b>ativo</b>, no lote e no pasto em que estava (se ainda puderem
          recebê-lo). A baixa e o estorno ficam no histórico do animal.
        </div>
        <div className="tauze-field-group">
          <label className="tauze-label">Motivo do estorno *</label>
          <textarea
            className="tauze-input"
            rows={3}
            maxLength={300}
            placeholder="Ex.: brinco trocado na hora de lançar a morte"
            value={motivo}
            onChange={(e) => setMotivo(e.target.value)}
          />
        </div>
        {erro && (
          <div role="alert" style={{ color: '#ef4444', fontSize: '12px', fontWeight: 600 }}>
            {erro}
          </div>
        )}
      </div>
    </SidePanel>
  );
};
