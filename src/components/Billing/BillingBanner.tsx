import React from 'react';
import { AlertCircle, CreditCard, Lock, ArrowRight, Eye } from 'lucide-react';
import { motion } from 'framer-motion';
import { useNavigate } from 'react-router-dom';
import { useSystemSettings } from '../../contexts/SystemSettingsContext';
import { useAuth } from '../../contexts/AuthContext';
import { confirmarSaida } from '../../lib/sairDaConta';

interface BillingBannerProps {
  /** warning: venceu e ainda lança · readonly: só consulta · lock: acesso suspenso · cancelled: assinatura cancelada (SAAS-10) */
  status: 'warning' | 'readonly' | 'lock' | 'cancelled';
  daysOverdue?: number;
  /** 'manual' = suspenso pela administração da plataforma; o resto é falta de pagamento */
  motivo?: string | null;
}

const ROTA_FATURAS = '/admin/assinatura?tab=invoices';

function diasTexto(dias: number): string {
  return dias === 1 ? '1 dia' : `${dias} dias`;
}

export const BillingBanner: React.FC<BillingBannerProps> = ({
  status,
  daysOverdue = 0,
  motivo,
}) => {
  const navigate = useNavigate();
  const { settings } = useSystemSettings();
  const { logout } = useAuth();

  const abrirFinanceiro = () => {
    const whatsapp = String(settings.landing_whatsapp || '').replace(/\D/g, '');
    if (whatsapp) {
      window.open(`https://wa.me/${whatsapp}`, '_blank', 'noopener,noreferrer');
    } else if (settings.landing_contact_email) {
      window.location.href = `mailto:${settings.landing_contact_email}`;
    }
  };

  if (status === 'lock') {
    const porAtraso = motivo !== 'manual';
    return (
      <div
        role="alertdialog"
        aria-modal="true"
        aria-label="Acesso suspenso"
        className="fixed inset-0 z-[99999] flex items-center justify-center bg-slate-950/90 backdrop-blur-xl p-6"
      >
        <motion.div
          initial={{ scale: 0.9, opacity: 0 }}
          animate={{ scale: 1, opacity: 1 }}
          className="w-full max-w-[500px] bg-white rounded-[32px] p-10 text-center shadow-2xl border border-slate-200"
        >
          <div className="w-20 h-20 bg-red-100 text-red-600 rounded-full flex items-center justify-center mx-auto mb-8">
            <Lock size={40} />
          </div>
          <h2 className="text-2xl font-black text-slate-900 mb-4">Acesso suspenso</h2>
          <p className="text-slate-500 font-medium mb-8 leading-relaxed">
            {porAtraso
              ? 'A mensalidade da sua assinatura está em atraso e o acesso foi suspenso. Seus dados estão guardados. Pague a fatura em aberto para voltar a usar o sistema.'
              : 'O acesso desta conta foi suspenso pela administração da plataforma. Seus dados estão guardados. Fale com o financeiro para regularizar.'}
          </p>
          <div className="flex flex-col gap-4">
            <button
              type="button"
              onClick={() => navigate(ROTA_FATURAS)}
              className="w-full bg-emerald-600 hover:bg-emerald-700 text-white font-black py-4 rounded-2xl flex items-center justify-center gap-3 transition-all shadow-lg shadow-emerald-200"
            >
              <CreditCard size={20} />
              Ver faturas e regularizar
            </button>
            <button
              type="button"
              onClick={abrirFinanceiro}
              className="w-full text-slate-500 font-bold text-sm hover:text-slate-700 transition-colors"
            >
              Falar com o financeiro
            </button>
            <button
              type="button"
              onClick={() => void confirmarSaida().then((sair) => (sair ? logout() : undefined))}
              className="w-full text-slate-400 font-bold text-xs hover:text-slate-600 transition-colors"
            >
              Sair da conta
            </button>
          </div>
        </motion.div>
      </div>
    );
  }

  if (status === 'cancelled') {
    return (
      <div className="bg-slate-800 text-white px-6 py-3 flex items-center justify-between gap-4 shadow-lg">
        <div className="flex items-center gap-4">
          <div className="w-8 h-8 bg-white/20 rounded-lg flex items-center justify-center">
            <Eye size={18} />
          </div>
          <div>
            <span className="font-black text-sm block leading-tight">Assinatura cancelada</span>
            <p className="text-sm font-bold opacity-90">
              Sua conta está só para consulta e para baixar seus dados. Para voltar a lançar,
              escolha um plano.
            </p>
          </div>
        </div>
        <button
          type="button"
          onClick={() => navigate('/admin/assinatura')}
          className="bg-white text-slate-800 px-6 py-2 rounded-xl font-black text-sm flex items-center gap-2 hover:bg-slate-100 transition-colors"
        >
          Voltar a assinar
          <ArrowRight size={14} />
        </button>
      </div>
    );
  }

  if (status === 'readonly') {
    return (
      <div className="bg-red-600 text-white px-6 py-3 flex items-center justify-between gap-4 shadow-lg">
        <div className="flex items-center gap-4">
          <div className="w-8 h-8 bg-white/20 rounded-lg flex items-center justify-center">
            <Eye size={18} />
          </div>
          <div>
            <span className="font-black text-sm block leading-tight">Modo consulta</span>
            <p className="text-sm font-bold opacity-90">
              {daysOverdue > 0
                ? `Sua assinatura está com ${diasTexto(daysOverdue)} de atraso. Você consulta tudo, mas não consegue lançar nada até pagar.`
                : 'Sua assinatura está em modo consulta: você vê tudo, mas não consegue lançar nada.'}
            </p>
          </div>
        </div>
        <button
          type="button"
          onClick={() => navigate(ROTA_FATURAS)}
          className="bg-white text-red-600 px-6 py-2 rounded-xl font-black text-sm flex items-center gap-2 hover:bg-red-50 transition-colors"
        >
          Pagar agora
          <ArrowRight size={14} />
        </button>
      </div>
    );
  }

  return (
    <div className="bg-amber-500 text-white px-6 py-3 flex items-center justify-between gap-4 shadow-lg">
      <div className="flex items-center gap-4">
        <div className="w-8 h-8 bg-white/20 rounded-lg flex items-center justify-center">
          <AlertCircle size={18} />
        </div>
        <div>
          <span className="font-black text-sm block leading-tight">Pagamento pendente</span>
          <p className="text-sm font-bold opacity-90">
            Sua mensalidade venceu há {diasTexto(daysOverdue)}. Pague para não ficar só em modo
            consulta.
          </p>
        </div>
      </div>
      <button
        type="button"
        onClick={() => navigate(ROTA_FATURAS)}
        className="bg-white text-amber-600 px-6 py-2 rounded-xl font-black text-sm flex items-center gap-2 hover:bg-amber-50 transition-colors"
      >
        Pagar agora
        <ArrowRight size={14} />
      </button>
    </div>
  );
};
