import React from 'react';
import { motion } from 'framer-motion';
import { Zap, Activity, Users, ShieldCheck, DollarSign } from 'lucide-react';
import { TauzeStatCard } from '../../../../components/Cards/TauzeStatCard';
import { EmptyState } from '../../../../components/Feedback/EmptyState';

interface OverviewTabProps {
  kpis: {
    mrr: number;
    totalTenants: number;
    totalUsers: number;
    health: number;
  };
  alertsFeed: any[];
  remediationStates: any;
  handleTestGateways: () => void;
}

export const OverviewTab: React.FC<OverviewTabProps> = ({
  kpis,
  alertsFeed,
  remediationStates,
  handleTestGateways,
}) => {
  // Melhoria 14: estado de confirmação para ações críticas de infra
  const [pendingAction, setPendingAction] = React.useState<null | 'gateways'>(null);

  const executeWithConfirm = (action: 'gateways', handler: () => void) => {
    if (pendingAction === action) {
      // Segunda clicada → confirma e executa
      handler();
      setPendingAction(null);
    } else {
      // Primeira clicada → entra em modo de confirmação
      setPendingAction(action);
      // Auto-cancela após 5s
      setTimeout(() => setPendingAction((prev) => (prev === action ? null : prev)), 5000);
    }
  };

  return (
    <motion.div
      key="overview"
      initial={{ opacity: 0, y: 10 }}
      animate={{ opacity: 1, y: 0 }}
      exit={{ opacity: 0, y: -10 }}
      className="saas-view"
    >
      {/* KPI Grid */}
      <div className="next-gen-kpi-grid">
        <TauzeStatCard
          label="Receita Mensal (MRR)"
          value={`R$ ${kpis.mrr.toLocaleString('pt-BR', { minimumFractionDigits: 2 })}`}
          icon={DollarSign}
          color="#10b981"
          trend="neutral"
          change="Receita recorrente do mês"
          periodLabel="Mês Atual"
        />
        <TauzeStatCard
          label="Inadimplência"
          value={`R$ ${(kpis as any).inadimplencia?.toLocaleString('pt-BR', { minimumFractionDigits: 2 }) || '0,00'}`}
          icon={Activity}
          color="#ef4444"
          trend="down"
          change="Faturas vencidas"
          periodLabel="Ativo"
        />
        <TauzeStatCard
          label="Novos Clientes (Mês)"
          value={((kpis as any).newTenantsThisMonth || 0).toString()}
          icon={Users}
          color="#6366f1"
          trend="neutral"
          change="Entraram neste mês"
          periodLabel="Mês Atual"
        />
        <TauzeStatCard
          label="Clientes na Base"
          value={kpis.totalTenants.toString()}
          icon={ShieldCheck}
          color="#3b82f6"
          trend="neutral"
          change={`${kpis.health.toLocaleString('pt-BR')}% ativos`}
          periodLabel="Total"
        />
      </div>

      {/* Executive Flight Deck Banner */}
      <div className="executive-flight-banner-premium">
        <div style={{ display: 'flex', alignItems: 'center', gap: '20px' }}>
          <div className="flight-icon-glow">
            <Zap size={24} className="text-brand animate-pulse" />
          </div>
          <div>
            <h3
              style={{
                margin: 0,
                fontSize: '16px',
                fontWeight: '800',
                color: 'hsl(var(--text-main))',
              }}
            >
              Painel de Controle Executivo
            </h3>
            <p
              style={{
                margin: '4px 0 0',
                fontSize: '11px',
                color: 'hsl(var(--text-muted))',
                fontWeight: '600',
              }}
            >
              Receita, inadimplência e alertas lidos do banco. O estado da plataforma está na aba
              Saúde.
            </p>
          </div>
        </div>
      </div>

      {/* Ecosystem Alerts Feed */}
      <div style={{ marginBottom: '32px' }}>
        <h4
          style={{
            margin: '0 0 16px 8px',
            fontSize: '12px',
            fontWeight: '700',
            color: 'hsl(var(--text-muted))',
          }}
        >
          Alertas Críticos do Ecossistema
        </h4>
        <div className="executive-alerts-grid-premium">
          {alertsFeed.length === 0 ? (
            <EmptyState
              title="Nenhum alerta crítico"
              description="O ecossistema está operando normalmente. Nenhum alerta registrado no momento."
              icon={ShieldCheck}
            />
          ) : (
            alertsFeed.map((alertItem) => (
              <div key={alertItem.id} className={`alert-card-premium ${alertItem.type}`}>
                <div className="alert-card-header">
                  <span className="alert-title">{alertItem.title}</span>
                  <span className="alert-time">{alertItem.time}</span>
                </div>
                <p className="alert-desc">{alertItem.desc}</p>
              </div>
            ))
          )}
        </div>
      </div>

      {/* Flight Deck Remediations & Diagnostics */}
      <div style={{ marginBottom: '32px' }}>
        <h4
          style={{
            margin: '0 0 16px 8px',
            fontSize: '12px',
            fontWeight: '700',
            color: 'hsl(var(--text-muted))',
          }}
        >
          Verificação dos gateways de pagamento
        </h4>
        <div className="remediation-console-grid-premium">
          {/* Payment Gateway Ping Testing */}
          <div className="remediation-item-card-premium">
            <div className="remediation-details">
              <div className="remediation-icon-wrapper stripe">
                <ShieldCheck
                  size={18}
                  className={remediationStates.gateways === 'loading' ? 'animate-pulse' : ''}
                />
              </div>
              <div>
                <h5>Teste de Integridade Gateway</h5>
                <p>
                  Consulta os gateways pelo servidor e mostra se cada um responde. As chaves ficam
                  no servidor.
                </p>
              </div>
            </div>
            <button
              className={`remediation-action-btn-premium ${remediationStates.gateways}`}
              onClick={() => executeWithConfirm('gateways', handleTestGateways)}
              disabled={remediationStates.gateways === 'loading'}
            >
              {remediationStates.gateways === 'loading'
                ? 'VERIFICANDO...'
                : remediationStates.gateways === 'success'
                  ? 'VERIFICADO'
                  : pendingAction === 'gateways'
                    ? 'CONFIRMAR? CLIQUE NOVAMENTE'
                    : 'TESTAR INTEGRIDADE GATEWAYS'}
            </button>
          </div>
        </div>
      </div>
    </motion.div>
  );
};
