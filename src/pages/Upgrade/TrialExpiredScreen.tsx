import React, { useEffect, useState } from 'react';
import { supabase } from '../../lib/supabase';
import { nomeExibidoDoPlano } from '../../utils/nomePlano';
import toast from 'react-hot-toast';
import { motion } from 'framer-motion';
import { Lock, Zap, Shield, TrendingUp, CheckCircle, ArrowRight } from 'lucide-react';
import { useNavigate } from 'react-router-dom';
import { useTenantCore } from '../../contexts/TenantContext';
import { useSystemSettings } from '../../contexts/SystemSettingsContext';
import { exportarTodosOsDados } from '../../utils/cobrancaCliente';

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
    <div className="min-h-screen w-full flex items-center justify-center bg-slate-950 p-6 relative overflow-hidden font-sans">
      {/* Background Decorativo Glassmorphism */}
      <div className="absolute inset-0 overflow-hidden pointer-events-none">
        <div className="absolute top-[-10%] left-[-10%] w-[40%] h-[40%] bg-emerald-500/10 blur-[120px] rounded-full" />
        <div className="absolute bottom-[-10%] right-[-10%] w-[40%] h-[40%] bg-indigo-500/10 blur-[120px] rounded-full" />
      </div>

      <motion.div
        initial={{ opacity: 0, y: 20 }}
        animate={{ opacity: 1, y: 0 }}
        transition={{ duration: 0.5 }}
        className="relative z-10 w-full max-w-4xl grid grid-cols-1 md:grid-cols-2 gap-0 bg-slate-900/60 backdrop-blur-xl border border-slate-800 rounded-2xl overflow-hidden shadow-2xl"
      >
        {/* Painel Esquerdo - Ação e Marketing */}
        <div className="p-10 flex flex-col justify-center border-r border-slate-800">
          <div className="w-14 h-14 bg-red-500/20 text-red-400 rounded-2xl flex items-center justify-center mb-6 border border-red-500/30">
            <Lock size={28} />
          </div>

          <h1 className="text-3xl font-bold text-slate-100 mb-3 tracking-tight">
            Seu teste grátis terminou
          </h1>
          <p className="text-slate-400 mb-8 text-lg leading-relaxed">
            Seu teste grátis de 14 dias terminou. Seus dados estão guardados: você continua podendo
            consultar tudo de <strong>{tenant?.nome}</strong>. Para voltar a lançar, escolha um
            plano.
          </p>

          <button
            onClick={handleUpgrade}
            className="group relative flex items-center justify-center gap-3 w-full bg-emerald-500 hover:bg-emerald-400 text-slate-950 font-bold text-lg py-4 px-6 rounded-xl transition-all duration-200 shadow-[0_0_20px_rgba(16,185,129,0.3)] hover:shadow-[0_0_30px_rgba(16,185,129,0.5)]"
          >
            <Zap size={20} className="text-slate-900 fill-slate-900" />
            {planoSugerido
              ? `Ver planos (sugerido: ${nomeExibidoDoPlano(planoSugerido)})`
              : 'Ver planos'}
            <ArrowRight size={20} className="group-hover:translate-x-1 transition-transform" />
          </button>

          {onConsultar && (
            <button
              type="button"
              onClick={onConsultar}
              className="mt-3 w-full py-3 px-6 rounded-xl border border-slate-700 text-slate-300 font-semibold hover:bg-slate-800 transition-colors"
            >
              Só consultar meus dados
            </button>
          )}

          <button
            type="button"
            onClick={baixarMeusDados}
            disabled={exportando}
            className="mt-3 w-full py-3 px-6 rounded-xl border border-slate-700 text-slate-300 font-semibold hover:bg-slate-800 transition-colors disabled:opacity-60"
          >
            {exportando ? 'Preparando o arquivo…' : 'Baixar todos os meus dados'}
          </button>

          <div className="mt-6 text-sm text-slate-500 text-center">
            Pagamento seguro pelo {nomeDoSistema}. Cancelamento fácil a qualquer momento.
          </div>
        </div>

        {/* Painel Direito - Benefícios do Upgrade */}
        <div className="p-10 bg-slate-950/40 flex flex-col justify-center relative">
          <h2 className="text-xl font-semibold text-slate-200 mb-6 flex items-center gap-2">
            O que você ganha ao assinar:
          </h2>

          <div className="space-y-6">
            <div className="flex gap-4">
              <div className="mt-1 flex-shrink-0 text-emerald-400">
                <CheckCircle size={20} />
              </div>
              <div>
                <h3 className="font-semibold text-slate-200">Módulo Financeiro e DRE</h3>
                <p className="text-sm text-slate-400 mt-1">
                  Visão total sobre custos por arroba, DRE agrícola e previsibilidade de caixa.
                </p>
              </div>
            </div>

            <div className="flex gap-4">
              <div className="mt-1 flex-shrink-0 text-emerald-400">
                <Shield size={20} />
              </div>
              <div>
                <h3 className="font-semibold text-slate-200">Gestão Multiempresa</h3>
                <p className="text-sm text-slate-400 mt-1">
                  Controle múltiplas fazendas ou unidades em um único painel centralizado.
                </p>
              </div>
            </div>

            <div className="flex gap-4">
              <div className="mt-1 flex-shrink-0 text-emerald-400">
                <TrendingUp size={20} />
              </div>
              <div>
                <h3 className="font-semibold text-slate-200">Inteligência de Mercado (Cepea)</h3>
                <p className="text-sm text-slate-400 mt-1">
                  Acompanhe as cotações ao vivo do bezerro e boi gordo para fechar os melhores
                  negócios.
                </p>
              </div>
            </div>
          </div>
        </div>
      </motion.div>
    </div>
  );
};
