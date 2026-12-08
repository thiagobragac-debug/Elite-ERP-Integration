import React, { useState, useEffect } from 'react';
import { Undo2 } from 'lucide-react';
import toast from 'react-hot-toast';
import { SidePanel } from '../Layout/SidePanel';
import {
  estornarBaixa,
  traduzirErroFinanceiro,
  type TipoTitulo,
} from '../../pages/Finance/titulos';

interface EstornoBaixaModalProps {
  isOpen: boolean;
  onClose: () => void;
  onSuccess: () => void;
  tipo: TipoTitulo;
  titulo: { id: string; descricao?: string | null; valor_total?: number | string } | null;
}

/** Desfaz a baixa de um título: devolve o dinheiro à conta no extrato e reabre o título. */
export const EstornoBaixaModal: React.FC<EstornoBaixaModalProps> = ({
  isOpen,
  onClose,
  onSuccess,
  tipo,
  titulo,
}) => {
  const [motivo, setMotivo] = useState('');
  const [loading, setLoading] = useState(false);
  const isPayable = tipo === 'payable';

  useEffect(() => {
    if (isOpen) {
      queueMicrotask(() => setMotivo(''));
    }
  }, [isOpen]);

  const confirmar = async (e?: React.FormEvent) => {
    e?.preventDefault?.();
    if (!titulo) {
      return;
    }
    if (motivo.trim().length < 5) {
      toast.error('Informe o motivo do estorno (mínimo 5 caracteres).');
      return;
    }
    setLoading(true);
    try {
      const { error } = await estornarBaixa(tipo, titulo.id, motivo.trim());
      if (error) {
        throw error;
      }
      toast.success('Baixa estornada: o título voltou para em aberto e a conta foi ajustada.');
      onSuccess();
      onClose();
    } catch (err) {
      toast.error(traduzirErroFinanceiro(err));
    } finally {
      setLoading(false);
    }
  };

  return (
    <SidePanel
      size="medium"
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={confirmar}
      title={isPayable ? 'Estornar pagamento' : 'Estornar recebimento'}
      subtitle={titulo?.descricao || ''}
      icon={Undo2}
      loading={loading}
      submitLabel="Confirmar estorno"
    >
      <section className="tauze-form-section">
        <p style={{ margin: '0 0 12px', fontSize: 13, lineHeight: 1.5 }}>
          O valor {isPayable ? 'volta' : 'sai'} da conta onde a baixa foi registrada (um lançamento
          de estorno entra no extrato) e o título volta para <strong>em aberto</strong>, podendo ser
          baixado de novo corretamente.
        </p>
        <div className="tauze-field-group">
          <label className="tauze-label">Motivo do estorno *</label>
          <textarea
            className="tauze-input"
            rows={3}
            maxLength={200}
            placeholder="Ex: pago na conta errada; boleto devolvido pelo banco"
            value={motivo}
            onChange={(e) => setMotivo(e.target.value)}
          />
        </div>
      </section>
    </SidePanel>
  );
};
