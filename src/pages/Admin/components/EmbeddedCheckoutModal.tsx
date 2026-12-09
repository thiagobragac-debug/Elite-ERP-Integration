import React from 'react';
import { createPortal } from 'react-dom';
import { motion } from 'framer-motion';
import { X, ExternalLink, ShieldCheck } from 'lucide-react';
import toast from 'react-hot-toast';
import type { DadosPagamento } from '../../../utils/cobrancaCliente';

// SAAS-04: este modal NÃO tem mais campos de cartão. O cartão é digitado na página hospedada do gateway
// (fatura do Asaas / link do Pagar.me): o número nunca passa pelo navegador da Tauze nem pelo nosso servidor.
// Pix e boleto mostram o que o gateway devolveu.

const caixa: React.CSSProperties = {
  width: '100%',
  background: 'hsl(var(--bg-main))',
  padding: 24,
  borderRadius: 16,
  display: 'flex',
  flexDirection: 'column',
  alignItems: 'center',
  border: '1px solid hsl(var(--border))',
};
const campo: React.CSSProperties = {
  flex: 1,
  padding: '10px 12px',
  borderRadius: 8,
  border: '1px solid hsl(var(--border))',
  background: 'hsl(var(--bg-card))',
  fontSize: 12,
  color: 'hsl(var(--text-secondary))',
};
const botaoEscuro: React.CSSProperties = {
  padding: '0 16px',
  background: '#334155',
  color: 'white',
  border: 'none',
  borderRadius: 8,
  fontWeight: 800,
  fontSize: 12,
  cursor: 'pointer',
};
const botaoVerde: React.CSSProperties = {
  width: '100%',
  padding: 14,
  borderRadius: 12,
  background: '#10b981',
  border: 'none',
  color: '#fff',
  fontWeight: 800,
  fontSize: 14,
  cursor: 'pointer',
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'center',
  gap: 8,
};

export const EmbeddedCheckoutModal = ({
  isOpen,
  onClose,
  transparentData,
  amount,
}: {
  isOpen: boolean;
  onClose: () => void;
  transparentData: DadosPagamento | null;
  amount: number;
}) => {
  const copiar = (texto: string, msg: string) => {
    navigator.clipboard.writeText(texto);
    toast.success(msg);
  };

  if (!isOpen || !transparentData) return null;
  const d = transparentData;

  return createPortal(
    <div
      style={{
        position: 'fixed',
        inset: 0,
        zIndex: 99999,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        padding: 16,
        background: 'rgba(0,0,0,0.6)',
        backdropFilter: 'blur(4px)',
      }}
    >
      <motion.div
        initial={{ opacity: 0, scale: 0.95, y: 20 }}
        animate={{ opacity: 1, scale: 1, y: 0 }}
        style={{
          width: '100%',
          maxWidth: 440,
          background: 'hsl(var(--bg-card))',
          border: '1px solid hsl(var(--border))',
          borderRadius: 24,
          overflow: 'hidden',
          boxShadow: '0 24px 48px -12px rgba(0,0,0,0.5)',
        }}
      >
        <div
          style={{
            padding: 24,
            borderBottom: '1px solid hsl(var(--border))',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
          }}
        >
          <div>
            <h3
              style={{ margin: 0, fontSize: 18, fontWeight: 600, color: 'hsl(var(--text-main))' }}
            >
              Pagamento
            </h3>
            <p style={{ margin: '4px 0 0', fontSize: 14, color: 'hsl(var(--text-secondary))' }}>
              R$ {Number(amount).toFixed(2).replace('.', ',')}
            </p>
          </div>
          <button
            onClick={onClose}
            aria-label="Fechar"
            style={{
              background: 'transparent',
              border: 'none',
              color: 'hsl(var(--text-secondary))',
              cursor: 'pointer',
              padding: 8,
            }}
          >
            <X size={20} />
          </button>
        </div>

        <div
          style={{
            padding: '24px',
            display: 'flex',
            flexDirection: 'column',
            alignItems: 'center',
            gap: 16,
          }}
        >
          {d.pixCode && (
            <div style={caixa}>
              {d.qrCodeBase64 && (
                <img
                  src={d.qrCodeBase64}
                  alt="QR Code Pix"
                  style={{ width: 160, height: 160, marginBottom: 16 }}
                />
              )}
              <p
                style={{
                  margin: '0 0 12px',
                  fontSize: 13,
                  fontWeight: 700,
                  textAlign: 'center',
                  color: 'hsl(var(--text-main))',
                }}
              >
                Escaneie o QR Code ou copie o código Pix
              </p>
              <div style={{ display: 'flex', width: '100%', gap: 8 }}>
                <input
                  readOnly
                  value={d.pixCode}
                  aria-label="Código Pix copia e cola"
                  style={campo}
                />
                <button
                  onClick={() => copiar(d.pixCode!, 'Código Pix copiado!')}
                  style={botaoEscuro}
                >
                  Copiar
                </button>
              </div>
            </div>
          )}

          {d.boletoBarcode && (
            <div style={caixa}>
              <p
                style={{
                  margin: '0 0 12px',
                  fontSize: 13,
                  fontWeight: 700,
                  textAlign: 'center',
                  color: 'hsl(var(--text-main))',
                }}
              >
                Linha digitável do boleto
              </p>
              <div
                style={{
                  display: 'flex',
                  width: '100%',
                  gap: 8,
                  marginBottom: d.boletoPdf ? 16 : 0,
                }}
              >
                <input
                  readOnly
                  value={d.boletoBarcode}
                  aria-label="Linha digitável do boleto"
                  style={campo}
                />
                <button
                  onClick={() => copiar(d.boletoBarcode!, 'Linha digitável copiada!')}
                  style={botaoEscuro}
                >
                  Copiar
                </button>
              </div>
              {d.boletoPdf && (
                <button
                  onClick={() => window.open(d.boletoPdf, '_blank', 'noopener,noreferrer')}
                  style={{
                    ...botaoVerde,
                    background: 'transparent',
                    border: '1px solid hsl(var(--border))',
                    color: 'hsl(var(--text-main))',
                    fontWeight: 600,
                  }}
                >
                  Abrir o boleto em PDF
                </button>
              )}
            </div>
          )}

          {d.checkoutUrl && (
            <div style={{ ...caixa, gap: 12 }}>
              <ShieldCheck size={32} color="#10b981" />
              <p
                style={{
                  margin: 0,
                  fontSize: 13,
                  textAlign: 'center',
                  color: 'hsl(var(--text-main))',
                }}
              >
                {d.type === 'cartao'
                  ? 'Você vai digitar o cartão na página segura do banco emissor do pagamento. A Tauze não recebe nem guarda o número do cartão.'
                  : 'Abra a página segura de pagamento para concluir.'}
              </p>
              <button
                onClick={() => window.open(d.checkoutUrl, '_blank', 'noopener,noreferrer')}
                style={botaoVerde}
              >
                <ExternalLink size={16} />{' '}
                {d.type === 'cartao' ? 'Pagar com cartão' : 'Abrir página de pagamento'}
              </button>
            </div>
          )}

          {!d.pixCode && !d.boletoBarcode && !d.checkoutUrl && (
            <p
              style={{
                margin: 0,
                fontSize: 13,
                textAlign: 'center',
                color: 'hsl(var(--text-secondary))',
              }}
            >
              Não consegui mostrar o pagamento desta fatura. Feche e tente de novo.
            </p>
          )}

          <p
            style={{
              margin: 0,
              fontSize: 12,
              textAlign: 'center',
              color: 'hsl(var(--text-secondary))',
            }}
          >
            Assim que o pagamento for confirmado, sua assinatura é atualizada sozinha.
          </p>
        </div>
      </motion.div>
    </div>,
    document.body
  );
};
