import React, { useState } from 'react';
import { motion, AnimatePresence } from 'framer-motion';
import { X, LogIn, Loader2 } from 'lucide-react';
import {
  MOTIVO_MINIMO,
  SUPORTE_PRAZO_MINUTOS,
  motivoValido,
} from '../../../../utils/suporteAcesso';

interface SupportAccessModalProps {
  isOpen: boolean;
  tenantName: string;
  onClose: () => void;
  /** Devolve true quando o acesso foi liberado. */
  onConfirm: (motivo: string) => Promise<boolean>;
}

/** Pede o motivo antes de o suporte entrar na conta de um cliente (SAAS-12). */
export const SupportAccessModal: React.FC<SupportAccessModalProps> = ({
  isOpen,
  tenantName,
  onClose,
  onConfirm,
}) => {
  const [motivo, setMotivo] = useState('');
  const [enviando, setEnviando] = useState(false);

  const fechar = () => {
    if (enviando) {
      return;
    }
    setMotivo('');
    onClose();
  };

  const confirmar = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!motivoValido(motivo) || enviando) {
      return;
    }
    setEnviando(true);
    try {
      const ok = await onConfirm(motivo);
      if (ok) {
        setMotivo('');
      }
    } finally {
      setEnviando(false);
    }
  };

  const faltam = Math.max(0, MOTIVO_MINIMO - motivo.trim().length);

  return (
    <AnimatePresence>
      {isOpen && (
        <motion.div
          initial={{ opacity: 0 }}
          animate={{ opacity: 1 }}
          exit={{ opacity: 0 }}
          onClick={fechar}
          style={{
            position: 'fixed',
            inset: 0,
            zIndex: 9999,
            background: 'rgba(0,0,0,0.6)',
            backdropFilter: 'blur(4px)',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            padding: '24px',
          }}
        >
          <motion.form
            initial={{ opacity: 0, scale: 0.95, y: 20 }}
            animate={{ opacity: 1, scale: 1, y: 0 }}
            exit={{ opacity: 0, scale: 0.95, y: 20 }}
            onClick={(e) => e.stopPropagation()}
            onSubmit={confirmar}
            role="dialog"
            aria-label="Entrar na conta do cliente como suporte"
            style={{
              background: 'hsl(var(--bg-card))',
              borderRadius: '20px',
              border: '1px solid hsl(var(--border))',
              boxShadow: '0 24px 80px rgba(0,0,0,0.3)',
              width: '100%',
              maxWidth: '480px',
              padding: '24px 28px',
              display: 'flex',
              flexDirection: 'column',
              gap: '14px',
            }}
          >
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'start' }}>
              <div>
                <h2
                  style={{
                    margin: 0,
                    fontSize: '16px',
                    fontWeight: 900,
                    color: 'hsl(var(--text-main))',
                  }}
                >
                  Entrar na conta de {tenantName || 'cliente'}
                </h2>
                <p
                  style={{
                    margin: '6px 0 0',
                    fontSize: '13px',
                    color: 'hsl(var(--text-muted))',
                    lineHeight: 1.4,
                  }}
                >
                  Conte por que você vai entrar. O administrador do cliente poderá ver este motivo e
                  o horário. O acesso dura {SUPORTE_PRAZO_MINUTOS} minutos.
                </p>
              </div>
              <button
                type="button"
                onClick={fechar}
                aria-label="Fechar"
                style={{
                  background: 'transparent',
                  border: 'none',
                  cursor: 'pointer',
                  color: 'hsl(var(--text-muted))',
                }}
              >
                <X size={18} />
              </button>
            </div>

            <label
              htmlFor="motivo-suporte"
              style={{ fontSize: '12px', fontWeight: 700, color: 'hsl(var(--text-muted))' }}
            >
              Motivo do acesso
            </label>
            <textarea
              id="motivo-suporte"
              value={motivo}
              onChange={(e) => setMotivo(e.target.value)}
              rows={3}
              maxLength={500}
              autoFocus
              placeholder="Ex.: chamado 123 — conferir o lançamento de compra que o cliente não encontra"
              style={{
                width: '100%',
                padding: '10px 14px',
                borderRadius: '10px',
                border: '1px solid hsl(var(--border))',
                background: 'hsl(var(--bg-main))',
                color: 'hsl(var(--text-main))',
                fontSize: '13px',
                resize: 'vertical',
                boxSizing: 'border-box',
              }}
            />
            {faltam > 0 && (
              <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                Escreva mais {faltam} {faltam === 1 ? 'caractere' : 'caracteres'}.
              </span>
            )}

            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: '10px' }}>
              <button type="button" className="glass-btn secondary" onClick={fechar}>
                Cancelar
              </button>
              <button
                type="submit"
                className="primary-btn"
                disabled={!motivoValido(motivo) || enviando}
              >
                {enviando ? <Loader2 size={16} className="spin" /> : <LogIn size={16} />}
                Entrar na conta
              </button>
            </div>
          </motion.form>
        </motion.div>
      )}
    </AnimatePresence>
  );
};
