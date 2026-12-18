import React, { useEffect, useState } from 'react';
import { createPortal } from 'react-dom';
import { motion, AnimatePresence } from 'framer-motion';
import { X, Receipt, CheckCircle, Clock, AlertCircle, FileText, Printer } from 'lucide-react';
import { supabase } from '../../../lib/supabase';
import { useTenantCore } from '../../../contexts/TenantContext';
import { numeroDaFatura, situacaoDaFatura } from './reciboFatura';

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
        className="recibo-portal fixed inset-0 z-[9999] flex items-center justify-center p-4 sm:p-6"
      >
        <motion.div
          className="absolute inset-0 bg-black/60 backdrop-blur-sm recibo-sem-impressao"
          initial={{ opacity: 0 }}
          animate={{ opacity: 1 }}
          exit={{ opacity: 0 }}
          onClick={onClose}
        />

        <motion.div
          className="recibo-folha relative w-full max-w-lg bg-[#0f172a] border border-slate-800 rounded-xl shadow-2xl overflow-hidden flex flex-col max-h-[90vh]"
          initial={{ opacity: 0, scale: 0.95, y: 20 }}
          animate={{ opacity: 1, scale: 1, y: 0 }}
          exit={{ opacity: 0, scale: 0.95, y: 20 }}
        >
          <div className="flex items-center justify-between px-6 py-5 border-b border-slate-800/60 bg-[#0f172a]/95 z-10 sticky top-0">
            <div className="flex items-center gap-3">
              <div className="w-10 h-10 rounded-lg bg-indigo-500/10 flex items-center justify-center border border-indigo-500/20">
                <Receipt className="text-indigo-400" size={20} />
              </div>
              <div>
                <h3 className="text-lg font-bold text-white">Recibo de pagamento</h3>
                <p className="text-sm text-slate-400">Fatura nº {numeroDaFatura(invoice)}</p>
              </div>
            </div>
            <button
              onClick={onClose}
              aria-label="Fechar"
              className="recibo-sem-impressao p-2 text-slate-400 hover:text-white hover:bg-slate-800 rounded-lg transition-colors"
            >
              <X size={20} />
            </button>
          </div>

          <div className="p-6 overflow-y-auto custom-scrollbar">
            <div
              className={`p-4 rounded-lg flex items-center gap-3 mb-6 ${
                isPaid
                  ? 'bg-emerald-500/10 border border-emerald-500/20 text-emerald-400'
                  : isOverdue
                    ? 'bg-red-500/10 border border-red-500/20 text-red-400'
                    : 'bg-amber-500/10 border border-amber-500/20 text-amber-400'
              }`}
            >
              {isPaid && <CheckCircle size={24} />}
              {isOverdue && <AlertCircle size={24} />}
              {isPending && <Clock size={24} />}
              <div>
                <p className="font-semibold text-base">
                  {isPaid ? 'Fatura paga' : isOverdue ? 'Fatura atrasada' : 'Fatura pendente'}
                </p>
                <p className="text-sm opacity-80">
                  {isPaid
                    ? `Pagamento confirmado em ${formatDate(invoice.paid_at || invoice.updated_at)}`
                    : `Vencimento em ${formatDate(invoice.due_date)}`}
                </p>
              </div>
            </div>

            <div className="grid grid-cols-1 sm:grid-cols-2 gap-4 mb-6 text-sm">
              <div className="p-4 bg-slate-900/50 rounded-lg border border-slate-800/50">
                <p className="text-xs text-slate-500 uppercase tracking-wider mb-1">Prestador</p>
                <p className="text-slate-200 font-medium">
                  {prestador.empresa_razao_social || 'Dados da empresa não informados'}
                </p>
                <p className="text-slate-400">{prestador.empresa_cnpj || ''}</p>
                <p className="text-slate-400">{prestador.empresa_endereco || ''}</p>
              </div>
              <div className="p-4 bg-slate-900/50 rounded-lg border border-slate-800/50">
                <p className="text-xs text-slate-500 uppercase tracking-wider mb-1">Tomador</p>
                <p className="text-slate-200 font-medium">{t?.nome || '—'}</p>
                <p className="text-slate-400">CPF/CNPJ: {documentoTomador}</p>
              </div>
            </div>

            <div className="bg-slate-900 rounded-xl p-5 border border-slate-800 mb-6">
              <h4 className="text-sm font-semibold text-slate-300 mb-4 uppercase tracking-wider">
                Discriminação
              </h4>
              <div className="space-y-4">
                <div className="flex justify-between items-center pb-4 border-b border-slate-800">
                  <div>
                    <p className="text-white font-medium">{invoice.plan_name || 'Plano Base'}</p>
                    <p className="text-sm text-slate-400">
                      Assinatura (inclui adicionais consolidados)
                    </p>
                  </div>
                  <span className="text-slate-300 font-medium">
                    {formatCurrency(Number(invoice.amount) + Number(invoice.discount_amount || 0))}
                  </span>
                </div>
                {Number(invoice.discount_amount) > 0 && (
                  <div className="flex justify-between items-center pb-4 border-b border-slate-800">
                    <p className="text-sm text-emerald-400">Desconto da campanha</p>
                    <span className="text-emerald-400 font-medium">
                      − {formatCurrency(Number(invoice.discount_amount))}
                    </span>
                  </div>
                )}
                <div className="flex justify-between items-center pt-2">
                  <span className="text-lg font-bold text-white">Total</span>
                  <span className="text-xl font-bold text-indigo-400">
                    {formatCurrency(invoice.amount)}
                  </span>
                </div>
              </div>
            </div>

            <div className="grid grid-cols-2 gap-4">
              <div className="p-4 bg-slate-900/50 rounded-lg border border-slate-800/50">
                <p className="text-xs text-slate-500 uppercase tracking-wider mb-1">
                  Forma de pagamento
                </p>
                <p className="text-sm text-slate-300 font-medium">
                  {invoice.forma || invoice.gateway || 'Automático'}
                </p>
              </div>
              <div className="p-4 bg-slate-900/50 rounded-lg border border-slate-800/50">
                <p className="text-xs text-slate-500 uppercase tracking-wider mb-1">
                  ID da transação
                </p>
                <p className="text-sm text-slate-300 font-medium font-mono text-ellipsis overflow-hidden">
                  {invoice.id}
                </p>
              </div>
            </div>
            <p className="text-xs text-slate-500 mt-6">
              Recibo de pagamento — não substitui a nota fiscal de serviço.
              {invoice.nfse_url ? (
                <>
                  {' '}
                  <a
                    href={invoice.nfse_url}
                    target="_blank"
                    rel="noreferrer"
                    className="underline text-indigo-400"
                  >
                    Nota fiscal{invoice.nfse_numero ? ` nº ${invoice.nfse_numero}` : ''}
                  </a>
                </>
              ) : null}
            </p>
          </div>

          <div className="recibo-sem-impressao p-4 border-t border-slate-800 bg-[#0f172a] flex justify-end gap-3 rounded-b-xl">
            {invoice.payment_link && !isPaid && (
              <a
                href={invoice.payment_link}
                target="_blank"
                rel="noreferrer"
                className="px-5 py-2.5 rounded-lg bg-indigo-500 text-white font-medium hover:bg-indigo-600 transition-colors flex items-center gap-2"
              >
                Pagar agora <FileText size={16} />
              </a>
            )}
            <button
              onClick={() => window.print()}
              className="px-5 py-2.5 rounded-lg border border-slate-700 text-slate-300 hover:bg-slate-800 transition-colors flex items-center gap-2"
            >
              <Printer size={16} /> Imprimir / salvar PDF
            </button>
            <button
              onClick={onClose}
              className="px-5 py-2.5 rounded-lg border border-slate-700 text-slate-300 hover:bg-slate-800 transition-colors"
            >
              Fechar
            </button>
          </div>
        </motion.div>
      </div>
    </AnimatePresence>,
    document.body
  );
};
