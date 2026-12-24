import React, { useEffect, useState } from 'react';
import { createPortal } from 'react-dom';
import { motion, AnimatePresence } from 'framer-motion';
import { X, Receipt, CheckCircle, Clock, AlertCircle, FileText, Printer } from 'lucide-react';
import { supabase } from '../../../lib/supabase';
import { useTenantCore } from '../../../contexts/TenantContext';
import { numeroDaFatura, situacaoDaFatura } from './reciboFatura';
import '../../../components/Billing/cobranca.css';

interface InvoiceReceiptModalProps {
  isOpen: boolean;
  onClose: () => void;
  invoice: any;
}

const formatCurrency = (val: number) =>
  new Intl.NumberFormat('pt-BR', { style: 'currency', currency: 'BRL' }).format(val || 0);

const formatDate = (dateStr?: string | null) => {
  if (!dateStr) {
    return '—';
  }
  // "AAAA-MM-DD" é data de calendário: não passa por fuso (senão volta um dia)
  const so = /^\d{4}-\d{2}-\d{2}$/.test(dateStr);
  return (so ? new Date(`${dateStr}T12:00:00`) : new Date(dateStr)).toLocaleDateString('pt-BR');
};

interface Prestador {
  empresa_razao_social?: string | null;
  empresa_cnpj?: string | null;
  empresa_endereco?: string | null;
}

export const InvoiceReceiptModal: React.FC<InvoiceReceiptModalProps> = ({
  isOpen,
  onClose,
  invoice,
}) => {
  const { tenant } = useTenantCore();
  const [prestador, setPrestador] = useState<Prestador>({});

  useEffect(() => {
    if (!isOpen) {
      return;
    }
    let vivo = true;
    void (async () => {
      const { data } = await supabase
        .from('system_settings')
        .select('empresa_razao_social, empresa_cnpj, empresa_endereco')
        .limit(1)
        .maybeSingle();
      if (vivo && data) {
        setPrestador(data as Prestador);
      }
    })();
    return () => {
      vivo = false;
    };
  }, [isOpen]);

  if (!isOpen || !invoice) {
    return null;
  }

  const situacao = situacaoDaFatura(invoice.status);
  const isPaid = situacao === 'pago';
  const isOverdue = situacao === 'atrasado';
  const isPending = situacao === 'pendente';
  const t = tenant as unknown as {
    nome?: string;
    /** Coluna real de tenants (CPF/CNPJ dos dados de cobrança). */
    document?: string;
    documento?: string;
    settings?: { documento?: string };
  };
  const documentoTomador = t?.document || t?.documento || t?.settings?.documento || '—';

  return createPortal(
    <AnimatePresence>
      <style key="recibo-estilo-impressao">{`
        @media print {
          body > *:not(.recibo-portal) { display: none !important; }
          .recibo-portal { position: static !important; display: block !important; }
          .recibo-portal .recibo-folha { max-height: none !important; box-shadow: none !important; border: 0 !important; background: #fff !important; color: #000 !important; }
          .recibo-portal .recibo-folha * { color: #000 !important; background: transparent !important; border-color: #999 !important; }
          .recibo-sem-impressao { display: none !important; }
        }
      `}</style>
      <div
        key="recibo-portal"
        className="recibo-portal"
        role="dialog"
        aria-modal="true"
        aria-label="Recibo de pagamento"
      >
        <motion.div
          className="recibo-fundo recibo-sem-impressao"
          initial={{ opacity: 0 }}
          animate={{ opacity: 1 }}
          exit={{ opacity: 0 }}
          onClick={onClose}
        />

        <motion.div
          className="recibo-folha"
          initial={{ opacity: 0, scale: 0.95, y: 20 }}
          animate={{ opacity: 1, scale: 1, y: 0 }}
          exit={{ opacity: 0, scale: 0.95, y: 20 }}
        >
          <div className="recibo-topo">
            <div>
              <Receipt size={22} aria-hidden="true" />
              <div>
                <h3>Recibo de pagamento</h3>
                <p className="recibo-rotulo">Fatura nº {numeroDaFatura(invoice)}</p>
              </div>
            </div>
            <button
              onClick={onClose}
              aria-label="Fechar"
              className="recibo-fechar recibo-sem-impressao"
            >
              <X size={20} />
            </button>
          </div>

          <div className="recibo-corpo">
            <div
              className={`recibo-situacao ${isPaid ? 'pago' : isOverdue ? 'atrasado' : 'pendente'}`}
            >
              {isPaid && <CheckCircle size={24} />}
              {isOverdue && <AlertCircle size={24} />}
              {isPending && <Clock size={24} />}
              <div>
                <strong>
                  {isPaid ? 'Fatura paga' : isOverdue ? 'Fatura atrasada' : 'Fatura pendente'}
                </strong>
                <p>
                  {isPaid
                    ? `Pagamento confirmado em ${formatDate(invoice.paid_at || invoice.updated_at)}`
                    : `Vencimento em ${formatDate(invoice.due_date)}`}
                </p>
              </div>
            </div>

            <div className="recibo-partes">
              <div>
                <p className="recibo-rotulo">Prestador</p>
                <p>{prestador.empresa_razao_social || 'Dados da empresa não informados'}</p>
                <p>{prestador.empresa_cnpj || ''}</p>
                <p>{prestador.empresa_endereco || ''}</p>
              </div>
              <div>
                <p className="recibo-rotulo">Tomador</p>
                <p>{t?.nome || '—'}</p>
                <p>CPF/CNPJ: {documentoTomador}</p>
              </div>
            </div>

            <div>
              <p className="recibo-rotulo">Discriminação</p>
              <div className="recibo-valores">
                <div>
                  <div>
                    <p>{invoice.plan_name || 'Plano Base'}</p>
                    <p className="recibo-rotulo">Assinatura (inclui adicionais consolidados)</p>
                  </div>
                  <span>
                    {formatCurrency(Number(invoice.amount) + Number(invoice.discount_amount || 0))}
                  </span>
                </div>
                {Number(invoice.discount_amount) > 0 && (
                  <div>
                    <p>Desconto da campanha</p>
                    <span>− {formatCurrency(Number(invoice.discount_amount))}</span>
                  </div>
                )}
                <div className="recibo-total">
                  <span>Total</span>
                  <span>{formatCurrency(invoice.amount)}</span>
                </div>
              </div>
            </div>

            <div className="recibo-partes">
              <div>
                <p className="recibo-rotulo">Forma de pagamento</p>
                <p>{invoice.forma || invoice.gateway || 'Automático'}</p>
              </div>
              <div>
                <p className="recibo-rotulo">ID da transação</p>
                <p>{invoice.id}</p>
              </div>
            </div>
            <p className="recibo-rotulo">
              Recibo de pagamento — não substitui a nota fiscal de serviço.
              {invoice.nfse_url ? (
                <>
                  {' '}
                  <a href={invoice.nfse_url} target="_blank" rel="noreferrer">
                    Nota fiscal{invoice.nfse_numero ? ` nº ${invoice.nfse_numero}` : ''}
                  </a>
                </>
              ) : null}
            </p>
          </div>

          <div className="recibo-rodape recibo-sem-impressao">
            {invoice.payment_link && !isPaid && (
              <a
                href={invoice.payment_link}
                target="_blank"
                rel="noreferrer"
                className="primary-btn"
              >
                Pagar agora <FileText size={16} />
              </a>
            )}
            <button onClick={() => window.print()} className="glass-btn secondary">
              <Printer size={16} /> Imprimir / salvar PDF
            </button>
            <button onClick={onClose} className="glass-btn secondary">
              Fechar
            </button>
          </div>
        </motion.div>
      </div>
    </AnimatePresence>,
    document.body
  );
};
