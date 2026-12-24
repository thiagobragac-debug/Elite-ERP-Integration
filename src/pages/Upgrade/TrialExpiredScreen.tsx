import React, { useEffect, useState } from 'react';
import { supabase } from '../../lib/supabase';
import { nomeExibidoDoPlano } from '../../utils/nomePlano';
import toast from 'react-hot-toast';
import { Lock, Shield, TrendingUp, CheckCircle, ArrowRight } from 'lucide-react';
import { useNavigate } from 'react-router-dom';
import { useTenantCore } from '../../contexts/TenantContext';
import { useSystemSettings } from '../../contexts/SystemSettingsContext';
import { exportarTodosOsDados } from '../../utils/cobrancaCliente';
import '../../components/Billing/cobranca.css';

interface TrialExpiredScreenProps {
  /** "Só consultar meus dados": fecha o muro nesta sessão (o servidor já deixa só leitura). */
  onConsultar?: () => void;
}

export const TrialExpiredScreen: React.FC<TrialExpiredScreenProps> = ({ onConsultar }) => {
  const navigate = useNavigate();
  const { tenant } = useTenantCore();
  const { settings } = useSystemSettings();
  const nomeDoSistema = settings.system_name || 'o sistema';
  const [exportando, setExportando] = useState(false);
  const [planoSugerido, setPlanoSugerido] = useState<string | null>(null);

  // Plano que o cliente escolheu no cadastro (settings.plano_preferido) ou, na falta, o recomendado.
  useEffect(() => {
    let vivo = true;
    void (async () => {
      const preferido = (tenant?.settings as { plano_preferido?: string } | undefined)
        ?.plano_preferido;
      const { data } = await supabase.from('saas_plans').select('name, settings');
      if (!vivo || !data) {
        return;
      }
      const achou =
        data.find((p: { name: string }) => p.name === preferido) ??
        data.find(
          (p: { settings?: { isRecommended?: boolean } }) => p.settings?.isRecommended === true
        );
      setPlanoSugerido(achou ? (achou as { name: string }).name : null);
    })();
    return () => {
      vivo = false;
    };
  }, [tenant?.settings]);

  // SAAS-10: os dados são do cliente mesmo com o teste vencido.
  const baixarMeusDados = async () => {
    if (!tenant?.id) {
      return;
    }
    setExportando(true);
    try {
      const r = await exportarTodosOsDados(tenant.id);
      toast.success('Seus dados estão prontos. O download começou.');
      const a = document.createElement('a');
      a.href = r.url;
      a.rel = 'noopener';
      a.download = 'meus-dados-tauze.zip';
      document.body.appendChild(a);
      a.click();
      a.remove();
    } catch (e: any) {
      toast.error(e?.message || 'Não foi possível gerar a exportação agora.');
    } finally {
      setExportando(false);
    }
  };

  const handleUpgrade = () => {
    navigate('/admin/assinatura');
  };

  return (
    <main className="cob-pagina">
      <div className="cob-cartao largo">
        <section>
          <div className="cob-icone">
            <Lock size={28} aria-hidden="true" />
          </div>
          <h1>Seu teste grátis terminou</h1>
          <p>
            Seus dados estão guardados: você continua podendo consultar tudo de{' '}
            <strong>{tenant?.nome}</strong>. Para voltar a lançar, escolha um plano.
          </p>
          <div className="cob-acoes">
            <button type="button" className="primary-btn" onClick={handleUpgrade}>
              {planoSugerido
                ? `Ver planos (sugerido: ${nomeExibidoDoPlano(planoSugerido)})`
                : 'Ver planos'}
              <ArrowRight size={18} aria-hidden="true" />
            </button>
            {onConsultar && (
              <button type="button" className="glass-btn secondary" onClick={onConsultar}>
                Só consultar meus dados
              </button>
            )}
            <button
              type="button"
              className="glass-btn secondary"
              onClick={baixarMeusDados}
              disabled={exportando}
            >
              {exportando ? 'Preparando o arquivo…' : 'Baixar todos os meus dados'}
            </button>
          </div>
          <p className="cob-nota">
            Pagamento seguro pelo {nomeDoSistema}. Cancelamento fácil a qualquer momento.
          </p>
        </section>

        <section>
          <h2 className="menor">O que você ganha ao assinar</h2>
          <ul className="cob-lista">
            <li>
              <CheckCircle size={20} aria-hidden="true" />
              <div>
                <strong>Módulo Financeiro e DRE</strong>
                <p>Visão total sobre custos por arroba, DRE e previsibilidade de caixa.</p>
              </div>
            </li>
            <li>
              <Shield size={20} aria-hidden="true" />
              <div>
                <strong>Gestão Multiempresa</strong>
                <p>Controle várias fazendas ou unidades em um único painel.</p>
              </div>
            </li>
            <li>
              <TrendingUp size={20} aria-hidden="true" />
              <div>
                <strong>Inteligência de Mercado</strong>
                <p>
                  Acompanhe os indicadores do boi gordo e do bezerro para fechar os melhores
                  negócios.
                </p>
              </div>
            </li>
          </ul>
        </section>
      </div>
    </main>
  );
};
