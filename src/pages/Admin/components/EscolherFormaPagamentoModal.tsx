import React, { useEffect, useState } from 'react';
import { createPortal } from 'react-dom';
import { CreditCard, FileText, QrCode, X } from 'lucide-react';
import {
  ROTULO_FORMA,
  formasHabilitadas,
  type FormaPagamento,
} from '../../../utils/cobrancaCliente';

interface Props {
  isOpen: boolean;
  titulo: string;
  valor: number;
  carregando: boolean;
  onEscolher: (forma: FormaPagamento) => void;
  onClose: () => void;
}

const OPCOES: Array<{ forma: FormaPagamento; icone: React.ReactNode; texto: string }> = [
  {
    forma: 'pix',
    icone: <QrCode size={20} />,
    texto: 'Cai na hora. Escaneie o código ou copie e cole no app do banco.',
  },
  { forma: 'boleto', icone: <FileText size={20} />, texto: 'Compensa em até 2 dias úteis.' },
  {
    forma: 'cartao',
    icone: <CreditCard size={20} />,
    texto: 'Cobrança todo mês no cartão. Você informa os dados aqui mesmo, sem sair do sistema.',
  },
];

export const EscolherFormaPagamentoModal: React.FC<Props> = ({
  isOpen,
  titulo,
  valor,
  carregando,
  onEscolher,
  onClose,
}) => {
  // Só aparecem os meios que o dono deixou ligados (a Edge Function recusa os desligados de qualquer forma).
  const [ligadas, setLigadas] = useState<Record<FormaPagamento, boolean>>({
    pix: true,
    boleto: true,
    cartao: true,
  });
  useEffect(() => {
    if (!isOpen) {
      return;
    }
    let ativo = true;
    void formasHabilitadas().then((f) => {
      if (ativo) {
        setLigadas(f);
      }
    });
    return () => {
      ativo = false;
    };
  }, [isOpen]);
  if (!isOpen) {
    return null;
  }
  const opcoes = OPCOES.filter((o) => ligadas[o.forma]);
  return createPortal(
    <div
      role="dialog"
      aria-modal="true"
      aria-label="Escolher forma de pagamento"
      style={{
        position: 'fixed',
        inset: 0,
        zIndex: 99999,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        padding: 16,
        background: 'rgba(0,0,0,0.6)',
      }}
    >
      <div
        style={{
          width: '100%',
          maxWidth: 440,
          background: 'hsl(var(--bg-card))',
          border: '1px solid hsl(var(--border))',
          borderRadius: 20,
          overflow: 'hidden',
        }}
      >
        <div
          style={{
            padding: 24,
            display: 'flex',
            justifyContent: 'space-between',
            alignItems: 'flex-start',
          }}
        >
          <div>
            <h3
              style={{ margin: 0, fontSize: 18, fontWeight: 600, color: 'hsl(var(--text-main))' }}
            >
              Como você quer pagar?
            </h3>
            <p style={{ margin: '4px 0 0', fontSize: 14, color: 'hsl(var(--text-secondary))' }}>
              {titulo} · R$ {valor.toFixed(2).replace('.', ',')}
            </p>
          </div>
          <button
            onClick={onClose}
            aria-label="Fechar"
            style={{
              background: 'transparent',
              border: 'none',
              cursor: 'pointer',
              color: 'hsl(var(--text-secondary))',
            }}
          >
            <X size={20} />
          </button>
        </div>
        <div style={{ padding: '0 24px 24px', display: 'grid', gap: 10 }}>
          {opcoes.length === 0 && (
            <p style={{ margin: 0, fontSize: 13, color: 'hsl(var(--text-secondary))' }}>
              Nenhuma forma de pagamento está disponível no momento. Fale com o suporte.
            </p>
          )}
          {opcoes.map((o) => (
            <button
              key={o.forma}
              disabled={carregando}
              onClick={() => onEscolher(o.forma)}
              style={{
                display: 'flex',
                gap: 14,
                alignItems: 'center',
                textAlign: 'left',
                padding: 14,
                borderRadius: 12,
                border: '1px solid hsl(var(--border))',
                background: 'hsl(var(--bg-main))',
                color: 'hsl(var(--text-main))',
                cursor: carregando ? 'wait' : 'pointer',
                opacity: carregando ? 0.6 : 1,
              }}
            >
              {o.icone}
              <span>
                <strong style={{ display: 'block', fontSize: 14 }}>{ROTULO_FORMA[o.forma]}</strong>
                <span style={{ fontSize: 12, color: 'hsl(var(--text-secondary))' }}>{o.texto}</span>
              </span>
            </button>
          ))}
          {carregando && (
            <p
              style={{
                margin: 0,
                fontSize: 12,
                textAlign: 'center',
                color: 'hsl(var(--text-secondary))',
              }}
            >
              Gerando a cobrança…
            </p>
          )}
        </div>
      </div>
    </div>,
    document.body
  );
};
