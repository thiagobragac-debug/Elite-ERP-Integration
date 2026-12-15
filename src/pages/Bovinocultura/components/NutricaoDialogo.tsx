import React from 'react';
import ReactDOM from 'react-dom';

interface NutricaoDialogoProps {
  titulo: string;
  subtitulo?: string;
  confirmar: string;
  ocupado: boolean;
  valido: boolean;
  onCancel: () => void;
  onConfirm: () => void;
  children: React.ReactNode;
}

/** Janela curta de um assunto só (nota de cocho, sobra, data do trato). */
export const NutricaoDialogo: React.FC<NutricaoDialogoProps> = ({
  titulo,
  subtitulo,
  confirmar,
  ocupado,
  valido,
  onCancel,
  onConfirm,
  children,
}) =>
  ReactDOM.createPortal(
    <div
      style={{
        position: 'fixed',
        inset: 0,
        background: 'rgba(5, 8, 15, 0.75)',
        zIndex: 99999,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
      }}
    >
      <form
        role="dialog"
        aria-modal="true"
        aria-label={titulo}
        onSubmit={(e) => {
          e.preventDefault();
          if (valido && !ocupado) {
            onConfirm();
          }
        }}
        style={{
          background: 'hsl(var(--bg-card))',
          borderRadius: '16px',
          padding: '24px',
          maxWidth: '480px',
          width: '92%',
          maxHeight: '90vh',
          overflowY: 'auto',
          border: '1px solid hsl(var(--border))',
        }}
      >
        <h3
          style={{ margin: 0, fontSize: '16px', fontWeight: 700, color: 'hsl(var(--text-main))' }}
        >
          {titulo}
        </h3>
        {subtitulo && (
          <p style={{ margin: '4px 0 0', fontSize: '13px', color: 'hsl(var(--text-muted))' }}>
            {subtitulo}
          </p>
        )}
        <div style={{ display: 'flex', flexDirection: 'column', gap: '14px', margin: '18px 0' }}>
          {children}
        </div>
        <div style={{ display: 'flex', gap: '12px', justifyContent: 'flex-end' }}>
          <button
            type="button"
            className="glass-btn secondary"
            onClick={onCancel}
            disabled={ocupado}
          >
            Cancelar
          </button>
          <button
            type="submit"
            className="primary-btn"
            disabled={!valido || ocupado}
            style={{ opacity: !valido || ocupado ? 0.55 : 1 }}
          >
            {ocupado ? 'Salvando…' : confirmar}
          </button>
        </div>
      </form>
    </div>,
    document.body
  );
