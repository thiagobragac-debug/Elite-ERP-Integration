import React, { useCallback, useEffect, useState } from 'react';
import { motion } from 'framer-motion';
import { Activity, RefreshCw, ShieldCheck } from 'lucide-react';
import { supabase } from '../../../../lib/supabase';
import { FonteCotacoesCard } from './FonteCotacoesCard';

// SAAS-20: "Estado da plataforma" só mostra o que existe de fato (cobrança diária, webhooks, faturas) e o teste
// real dos gateways. Os botões de reiniciar/limpar cache/migrações eram simulados e foram removidos.

interface EstadoPlataforma {
  cobranca_diaria: {
    status?: string;
    start_time?: string;
    end_time?: string;
    mensagem?: string;
  } | null;
  ultimos_webhooks: Array<{
    gateway: string;
    tipo: string;
    resultado: string;
    received_at: string;
  }>;
  faturas_por_status: Record<string, number>;
}

interface HealthTabProps {
  remediationStates?: Record<string, 'idle' | 'loading' | 'success'>;
  handleTestGateways?: () => void;
}

const dataHora = (v?: string | null) => (v ? new Date(v).toLocaleString('pt-BR') : '—');

export const HealthTab: React.FC<HealthTabProps> = ({ remediationStates, handleTestGateways }) => {
  const [estado, setEstado] = useState<EstadoPlataforma | null>(null);
  const [erro, setErro] = useState<string | null>(null);
  const [carregando, setCarregando] = useState(false);

  const carregar = useCallback(async () => {
    setCarregando(true);
    setErro(null);
    const { data, error } = await supabase.rpc('saas_estado_plataforma');
    setCarregando(false);
    if (error) {
      setErro('Não foi possível ler o estado da plataforma agora.');
      return;
    }
    setEstado(data as EstadoPlataforma);
  }, []);

  useEffect(() => {
    queueMicrotask(() => void carregar());
  }, [carregar]);

  const job = estado?.cobranca_diaria;
  const testando = remediationStates?.gateways === 'loading';

  return (
    <motion.div
      key="health"
      initial={{ opacity: 0, y: 15 }}
      animate={{ opacity: 1, y: 0 }}
      exit={{ opacity: 0, y: -15 }}
      transition={{ duration: 0.3 }}
      className="saas-view-premium"
    >
      <div className="infra-header-premium glassmorphism-card">
        <div>
          <h3 className="section-title-premium">Estado da plataforma</h3>
          <p className="section-subtitle-premium">
            Cobrança diária, últimos avisos dos gateways e situação das faturas. Tudo lido do banco.
          </p>
        </div>
        <div style={{ display: 'flex', gap: 8 }}>
          <button
            type="button"
            className="glass-btn secondary"
            onClick={() => void carregar()}
            disabled={carregando}
          >
            <RefreshCw size={14} /> {carregando ? 'Atualizando…' : 'Atualizar'}
          </button>
          {handleTestGateways && (
            <button
              type="button"
              className="glass-btn secondary"
              onClick={handleTestGateways}
              disabled={testando}
            >
              <ShieldCheck size={14} /> {testando ? 'Testando…' : 'Testar conexão dos gateways'}
            </button>
          )}
        </div>
      </div>

      {erro && <p style={{ color: '#ef4444' }}>{erro}</p>}

      <FonteCotacoesCard />

      {estado && (
        <div className="glassmorphism-card" style={{ padding: 20, display: 'grid', gap: 18 }}>
          <section>
            <h4 style={{ display: 'flex', gap: 8, alignItems: 'center' }}>
              <Activity size={16} /> Cobrança diária
            </h4>
            {job ? (
              <p style={{ margin: 0 }}>
                Última execução: <strong>{job.status}</strong> em {dataHora(job.start_time)}
                {job.mensagem ? ` — ${job.mensagem}` : ''}
              </p>
            ) : (
              <p style={{ margin: 0 }}>Nenhuma execução registrada.</p>
            )}
          </section>
          <section>
            <h4>Faturas por situação</h4>
            <p style={{ margin: 0 }}>
              {Object.keys(estado.faturas_por_status).length === 0
                ? 'Sem faturas.'
                : Object.entries(estado.faturas_por_status)
                    .map(([s, n]) => `${s}: ${n}`)
                    .join(' · ')}
            </p>
          </section>
          <section>
            <h4>Últimos avisos dos gateways (webhooks)</h4>
            {estado.ultimos_webhooks.length === 0 ? (
              <p style={{ margin: 0 }}>Nenhum aviso recebido ainda.</p>
            ) : (
              <ul style={{ margin: 0, paddingLeft: 18 }}>
                {estado.ultimos_webhooks.map((h, i) => (
                  <li key={`${h.received_at}-${i}`}>
                    {dataHora(h.received_at)} — {h.gateway} · {h.tipo} · {h.resultado}
                  </li>
                ))}
              </ul>
            )}
          </section>
        </div>
      )}
    </motion.div>
  );
};
