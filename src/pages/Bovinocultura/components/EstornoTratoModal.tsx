import { decimal } from '../../../utils/format';
import React, { useEffect, useState } from 'react';
import ReactDOM from 'react-dom';
import { Undo2 } from 'lucide-react';

interface EstornoTratoModalProps {
  /** Resumo do trato a estornar; null = fechado. */
  trato: { dieta: string; destino: string; data: string; kg: number } | null;
  loading: boolean;
  onCancel: () => void;
  onConfirm: (motivo: string) => void;
}

const MIN_MOTIVO = 5;

/** Pede o motivo do estorno (obrigatório, fica na auditoria) e confirma. */
export const EstornoTratoModal: React.FC<EstornoTratoModalProps> = ({
  trato,
  loading,
  onCancel,
  onConfirm,
}) => {
  const [motivo, setMotivo] = useState('');

  useEffect(() => {
    if (trato) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- limpa o motivo a cada novo trato alvo
      setMotivo('');
    }
  }, [trato]);

  if (!trato) {
    return null;
  }

  const valido = motivo.trim().length >= MIN_MOTIVO;

  return ReactDOM.createPortal(
    <div
      style={{
        position: 'fixed',
        inset: 0,
        background: 'rgba(5, 8, 15, 0.75)',
        zIndex: 999999,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
      }}
    >
      <div
        role="dialog"
        aria-modal="true"
        aria-label="Estornar trato"
        style={{
          background: 'hsl(var(--bg-card))',
          borderRadius: '16px',
          padding: '24px',
          maxWidth: '460px',
          width: '90%',
          boxShadow: '0 24px 80px rgba(0,0,0,0.5)',
          border: '1px solid hsl(var(--border))',
        }}
      >
        <div style={{ display: 'flex', alignItems: 'center', gap: '12px', marginBottom: '14px' }}>
          <div
            style={{
              width: '40px',
              height: '40px',
              borderRadius: '10px',
              background: 'hsl(var(--warning)/0.1)',
              color: 'hsl(var(--warning))',
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
            }}
          >
            <Undo2 size={20} />
          </div>
          <h3
            style={{ margin: 0, fontSize: '15px', fontWeight: 800, color: 'hsl(var(--text-main))' }}
          >
            Estornar trato
          </h3>
        </div>

        <p
          style={{
            margin: '0 0 6px',
            fontSize: '13px',
            color: 'hsl(var(--text-main))',
            lineHeight: 1.5,
          }}
        >
          <strong>{trato.dieta}</strong> · {trato.destino} · {trato.data} · {decimal(trato.kg, 2)}{' '}
          kg
        </p>
        <p
          style={{
            margin: '0 0 14px',
            fontSize: '12px',
            color: 'hsl(var(--text-muted))',
            lineHeight: 1.5,
          }}
        >
          Os insumos voltam ao estoque do depósito de onde saiu cada insumo, pelo mesmo custo, e o
          trato sai do histórico e dos custos dos animais. O estorno fica registrado para auditoria.
        </p>

        <label
          htmlFor="estorno-motivo"
          style={{
            display: 'block',
            fontSize: '12px',
            fontWeight: 700,
            marginBottom: '6px',
            color: 'hsl(var(--text-main))',
          }}
        >
          Motivo do estorno *
        </label>
        <textarea
          id="estorno-motivo"
          value={motivo}
          onChange={(e) => setMotivo(e.target.value)}
          rows={3}
          maxLength={200}
          placeholder="Ex.: lançado no lote errado"
          autoFocus
          style={{
            width: '100%',
            boxSizing: 'border-box',
            padding: '10px 12px',
            borderRadius: '10px',
            border: '1px solid hsl(var(--border))',
            background: 'hsl(var(--bg-main))',
            color: 'hsl(var(--text-main))',
            fontSize: '13px',
            resize: 'vertical',
            marginBottom: '18px',
          }}
        />

        <div style={{ display: 'flex', gap: '12px', justifyContent: 'flex-end' }}>
          <button
            type="button"
            onClick={onCancel}
            disabled={loading}
            style={{
              padding: '10px 16px',
              borderRadius: '10px',
              border: '1px solid hsl(var(--border))',
              background: 'hsl(var(--bg-main))',
              color: 'hsl(var(--text-main))',
              cursor: loading ? 'not-allowed' : 'pointer',
              fontWeight: 700,
              fontSize: '13px',
            }}
          >
            Cancelar
          </button>
          <button
            type="button"
            onClick={() => valido && !loading && onConfirm(motivo.trim())}
            disabled={!valido || loading}
            style={{
              padding: '10px 16px',
              borderRadius: '10px',
              border: 'none',
              background: 'hsl(var(--warning))',
              color: '#ffffff',
              cursor: !valido || loading ? 'not-allowed' : 'pointer',
              opacity: !valido || loading ? 0.55 : 1,
              fontWeight: 700,
              fontSize: '13px',
            }}
          >
            {loading ? 'Estornando…' : 'Estornar trato'}
          </button>
        </div>
      </div>
    </div>,
    document.body
  );
};
