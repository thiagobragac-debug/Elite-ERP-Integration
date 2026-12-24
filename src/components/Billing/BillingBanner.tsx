import React from 'react';
import { AlertCircle, CreditCard, Lock, ArrowRight, Eye } from 'lucide-react';
import { useNavigate } from 'react-router-dom';
import { useSystemSettings } from '../../contexts/SystemSettingsContext';
import { useAuth } from '../../contexts/AuthContext';
import { confirmarSaida } from '../../lib/sairDaConta';
import './cobranca.css';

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
        className="cob-bloqueio"
      >
        <div className="cob-cartao">
          <div className="cob-icone">
            <Lock size={32} aria-hidden="true" />
          </div>
          <h2>Acesso suspenso</h2>
          <p>
            {porAtraso
              ? 'A mensalidade da sua assinatura está em atraso e o acesso foi suspenso. Seus dados estão guardados. Pague a fatura em aberto para voltar a usar o sistema.'
              : 'O acesso desta conta foi suspenso pela administração da plataforma. Seus dados estão guardados. Fale com o financeiro para regularizar.'}
          </p>
          <div className="cob-acoes">
            <button type="button" onClick={() => navigate(ROTA_FATURAS)} className="primary-btn">
              <CreditCard size={20} />
              Ver faturas e regularizar
            </button>
            <button type="button" onClick={abrirFinanceiro} className="glass-btn secondary">
              Falar com o financeiro
            </button>
            <button
              type="button"
              onClick={() => void confirmarSaida().then((sair) => (sair ? logout() : undefined))}
              className="glass-btn secondary"
            >
              Sair da conta
            </button>
          </div>
        </div>
      </div>
    );
  }

  if (status === 'cancelled') {
    return (
      <div className="cob-faixa">
        <div className="cob-faixa-texto">
          <Eye size={18} aria-hidden="true" />
          <div>
            <strong>Assinatura cancelada</strong>
            <p>
              Sua conta está só para consulta e para baixar seus dados. Para voltar a lançar,
              escolha um plano.
            </p>
          </div>
        </div>
        <button
          type="button"
          onClick={() => navigate('/admin/assinatura')}
          className="cob-faixa-botao"
        >
          Voltar a assinar
          <ArrowRight size={14} />
        </button>
      </div>
    );
  }

  if (status === 'readonly') {
    return (
      <div className="cob-faixa consulta">
        <div className="cob-faixa-texto">
          <Eye size={18} aria-hidden="true" />
          <div>
            <strong>Modo consulta</strong>
            <p>
              {daysOverdue > 0
                ? `Sua assinatura está com ${diasTexto(daysOverdue)} de atraso. Você consulta tudo, mas não consegue lançar nada até pagar.`
                : 'Sua assinatura está em modo consulta: você vê tudo, mas não consegue lançar nada.'}
            </p>
          </div>
        </div>
        <button type="button" onClick={() => navigate(ROTA_FATURAS)} className="cob-faixa-botao">
          Pagar agora
          <ArrowRight size={14} />
        </button>
      </div>
    );
  }

  return (
    <div className="cob-faixa vencida">
      <div className="cob-faixa-texto">
        <AlertCircle size={18} aria-hidden="true" />
        <div>
          <strong>Pagamento pendente</strong>
          <p>
            Sua mensalidade venceu há {diasTexto(daysOverdue)}. Pague para não ficar só em modo
            consulta.
          </p>
        </div>
      </div>
      <button type="button" onClick={() => navigate(ROTA_FATURAS)} className="cob-faixa-botao">
        Pagar agora
        <ArrowRight size={14} />
      </button>
    </div>
  );
};
