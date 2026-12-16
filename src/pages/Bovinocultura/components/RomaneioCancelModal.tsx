import React, { useEffect, useState } from 'react';
import ReactDOM from 'react-dom';
import { AlertTriangle } from 'lucide-react';

interface RomaneioCancelModalProps {
  isOpen: boolean;
  codigo: string;
  saving?: boolean;
  onClose: () => void;
  onConfirm: (motivo: string) => void;
  /** 'estornar' desfaz a conclusão de um romaneio concluído (INT-11); o padrão cancela um romaneio em aberto. */
  variante?: 'cancelar' | 'estornar';
}

export const MOTIVO_MIN = 5;
export const MOTIVO_MAX = 300;

const MOTIVOS_ESTORNO = [
  'Romaneio ou lote errado',
  'Destino errado',
  'Animais a mais ou a menos',
  'Venda desfeita',
];

const MOTIVOS_RAPIDOS = [
  'Comprador desistiu',
  'GTA/NF-e com erro',
  'Caminhão não compareceu',
  'Carga alterada',
];

/** Pede o motivo do cancelamento (obrigatório; vai para o histórico do romaneio). */
export const RomaneioCancelModal: React.FC<RomaneioCancelModalProps> = ({
  isOpen,
  codigo,
  saving = false,
  onClose,
  onConfirm,
  variante = 'cancelar',
}) => {
  const estorno = variante === 'estornar';
  const [motivo, setMotivo] = useState('');

  useEffect(() => {
    if (!isOpen) {
      return undefined;
    }
    const aoTeclar = (e: KeyboardEvent) => {
      if (e.key === 'Escape' && !saving) {
        onClose();
      }
    };
    document.addEventListener('keydown', aoTeclar);
    return () => document.removeEventListener('keydown', aoTeclar);
  }, [isOpen, saving, onClose]);

  if (!isOpen) {
    return null;
  }

  const motivoLimpo = motivo.trim();
  const valido = motivoLimpo.length >= MOTIVO_MIN && motivoLimpo.length <= MOTIVO_MAX;

  return ReactDOM.createPortal(
    <div
      role="dialog"
      aria-modal="true"
      aria-labelledby="romaneio-cancel-title"
      style={{
        position: 'fixed',
        inset: 0,
        zIndex: 10000,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        background: 'hsl(0 0% 0% / 0.5)',
        padding: '16px',
      }}
      onMouseDown={(e) => {
        if (e.target === e.currentTarget && !saving) {
          onClose();
        }
      }}
    >
      <div
        style={{
          width: '100%',
          maxWidth: '460px',
          background: 'hsl(var(--bg-card, var(--bg-main)))',
          border: '1px solid hsl(var(--border))',
          borderRadius: '18px',
          padding: '22px',
          display: 'flex',
          flexDirection: 'column',
          gap: '14px',
          boxShadow: '0 20px 50px hsl(0 0% 0% / 0.35)',
        }}
      >
        <div style={{ display: 'flex', alignItems: 'center', gap: '10px' }}>
          <AlertTriangle size={20} style={{ color: 'hsl(348 83% 47%)' }} />
          <h3
            id="romaneio-cancel-title"
            style={{ margin: 0, fontSize: '16px', fontWeight: 800, color: 'hsl(var(--text-main))' }}
          >
            {estorno ? 'Estornar conclusão do romaneio' : 'Cancelar romaneio'} {codigo}
          </h3>
        </div>

        <p
          style={{ margin: 0, fontSize: '13px', color: 'hsl(var(--text-muted))', lineHeight: 1.5 }}
        >
          {estorno
            ? 'Os animais voltam para "Em trânsito" (no lote de origem, sem pasto), a conta a receber do romaneio é apagada e o acerto some. Depois você pode concluir de novo ou cancelar o romaneio. Só é possível se o valor ainda não foi recebido e não há nota de saída. Informe o motivo: ele fica registrado no histórico.'
            : 'Os animais voltam a ficar ativos e disponíveis para um novo embarque. Informe o motivo: ele fica registrado no histórico do romaneio.'}
        </p>

        <div style={{ display: 'flex', flexWrap: 'wrap', gap: '6px' }}>
          {(estorno ? MOTIVOS_ESTORNO : MOTIVOS_RAPIDOS).map((m) => (
            <button
              key={m}
              type="button"
              className="glass-btn secondary"
              style={{
                fontSize: '12px',
                padding: '4px 10px',
                textTransform: 'none',
                fontWeight: 600,
              }}
              onClick={() => setMotivo(m)}
            >
              {m}
            </button>
          ))}
        </div>

        <div style={{ display: 'flex', flexDirection: 'column', gap: '4px' }}>
          <label
            htmlFor="romaneio-cancel-motivo"
            style={{ fontSize: '12px', fontWeight: 700, color: 'hsl(var(--text-main))' }}
          >
            {estorno ? 'Motivo do estorno' : 'Motivo do cancelamento'}
          </label>
          <textarea
            id="romaneio-cancel-motivo"
            className="tauze-input"
            rows={3}
            maxLength={MOTIVO_MAX}
            value={motivo}
            autoFocus
            onChange={(e) => setMotivo(e.target.value)}
            placeholder={
              estorno ? 'Ex.: concluído no romaneio errado' : 'Ex.: comprador desistiu da compra'
            }
            style={{ resize: 'vertical', minHeight: '72px' }}
          />
          <span style={{ fontSize: '11px', color: 'hsl(var(--text-muted))', textAlign: 'right' }}>
            {motivoLimpo.length}/{MOTIVO_MAX}
            {motivoLimpo.length > 0 && motivoLimpo.length < MOTIVO_MIN
              ? ` · mínimo de ${MOTIVO_MIN} caracteres`
              : ''}
          </span>
        </div>

        <div style={{ display: 'flex', justifyContent: 'flex-end', gap: '10px' }}>
          <button
            type="button"
            className="glass-btn secondary"
            disabled={saving}
            onClick={onClose}
            style={{ textTransform: 'none', fontWeight: 700 }}
          >
            Voltar
          </button>
          <button
            type="button"
            className="primary-btn"
            disabled={!valido || saving}
            onClick={() => onConfirm(motivoLimpo)}
            style={{
              textTransform: 'none',
              fontWeight: 700,
              background: 'hsl(348 83% 47%)',
              opacity: !valido || saving ? 0.6 : 1,
            }}
          >
            {saving
              ? estorno
                ? 'Estornando…'
                : 'Cancelando…'
              : estorno
                ? 'Estornar conclusão'
                : 'Cancelar romaneio'}
          </button>
        </div>
      </div>
    </div>,
    document.body
  );
};
