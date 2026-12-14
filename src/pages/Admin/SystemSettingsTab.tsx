import React, { useState, useEffect, useRef } from 'react';
import toast from 'react-hot-toast';
import {
  Settings,
  PieChart,
  Layout,
  Shield,
  Save,
  RefreshCw,
  Globe,
  Zap,
  Activity,
  DollarSign,
  Monitor,
  LayoutGrid,
  Lock,
  Plus,
  Check,
  X,
  TrendingUp,
  TrendingDown,
  Clock,
  Target,
  AlertCircle,
} from 'lucide-react';
import { motion, AnimatePresence, Reorder } from 'framer-motion';
import { useLocation } from 'react-router-dom';
import { useTenant } from '../../contexts/TenantContext';
import { supabase } from '../../lib/supabase';
import { logAudit } from '../../utils/audit';
import { useAuth } from '../../contexts/AuthContext';
import { useTheme } from '../../contexts/ThemeContext';
import { KPI_IDS_DISPONIVEIS } from '../Dashboard/kpiCatalog';
import { lerMetricas, salvarMetricas } from '../Dashboard/metricsStorage';

type SettingTab = 'system' | 'bi' | 'canvas' | 'governance';

interface Metric {
  id: string;
  name: string;
  cat: string;
  icon: React.ElementType;
  value: string;
  trend: string;
  isPositive: boolean;
  color: string;
}

const AVAILABLE_METRICS: Metric[] = [
  {
    id: 'gmd',
    name: 'Evolução de GMD',
    cat: 'Bovinocultura',
    icon: Activity,
    value: '0.842 kg',
    trend: '+4.2%',
    isPositive: true,
    color: '#10b981',
  },
  {
    id: 'lotacao',
    name: 'Taxa de Lotação',
    cat: 'Pastos',
    icon: PieChart,
    value: '1.42 UA/ha',
    trend: '-0.5%',
    isPositive: false,
    color: '#3b82f6',
  },
  {
    id: 'caixa',
    name: 'Fluxo de Caixa',
    cat: 'Finanças',
    icon: DollarSign,
    value: 'R$ 142k',
    trend: '+12.8%',
    isPositive: true,
    color: '#f59e0b',
  },
  {
    id: 'estoque',
    name: 'Giro de Estoque',
    cat: 'Estoque',
    icon: Settings,
    value: '4.2x',
    trend: '+1.2%',
    isPositive: true,
    color: '#6366f1',
  },
  {
    id: 'ebitda',
    name: 'Resultado do Mês',
    cat: 'Financeiro',
    icon: Zap,
    value: '24.2%',
    trend: '+0.8%',
    isPositive: true,
    color: '#8b5cf6',
  },
  {
    id: 'diesel',
    name: 'Eficiência Diesel',
    cat: 'Frota',
    icon: Activity,
    value: '12.4 L/h',
    trend: '-2.1%',
    isPositive: true,
    color: '#ef4444',
  },
  {
    id: 'mortalidade',
    name: 'Taxa Mortalidade',
    cat: 'Sanidade',
    icon: Activity,
    value: '0.8%',
    trend: '-0.1%',
    isPositive: true,
    color: '#ef4444',
  },
  {
    id: 'arroba_custo',
    name: 'Custo p/ @ Produzida',
    cat: 'Financeiro',
    icon: DollarSign,
    value: 'R$ 184,20',
    trend: '-1.5%',
    isPositive: true,
    color: '#16a34a',
  },
  {
    id: 'ecc',
    name: 'Condição Corporal (ECC)',
    cat: 'Reprodução',
    icon: Activity,
    value: '8%',
    trend: '-2%',
    isPositive: true,
    color: '#0ea5e9',
  },
  {
    id: 'valor_rebanho',
    name: 'Valor do Rebanho a Mercado',
    cat: 'Estratégico',
    icon: Zap,
    value: 'R$ 1,2 mi',
    trend: '+1.4%',
    isPositive: true,
    color: '#0891b2',
  },
  {
    id: 'prenhez',
    name: 'Taxa de Prenhez',
    cat: 'Reprodução',
    icon: Activity,
    value: '82.4%',
    trend: '+3.1%',
    isPositive: true,
    color: '#db2777',
  },
  {
    id: 'ims',
    name: 'Ingestão de Matéria Seca',
    cat: 'Nutrição',
    icon: Activity,
    value: '2.4% PV',
    trend: '+0.2%',
    isPositive: true,
    color: '#ea580c',
  },
  {
    id: 'cocho',
    name: 'Disponibilidade de Cocho',
    cat: 'Nutrição',
    icon: Layout,
    value: '94.2%',
    trend: '+1.0%',
    isPositive: true,
    color: '#0891b2',
  },
  {
    id: 'conversao_alim',
    name: 'Conversão Alimentar',
    cat: 'Nutrição',
    icon: Activity,
    value: '6.2:1',
    trend: '-2.1%',
    isPositive: true,
    color: '#10b981',
  },
  {
    id: 'produtividade_ha',
    name: 'Produtividade (@/ha/ano)',
    cat: 'Performance',
    icon: TrendingUp,
    value: '18.4 @',
    trend: '+5.2%',
    isPositive: true,
    color: '#16a34a',
  },
  {
    id: 'ciclo_engorda',
    name: 'Ciclo de Engorda',
    cat: 'Bovinocultura',
    icon: Clock,
    value: '94 dias',
    trend: '-4d',
    isPositive: true,
    color: '#3b82f6',
  },
  {
    id: 'saving_compras',
    name: 'Saving de Compras',
    cat: 'Suprimentos',
    icon: DollarSign,
    value: '12.4%',
    trend: '+1.5%',
    isPositive: true,
    color: '#10b981',
  },
  {
    id: 'lead_time',
    name: 'Lead Time Médio',
    cat: 'Suprimentos',
    icon: Clock,
    value: '4.2 dias',
    trend: '-0.5d',
    isPositive: true,
    color: '#f59e0b',
  },
  {
    id: 'acuracidade_est',
    name: 'Acuracidade Estoque',
    cat: 'Estoque',
    icon: Settings,
    value: '98.8%',
    trend: '+0.5%',
    isPositive: true,
    color: '#10b981',
  },
  {
    id: 'ruptura_est',
    name: 'Índice de Ruptura',
    cat: 'Estoque',
    icon: AlertCircle,
    value: '1.2%',
    trend: '-0.8%',
    isPositive: true,
    color: '#ef4444',
  },
  {
    id: 'manutencao_hora',
    name: 'Custo Manutenção/h',
    cat: 'Frota',
    icon: Settings,
    value: 'R$ 42,10',
    trend: '-2.5%',
    isPositive: true,
    color: '#3b82f6',
  },
  {
    id: 'disponibilidade_frota',
    name: 'Disp. de Frota',
    cat: 'Frota',
    icon: Monitor,
    value: '92.4%',
    trend: '+2.1%',
    isPositive: true,
    color: '#10b981',
  },
  {
    id: 'margem_contribuicao',
    name: 'Margem de Contrib.',
    cat: 'Financeiro',
    icon: TrendingUp,
    value: 'R$ 1.2k/animal',
    trend: '+8.4%',
    isPositive: true,
    color: '#8b5cf6',
  },
  {
    id: 'break_even',
    name: 'Break-even (@)',
    cat: 'Financeiro',
    icon: Target,
    value: 'R$ 172,40',
    trend: '-1.2%',
    isPositive: true,
    color: '#16a34a',
  },
  {
    id: 'ticket_venda',
    name: 'Ticket Médio Venda',
    cat: 'Vendas',
    icon: DollarSign,
    value: 'R$ 4.2k',
    trend: '+2.5%',
    isPositive: true,
    color: '#f59e0b',
  },
  {
    id: 'ebitda_operacional',
    name: 'EBITDA Operacional',
    cat: 'Finanças',
    icon: Zap,
    value: 'R$ 152k',
    trend: '+4.5%',
    isPositive: true,
    color: '#8b5cf6',
  },
  {
    id: 'burn_rate',
    name: 'Burn Rate / Runway',
    cat: 'Estratégico',
    icon: Activity,
    value: '14 meses',
    trend: 'Estável',
    isPositive: true,
    color: '#f59e0b',
  },
  {
    id: 'ponto_equilibrio',
    name: 'Ponto de Equilíbrio',
    cat: 'Finanças',
    icon: Target,
    value: 'R$ 280k',
    trend: '-2.1%',
    isPositive: true,
    color: '#3b82f6',
  },
  {
    id: 'checklist_logistico',
    name: 'Checklist Logístico',
    cat: 'Logística',
    icon: Check,
    value: '94%',
    trend: '+2.0%',
    isPositive: true,
    color: '#10b981',
  },
  {
    id: 'divergencia_log',
    name: 'Divergência de Frete',
    cat: 'Logística',
    icon: AlertCircle,
    value: '1.2%',
    trend: '-0.5%',
    isPositive: true,
    color: '#ef4444',
  },
  {
    id: 'carbono_estoque',
    name: 'Estoque de Carbono',
    cat: 'ESG',
    icon: Globe,
    value: '2.4t/ha',
    trend: '+0.8',
    isPositive: true,
    color: '#059669',
  },
  {
    id: 'compliance_amb',
    name: 'Compliance Ambiental',
    cat: 'ESG',
    icon: Shield,
    value: '100%',
    trend: 'Total',
    isPositive: true,
    color: '#10b981',
  },
  {
    id: 'preco_arroba',
    name: 'Cotação da @ (B3)',
    cat: 'Mercado',
    icon: TrendingUp,
    value: 'R$ 242,50',
    trend: '+1.2%',
    isPositive: true,
    color: '#8b5cf6',
  },
];

export const SystemSettingsTab: React.FC<{
  activeTab: string;
  triggerSave: number;
  onSaveStatus: (isSaving: boolean, success: boolean) => void;
}> = ({ activeTab, triggerSave, onSaveStatus }) => {
  const location = useLocation();
  const { tenant, refreshData, userProfile, refreshProfile } = useTenant();
  const { user } = useAuth();
  const { theme, toggleTheme } = useTheme();

  const handleSetTheme = (targetTheme: 'light' | 'dark') => {
    if (theme !== targetTheme) {
      toggleTheme();
    }
  };

  const [isSaving, setIsSaving] = useState(false);
  const [saveScope, setSaveScope] = useState<'global' | 'personal'>('global');
  const [saveSuccess, setSaveSuccess] = useState(false);
  const [selectedMetrics, setSelectedMetrics] = useState<string[]>(() => {
    const salvas = lerMetricas(tenant?.id, userProfile?.id);
    if (salvas) {
      return salvas;
    }
    return ['gmd', 'lotacao', 'caixa'];
  });
  const [metricTargets, setMetricTargets] = useState<any>({
    gmd: { mode: 'auto', manualValue: 1.2, autoFormula: 'Média + 15%' },
    lotacao: { mode: 'manual', manualValue: 1.5, autoFormula: 'Capacidade Nominal' },
    caixa: { mode: 'auto', manualValue: 100000, autoFormula: 'Projeção Mensal' },
  });
  const [auditLogsEnabled, setAuditLogsEnabled] = useState<boolean>(
    (tenant?.settings?.security as { auditLogsEnabled?: boolean } | undefined)?.auditLogsEnabled ??
      true
  );
  const [sidebarAlerts, setSidebarAlerts] = useState<{
    enabled: boolean;
    lotes: boolean;
    financeiro: boolean;
    sanidade: boolean;
    configuracoes: boolean;
  }>({
    enabled: true,
    lotes: true,
    financeiro: true,
    sanidade: true,
    configuracoes: true,
  });
  const [bloquearCarencia, setBloquearCarencia] = useState<boolean>(
    Boolean(tenant?.settings?.bloquear_embarque_carencia ?? false)
  );

  useEffect(() => {
    // Adia a sincronização para fora do corpo síncrono do effect (evita setState em cascata).
    queueMicrotask(() => {
      // O roteamento interno de tabs agora é controlado pelo ModuleSettings.

      // Sincronizar com o banco de dados se disponível e não houver cache local prioritário
      const dbMetrics =
        userProfile?.settings?.selected_metrics || tenant?.settings?.selected_metrics;
      if (dbMetrics && !lerMetricas(tenant?.id, userProfile?.id)) {
        setSelectedMetrics(dbMetrics as string[]);
      }

      if (tenant?.settings?.metric_targets) {
        setMetricTargets(tenant.settings.metric_targets);
      }

      const dbAlerts = (userProfile?.settings?.sidebar_alerts ||
        tenant?.settings?.sidebar_alerts) as
        | {
            enabled?: boolean;
            lotes?: boolean;
            financeiro?: boolean;
            sanidade?: boolean;
            configuracoes?: boolean;
          }
        | undefined;
      if (dbAlerts) {
        setSidebarAlerts({
          enabled: dbAlerts.enabled ?? true,
          lotes: dbAlerts.lotes ?? true,
          financeiro: dbAlerts.financeiro ?? true,
          sanidade: dbAlerts.sanidade ?? true,
          configuracoes: dbAlerts.configuracoes ?? true,
        });
      }

      if (tenant?.settings?.bloquear_embarque_carencia !== undefined) {
        setBloquearCarencia(Boolean(tenant.settings.bloquear_embarque_carencia));
      }
    });
  }, [location.pathname, tenant, userProfile]);

  useEffect(() => {
    onSaveStatus(isSaving, saveSuccess);
  }, [isSaving, saveSuccess]);

  const handleSave = async () => {
    setIsSaving(true);
    setSaveSuccess(false);

    salvarMetricas(tenant?.id, userProfile?.id, selectedMetrics);

    if (tenant?.id) {
      const table = saveScope === 'global' ? 'tenants' : 'profiles';
      const id = saveScope === 'global' ? tenant.id : user?.id;
      const targetData = saveScope === 'global' ? tenant.settings : userProfile?.settings;

      if (!id) {
        setIsSaving(false);
        return;
      }

      const updatedSettings = {
        ...(targetData || {}),
        selected_metrics: selectedMetrics,
        metric_targets: metricTargets,
        sidebar_alerts: sidebarAlerts,
        bloquear_embarque_carencia: bloquearCarencia,
        updated_at: new Date().toISOString(),
      };

      const baseQuery = supabase.from(table).update({ settings: updatedSettings }).eq('id', id);
      // 'profiles' tem tenant_id (defesa em profundidade); 'tenants' é filtrado pelo próprio id.
      const { error } = await (table === 'profiles'
        ? baseQuery.eq('tenant_id', tenant.id)
        : baseQuery);

      if (!error) {
        await logAudit({
          tenant_id: tenant.id,
          user_id: user?.id,
          action: 'UPDATE_SETTINGS',
          entity: table === 'tenants' ? 'tenant_settings' : 'profile_settings',
          entity_id: id,
          old_data: { selected_metrics: targetData?.selected_metrics },
          new_data: { selected_metrics: selectedMetrics },
        });

        if (saveScope === 'global') {
          await refreshData();
        } else {
          await refreshProfile();
        }
      } else {
        console.error('Erro ao salvar no banco:', error);
        toast.error(`Não foi possível salvar as configurações: ${error.message}`);
        setIsSaving(false);
        return;
      }
    }

    setTimeout(() => {
      setIsSaving(false);
      setSaveSuccess(true);
      setTimeout(() => setSaveSuccess(false), 3000);
    }, 1000);
  };

  // Contador compartilhado entre abas: só salva quando muda depois da montagem (antes, entrar na aba
  // com o contador > 0 regravava metas e métricas do tenant com o estado inicial).
  const triggerInicialRef = useRef(triggerSave);
  useEffect(() => {
    if (triggerSave !== triggerInicialRef.current) {
      triggerInicialRef.current = triggerSave;
      queueMicrotask(() => {
        handleSave();
      });
    }
  }, [triggerSave]);

  const handleSaveTarget = async (metric: string, config: any) => {
    setIsSaving(true);
    try {
      const settingsKey = saveScope === 'global' ? 'tenant' : 'profile';
      const targetData = saveScope === 'global' ? tenant?.settings : userProfile?.settings;

      const newSettings = {
        ...(targetData || {}),
        metric_targets: {
          ...(targetData?.metric_targets || {}),
          [metric]: config,
        },
      };

      const table = saveScope === 'global' ? 'tenants' : 'profiles';
      const id = saveScope === 'global' ? tenant?.id : userProfile?.id;

      if (!id) {
        throw new Error('ID de referência não encontrado');
      }

      const baseQuery = supabase.from(table).update({ settings: newSettings }).eq('id', id);
      const { error } = await (table === 'profiles' && tenant?.id
        ? baseQuery.eq('tenant_id', tenant.id)
        : baseQuery);

      if (error) {
        throw error;
      }

      if (saveScope === 'global') {
        await refreshData();
      } else {
        await refreshProfile();
      }

      setSaveSuccess(true);
      setTimeout(() => setSaveSuccess(false), 2000);
    } catch (err) {
      console.error('Erro ao salvar meta:', err);
    } finally {
      setIsSaving(false);
    }
  };

  // O salvamento no localStorage agora é feito apenas no handleSave para evitar sobrescritas acidentais no mount

  const toggleMetric = (id: string) => {
    setSelectedMetrics((prev) =>
      prev.includes(id) ? prev.filter((m) => m !== id) : [...prev, id]
    );
  };

  const toggleBloquearCarencia = () => setBloquearCarencia((prev) => !prev);

  const toggleAuditLogs = async () => {
    const newValue = !auditLogsEnabled;
    setAuditLogsEnabled(newValue);

    if (tenant?.id) {
      try {
        const { data: tenantData } = await supabase
          .from('tenants')
          .select('settings')
          .eq('id', tenant.id)
          .single();

        const currentSettings = tenantData?.settings || {};
        const newSettings = {
          ...currentSettings,
          security: {
            ...(currentSettings.security || {}),
            auditLogsEnabled: newValue,
          },
        };

        const { error } = await supabase
          .from('tenants')
          .update({ settings: newSettings })
          .eq('id', tenant.id);

        if (error) {
          throw error;
        }
        await refreshData();
      } catch (err) {
        console.warn('Failed to sync audit logs setting with database:', err);
        setAuditLogsEnabled(!newValue); // revert on failure
      }
    }
  };

  return (
    <div className="tab-content-wrapper animate-slide-up">
      <main className="hub-content" style={{ padding: 0 }}>
        <AnimatePresence mode="wait">
          {activeTab === 'system' && (
            <motion.div
              key="system"
              initial={{ opacity: 0, y: 10 }}
              animate={{ opacity: 1, y: 0 }}
              exit={{ opacity: 0, y: -10 }}
              className="settings-view"
            >
              <div className="settings-grid-layout">
                <section className="settings-panel">
                  <div className="panel-header">
                    <Globe size={18} />
                    <h3>Identidade & Regional</h3>
                  </div>
                  <div className="field-group">
                    <div className="tauze-field">
                      <label>Nome da Organização</label>
                      <input type="text" defaultValue="Tauze Agrobovinocultura Ltda" />
                    </div>
                    <div className="tauze-field">
                      <label>Fuso Horário Padrão</label>
                      <select defaultValue="BR">
                        <option>Brasília (GMT-3)</option>
                      </select>
                    </div>
                  </div>
                </section>

                <section className="settings-panel">
                  <div className="panel-header">
                    <Lock size={18} />
                    <h3>Segurança & Acesso</h3>
                  </div>
                  <div className="switch-list">
                    <div className="premium-switch">
                      <div className="info">
                        <span className="t">Autenticação em 2 Etapas</span>
                        <span className="d">Proteger contas administrativas.</span>
                      </div>
                      <div className="toggle-box active" />
                    </div>
                    <div className="premium-switch">
                      <div className="info">
                        <span className="t">Logs de Auditoria</span>
                        <span className="d">Rastrear todas as ações do sistema.</span>
                      </div>
                      <div
                        className={`toggle-box ${auditLogsEnabled ? 'active' : ''}`}
                        onClick={toggleAuditLogs}
                      />
                    </div>
                  </div>
                </section>

                <section className="settings-panel">
                  <div className="panel-header">
                    <Monitor size={18} />
                    <h3>Visual da Interface</h3>
                  </div>
                  <div className="appearance-grid">
                    <div
                      className={`theme-card ${theme === 'light' ? 'active' : ''}`}
                      onClick={() => handleSetTheme('light')}
                    >
                      Modo Claro (Tauze)
                    </div>
                    <div
                      className={`theme-card ${theme === 'dark' ? 'active' : ''}`}
                      onClick={() => handleSetTheme('dark')}
                    >
                      Modo Escuro (Diamond)
                    </div>
                  </div>
                </section>

                <section className="settings-panel">
                  <div className="panel-header">
                    <Monitor size={18} />
                    <h3>Alertas da Barra Lateral</h3>
                  </div>
                  <div className="switch-list">
                    <div className="premium-switch">
                      <div className="info">
                        <span className="t">Ativar Indicadores de Alertas</span>
                        <span className="d">
                          Mostrar bolinhas com contadores de pendências no menu lateral.
                        </span>
                      </div>
                      <div
                        className={`toggle-box ${sidebarAlerts.enabled ? 'active' : ''}`}
                        onClick={() =>
                          setSidebarAlerts((prev) => ({ ...prev, enabled: !prev.enabled }))
                        }
                      />
                    </div>

                    {sidebarAlerts.enabled && (
                      <div
                        style={{
                          display: 'flex',
                          flexDirection: 'column',
                          gap: '12px',
                          marginTop: '16px',
                          paddingLeft: '8px',
                        }}
                      >
                        <div style={{ display: 'flex', alignItems: 'center', gap: '10px' }}>
                          <input
                            type="checkbox"
                            id="alert-lotes"
                            checked={sidebarAlerts.lotes}
                            onChange={(e) =>
                              setSidebarAlerts((prev) => ({ ...prev, lotes: e.target.checked }))
                            }
                            style={{
                              width: '16px',
                              height: '16px',
                              accentColor: 'hsl(var(--brand))',
                              cursor: 'pointer',
                            }}
                          />
                          <label
                            htmlFor="alert-lotes"
                            style={{
                              fontSize: '13px',
                              fontWeight: 600,
                              color: 'hsl(var(--text-main))',
                              cursor: 'pointer',
                            }}
                          >
                            Alertas de Lotes Pendentes/Divergentes
                          </label>
                        </div>
                        <div style={{ display: 'flex', alignItems: 'center', gap: '10px' }}>
                          <input
                            type="checkbox"
                            id="alert-financeiro"
                            checked={sidebarAlerts.financeiro}
                            onChange={(e) =>
                              setSidebarAlerts((prev) => ({
                                ...prev,
                                financeiro: e.target.checked,
                              }))
                            }
                            style={{
                              width: '16px',
                              height: '16px',
                              accentColor: 'hsl(var(--brand))',
                              cursor: 'pointer',
                            }}
                          />
                          <label
                            htmlFor="alert-financeiro"
                            style={{
                              fontSize: '13px',
                              fontWeight: 600,
                              color: 'hsl(var(--text-main))',
                              cursor: 'pointer',
                            }}
                          >
                            Alertas de Finanças Vencidas (Pagar/Receber)
                          </label>
                        </div>
                        <div style={{ display: 'flex', alignItems: 'center', gap: '10px' }}>
                          <input
                            type="checkbox"
                            id="alert-sanidade"
                            checked={sidebarAlerts.sanidade}
                            onChange={(e) =>
                              setSidebarAlerts((prev) => ({ ...prev, sanidade: e.target.checked }))
                            }
                            style={{
                              width: '16px',
                              height: '16px',
                              accentColor: 'hsl(var(--brand))',
                              cursor: 'pointer',
                            }}
                          />
                          <label
                            htmlFor="alert-sanidade"
                            style={{
                              fontSize: '13px',
                              fontWeight: 600,
                              color: 'hsl(var(--text-main))',
                              cursor: 'pointer',
                            }}
                          >
                            Alertas de Sanidade (Carência/Quarentena)
                          </label>
                        </div>
                        <div style={{ display: 'flex', alignItems: 'center', gap: '10px' }}>
                          <input
                            type="checkbox"
                            id="alert-configuracoes"
                            checked={sidebarAlerts.configuracoes}
                            onChange={(e) =>
                              setSidebarAlerts((prev) => ({
                                ...prev,
                                configuracoes: e.target.checked,
                              }))
                            }
                            style={{
                              width: '16px',
                              height: '16px',
                              accentColor: 'hsl(var(--brand))',
                              cursor: 'pointer',
                            }}
                          />
                          <label
                            htmlFor="alert-configuracoes"
                            style={{
                              fontSize: '13px',
                              fontWeight: 600,
                              color: 'hsl(var(--text-main))',
                              cursor: 'pointer',
                            }}
                          >
                            Alertas de Faturas & Planos Vencidos
                          </label>
                        </div>
                      </div>
                    )}
                  </div>
                </section>
              </div>
            </motion.div>
          )}

          {activeTab === 'governance' && (
            <motion.div
              key="governance"
              initial={{ opacity: 0, y: 10 }}
              animate={{ opacity: 1, y: 0 }}
              exit={{ opacity: 0, y: -10 }}
              className="settings-view"
            >
              <div className="settings-grid-layout">
                <section className="settings-panel">
                  <div className="panel-header">
                    <Shield size={18} />
                    <h3>Controle de Integridade</h3>
                  </div>
                  <div className="switch-list">
                    <div className="premium-switch">
                      <div className="info">
                        <span className="t">Trava de Período Fiscal</span>
                        <span className="d">Impedir edições em registros com mais de 30 dias.</span>
                      </div>
                      <div className="toggle-box active" />
                    </div>
                    <div className="premium-switch">
                      <div className="info">
                        <div className="premium-switch">
                          <div className="info">
                            <span className="t">Bloqueio de Carência (Sanidade)</span>
                            <span className="d">
                              Bloquear embarque de animais em período de carência.
                            </span>
                          </div>
                          <div
                            className={`toggle-box ${bloquearCarencia ? 'active' : ''}`}
                            onClick={toggleBloquearCarencia}
                          />
                        </div>
                        <span className="t">Validação de CNPJ Sefaz</span>
                        <span className="d">
                          Verificação automática em tempo real de fornecedores.
                        </span>
                      </div>
                      <div className="toggle-box active" />
                    </div>
                  </div>
                </section>

                <section className="settings-panel">
                  <div className="panel-header">
                    <DollarSign size={18} />
                    <h3>Políticas Financeiras</h3>
                  </div>
                  <div className="field-group">
                    <div className="tauze-field">
                      <label>Alçada de Aprovação (R$)</label>
                      <input type="number" defaultValue="5000" />
                    </div>
                    <div className="premium-switch">
                      <div className="info">
                        <span className="t">Cálculo de Impostos Auto</span>
                        <span className="d">Aplicar regras fiscais padrão do estado.</span>
                      </div>
                      <div className="toggle-box active" />
                    </div>
                  </div>
                </section>

                <section className="settings-panel">
                  <div className="panel-header">
                    <LayoutGrid size={18} />
                    <h3>Regras Operacionais</h3>
                  </div>
                  <div className="field-group">
                    <div className="tauze-field">
                      <label>Buffer de Estoque Global (%)</label>
                      <input type="number" defaultValue="10" />
                    </div>
                    <div className="tauze-field">
                      <label>Tolerância de Pesagem (%)</label>
                      <input type="number" defaultValue="2" />
                    </div>
                  </div>
                  <div className="switch-list" style={{ marginTop: '16px' }}>
                    <div className="premium-switch">
                      <div className="info">
                        <span className="t">Bloquear Embarque em Carência</span>
                        <span className="d">
                          Impede a adição de animais no romaneio se estiverem em carência (não
                          permite assumir risco).
                        </span>
                      </div>
                      <div
                        className={`toggle-box ${bloquearCarencia ? 'active' : ''}`}
                        onClick={() => setBloquearCarencia(!bloquearCarencia)}
                      />
                    </div>
                  </div>
                </section>
              </div>
            </motion.div>
          )}

          {activeTab === 'bi' && (
            <motion.div
              key="bi"
              initial={{ opacity: 0, y: 10 }}
              animate={{ opacity: 1, y: 0 }}
              exit={{ opacity: 0, y: -10 }}
              className="settings-view"
            >
              <div className="settings-grid-layout">
                <section className="settings-panel full-width">
                  <div className="panel-header">
                    <Target size={18} />
                    <h3>Motor de Metas de Performance (Híbrido)</h3>
                  </div>

                  <div className="scope-toggle-container">
                    <span className="scope-label">SALVAR ALTERAÇÕES EM:</span>
                    <div className="scope-switcher">
                      <button
                        className={`scope-btn ${saveScope === 'global' ? 'active' : ''}`}
                        onClick={() => setSaveScope('global')}
                      >
                        <LayoutGrid size={14} />
                        FAZENDA (GLOBAL)
                      </button>
                      <button
                        className={`scope-btn ${saveScope === 'personal' ? 'active' : ''}`}
                        onClick={() => setSaveScope('personal')}
                      >
                        <Monitor size={14} />
                        MEU PERFIL (PESSOAL)
                      </button>
                    </div>
                  </div>

                  <div className="targets-config-list">
                    {['gmd', 'lotacao', 'caixa'].map((mId) => {
                      const metric = AVAILABLE_METRICS.find((m) => m.id === mId);
                      const target = metricTargets[mId] || { mode: 'auto', manualValue: 0 };

                      return (
                        <div key={mId} className="target-config-row">
                          <div className="m-info">
                            <div className="m-icon-box" style={{ color: metric?.color }}>
                              {metric && <metric.icon size={16} />}
                            </div>
                            <div className="m-text">
                              <span className="n">{metric?.name}</span>
                              <span className="c">{metric?.cat}</span>
                            </div>
                          </div>

                          <div className="mode-selector">
                            <button
                              className={`mode-btn ${target.mode === 'auto' ? 'active' : ''}`}
                              onClick={() =>
                                setMetricTargets({
                                  ...metricTargets,
                                  [mId]: { ...target, mode: 'auto' },
                                })
                              }
                            >
                              <Zap size={12} />
                              <span>IA AUTOMÁTICA</span>
                            </button>
                            <button
                              className={`mode-btn ${target.mode === 'manual' ? 'active' : ''}`}
                              onClick={() =>
                                setMetricTargets({
                                  ...metricTargets,
                                  [mId]: { ...target, mode: 'manual' },
                                })
                              }
                            >
                              <Monitor size={12} />
                              <span>MANUAL</span>
                            </button>
                          </div>

                          <div className="value-input-area">
                            {target.mode === 'manual' ? (
                              <div className="manual-input">
                                <label>Valor da Meta</label>
                                <input
                                  type="number"
                                  value={target.manualValue}
                                  onChange={(e) =>
                                    setMetricTargets({
                                      ...metricTargets,
                                      [mId]: { ...target, manualValue: parseFloat(e.target.value) },
                                    })
                                  }
                                />
                              </div>
                            ) : (
                              <div className="auto-info">
                                <span className="label">Cálculo Baseado em:</span>
                                <span className="formula">
                                  {target.autoFormula || 'Histórico de 6 Meses'}
                                </span>
                              </div>
                            )}
                          </div>
                        </div>
                      );
                    })}
                  </div>
                </section>
              </div>
            </motion.div>
          )}

          {activeTab === 'canvas' && (
            <motion.div
              key="canvas"
              initial={{ opacity: 0, y: 10 }}
              animate={{ opacity: 1, y: 0 }}
              exit={{ opacity: 0, y: -10 }}
              className="settings-view"
            >
              <div className="canvas-studio-layout">
                <div className="studio-sidebar">
                  <div className="panel-header">
                    <PieChart size={18} />
                    <h3>Seletor de Métricas</h3>
                  </div>
                  <div className="metrics-list-clean">
                    {AVAILABLE_METRICS.filter((m) => KPI_IDS_DISPONIVEIS.has(m.id)).map((m) => (
                      <button
                        key={m.id}
                        className={`metric-option-item ${selectedMetrics.includes(m.id) ? 'active' : ''}`}
                        onClick={() => toggleMetric(m.id)}
                      >
                        <div className={`check ${selectedMetrics.includes(m.id) ? 'active' : ''}`}>
                          {selectedMetrics.includes(m.id) ? (
                            <Check size={14} />
                          ) : (
                            <Plus size={14} />
                          )}
                        </div>
                        <div className="txt">
                          <span className="name">{m.name}</span>
                          <span className="cat">{m.cat}</span>
                        </div>
                      </button>
                    ))}
                  </div>

                  <div className="panel-header" style={{ marginTop: '24px' }}>
                    <Monitor size={18} />
                    <h3>Modelos Premium</h3>
                  </div>
                  <div
                    className="canvas-presets-grid"
                    style={{ display: 'flex', flexDirection: 'column', gap: '12px' }}
                  >
                    <button
                      className="preset-card"
                      onClick={() =>
                        setSelectedMetrics([
                          'ebitda_operacional',
                          'burn_rate',
                          'ponto_equilibrio',
                          'caixa',
                        ])
                      }
                    >
                      <div className="p-icon" style={{ background: '#8b5cf6' }}>
                        <DollarSign size={16} />
                      </div>
                      <div className="p-info">
                        <span className="t">CFO Intelligence Hub</span>
                        <span className="d">Métricas avançadas de tesouraria.</span>
                      </div>
                    </button>
                    <button
                      className="preset-card"
                      onClick={() =>
                        setSelectedMetrics([
                          'checklist_logistico',
                          'disponibilidade_frota',
                          'divergencia_log',
                          'lead_time',
                        ])
                      }
                    >
                      <div className="p-icon" style={{ background: '#10b981' }}>
                        <Globe size={16} />
                      </div>
                      <div className="p-info">
                        <span className="t">Auditoria Logística</span>
                        <span className="d">Monitoramento de fretes e prazos.</span>
                      </div>
                    </button>
                    <button
                      className="preset-card"
                      onClick={() =>
                        setSelectedMetrics(['gmd', 'lotacao', 'produtividade_ha', 'arroba_custo'])
                      }
                    >
                      <div className="p-icon" style={{ background: '#3b82f6' }}>
                        <Activity size={16} />
                      </div>
                      <div className="p-info">
                        <span className="t">Performance de Rebanho</span>
                        <span className="d">Foco total em produção agrobovinocultura.</span>
                      </div>
                    </button>
                    <button
                      className="preset-card"
                      onClick={() =>
                        setSelectedMetrics([
                          'carbono_estoque',
                          'compliance_amb',
                          'ims',
                          'manutencao_hora',
                        ])
                      }
                    >
                      <div className="p-icon" style={{ background: '#059669' }}>
                        <Globe size={16} />
                      </div>
                      <div className="p-info">
                        <span className="t">Sustentabilidade (ESG)</span>
                        <span className="d">Balanço de carbono e conformidade.</span>
                      </div>
                    </button>
                    <button
                      className="preset-card"
                      onClick={() =>
                        setSelectedMetrics([
                          'preco_arroba',
                          'saving_compras',
                          'ticket_venda',
                          'ebitda_operacional',
                        ])
                      }
                    >
                      <div className="p-icon" style={{ background: '#f59e0b' }}>
                        <TrendingUp size={16} />
                      </div>
                      <div className="p-info">
                        <span className="t">Market Intelligence</span>
                        <span className="d">Cotações B3 e margens de venda.</span>
                      </div>
                    </button>
                  </div>
                </div>

                <div className="studio-preview">
                  <div className="panel-header">
                    <Monitor size={18} />
                    <h3>Preview do Centro de Comando</h3>
                  </div>
                  <div className="visual-canvas-preview">
                    <div className="modern-section-header" style={{ marginBottom: '12px' }}>
                      <div className="title-group">
                        <Layout size={16} className="text-brand" />
                        <h4
                          style={{
                            margin: 0,
                            fontSize: '13px',
                            fontWeight: 800,
                            color: '#475569',
                            textTransform: 'uppercase',
                          }}
                        >
                          Layout do Dashboard
                        </h4>
                      </div>
                      <span style={{ fontSize: '11px', color: '#94a3b8', fontWeight: 700 }}>
                        Arraste para reordenar
                      </span>
                    </div>
                    <Reorder.Group
                      as="div"
                      axis="y"
                      values={selectedMetrics}
                      onReorder={setSelectedMetrics}
                      className="reorder-wrapper"
                    >
                      {selectedMetrics.map((id) => {
                        const m = AVAILABLE_METRICS.find((metric) => metric.id === id);
                        if (!m) {
                          return null;
                        }
                        return (
                          <Reorder.Item
                            as="div"
                            value={m.id}
                            key={m.id}
                            className="v-widget active"
                            whileDrag={{
                              scale: 1.02,
                              boxShadow: '0 20px 40px rgba(0,0,0,0.1)',
                              zIndex: 50,
                            }}
                          >
                            <div className="v-widget-header" style={{ cursor: 'grab' }}>
                              <div className="icon-c" style={{ color: m.color }}>
                                <m.icon size={14} />
                              </div>
                              <span>{m.name}</span>
                              <button
                                className="remove-w"
                                onPointerDown={(e) => e.stopPropagation()}
                                onClick={() => toggleMetric(m.id)}
                              >
                                <X size={12} />
                              </button>
                            </div>
                            <div className="v-widget-body">
                              <div className="v-value-row">
                                <span className="val">{m.value}</span>
                                <div className={`trend-tag ${m.isPositive ? 'up' : 'down'}`}>
                                  {m.isPositive ? (
                                    <TrendingUp size={10} />
                                  ) : (
                                    <TrendingDown size={10} />
                                  )}
                                  <span>{m.trend}</span>
                                </div>
                              </div>
                              <div className="mini-bar-chart">
                                {[40, 70, 45, 90, 65, 80, 95].map((h, i) => (
                                  <div
                                    key={i}
                                    className="bar"
                                    style={{
                                      height: `${h}%`,
                                      backgroundColor: m.color,
                                      opacity: 0.3 + i * 0.1,
                                    }}
                                  />
                                ))}
                              </div>
                            </div>
                          </Reorder.Item>
                        );
                      })}
                    </Reorder.Group>
                    {selectedMetrics.length < 4 && (
                      <div
                        className="v-widget dash-border clickable-add"
                        onClick={() => {
                          const list = document.querySelector('.metrics-list-clean');
                          list?.scrollIntoView({ behavior: 'smooth' });
                          // Add a brief pulse animation to the list to show where to click
                          list?.classList.add('pulse-highlight');
                          setTimeout(() => list?.classList.remove('pulse-highlight'), 1000);
                        }}
                      >
                        <Plus size={20} />
                        <span>Adicionar Widget</span>
                      </div>
                    )}
                  </div>
                  <div className="preview-footer">
                    <span>{selectedMetrics.length} de 4 métricas ativas no layout principal.</span>
                  </div>
                </div>
              </div>
            </motion.div>
          )}
        </AnimatePresence>
      </main>

      <style>{`


        .action-group-premium {
          display: flex;
          align-items: center;
          gap: 16px;
        }

        .save-toast-tauze {
          display: flex;
          align-items: center;
          gap: 8px;
          background: hsl(161 64% 95%);
          color: #16a34a;
          padding: 10px 20px;
          border-radius: 14px;
          border: 1px solid hsl(161 64% 90%);
          font-size: 13px;
          font-weight: 800;
        }

        .save-btn-premium {
          display: flex;
          align-items: center;
          gap: 12px;
          padding: 14px 28px;
          background: #0f172a;
          color: white;
          border: none;
          border-radius: 16px;
          font-size: 13px;
          font-weight: 700;
          cursor: pointer;
          transition: all 0.3s cubic-bezier(0.4, 0, 0.2, 1);
        }

        .save-btn-premium:hover { background: #1e293b; transform: translateY(-2px); box-shadow: 0 8px 24px rgba(0,0,0,0.1); }

        .primary-btn.success {
          background: #16a34a;
          box-shadow: 0 8px 20px rgba(22, 163, 74, 0.2);
        }



        .settings-grid-layout {
          display: grid;
          grid-template-columns: repeat(auto-fit, minmax(380px, 1fr));
          gap: 16px;
        }

        .settings-panel {
          background: hsl(var(--bg-card));
          padding: 32px;
          border-radius: 28px;
          border: 1px solid hsl(var(--border));
          box-shadow: var(--shadow-sm);
          transition: all 0.3s cubic-bezier(0.4, 0, 0.2, 1);
          display: flex;
          flex-direction: column;
        }
        .settings-panel:hover {
          border-color: hsl(var(--brand) / 0.3);
          box-shadow: var(--shadow-md);
        }

        .panel-header {
          display: flex;
          align-items: center;
          gap: 12px;
          margin-bottom: 24px;
          color: hsl(var(--brand));
          border-bottom: 1px solid hsl(var(--border) / 0.4);
          padding-bottom: 12px;
        }

        .panel-header h3 { 
          font-size: 14px; 
          font-weight: 800; 
          color: hsl(var(--text-main)); 
          margin: 0; 
          text-transform: uppercase;
          letter-spacing: 0.05em;
        }

        .field-group { display: flex; flex-direction: column; gap: 20px; }
        .tauze-field { display: flex; flex-direction: column; gap: 8px; max-width: 480px; }
        .tauze-field label { font-size: 11px; font-weight: 800; color: #94a3b8; text-transform: uppercase; letter-spacing: 0.05em; }
        .tauze-field input, .tauze-field select {
          padding: 14px 18px;
          border-radius: 14px;
          border: 1px solid hsl(var(--border));
          background: hsl(var(--bg-main));
          font-size: 14px;
          font-weight: 600;
          color: hsl(var(--text-main));
          transition: all 0.2s;
        }
        .tauze-field input:focus, .tauze-field select:focus {
          border-color: hsl(var(--brand));
          box-shadow: 0 0 0 4px hsl(var(--brand) / 0.1);
          outline: none;
          background: hsl(var(--bg-card));
        }

        .switch-list { display: flex; flex-direction: column; gap: 12px; }
        .premium-switch {
          display: flex;
          justify-content: space-between;
          align-items: center;
          padding: 20px 24px;
          background: hsl(var(--bg-main));
          border-radius: 20px;
          border: 1px solid hsl(var(--border));
          transition: all 0.2s;
        }
        .premium-switch:hover {
          border-color: hsl(var(--brand) / 0.4);
          background: hsl(var(--bg-card));
          transform: translateX(4px);
        }

        .premium-switch .t { display: block; font-size: 14px; font-weight: 700; color: hsl(var(--text-main)); margin-bottom: 2px; }
        .premium-switch .d { font-size: 12px; color: hsl(var(--text-muted)); font-weight: 500; }
        
        .toggle-box { 
          width: 50px; 
          height: 28px; 
          background: hsl(var(--border)); 
          border-radius: 100px; 
          position: relative; 
          cursor: pointer; 
          transition: all 0.3s cubic-bezier(0.4, 0, 0.2, 1); 
          flex-shrink: 0;
        }
        .toggle-box::after { 
          content: ''; 
          position: absolute; 
          width: 22px; 
          height: 22px; 
          background: hsl(var(--bg-card)); 
          border-radius: 50%; 
          top: 3px; 
          left: 3px; 
          transition: 0.3s cubic-bezier(0.4, 0, 0.2, 1); 
          box-shadow: 0 2px 4px rgba(0,0,0,0.1);
        }
        .toggle-box.active { background: hsl(var(--brand)); }
        .toggle-box.active::after { left: 25px; }

        .appearance-grid { display: grid; grid-template-columns: 1fr 1fr; gap: 16px; margin-top: 12px; }
        .theme-card {
          padding: 24px;
          border-radius: 20px;
          border: 2px solid hsl(var(--border));
          background: hsl(var(--bg-main));
          font-size: 13px;
          font-weight: 800;
          text-align: center;
          cursor: pointer;
          transition: all 0.2s;
          color: hsl(var(--text-muted));
          text-transform: uppercase;
          letter-spacing: 0.05em;
        }
        .theme-card.active {
          border-color: hsl(var(--brand));
          background: hsl(var(--brand) / 0.05);
          color: hsl(var(--brand));
        }
        .theme-card:hover:not(.active) {
          border-color: hsl(var(--brand) / 0.3);
          color: hsl(var(--text-main));
        }

        .canvas-studio-layout {
          display: grid;
          grid-template-columns: 320px 1fr;
          gap: 24px;
          background: hsl(var(--bg-card));
          padding: 24px;
          border-radius: 32px;
          border: 1px solid hsl(var(--border));
          box-shadow: var(--shadow-sm);
        }

        .metrics-list-clean { display: flex; flex-direction: column; gap: 10px; }
        .metric-option-item {
          display: flex;
          align-items: center;
          gap: 16px;
          padding: 16px;
          background: hsl(var(--bg-main) / 0.5);
          border-radius: 18px;
          border: 1px solid hsl(var(--border));
          cursor: pointer;
          width: 100%;
          text-align: left;
          transition: all 0.2s cubic-bezier(0.4, 0, 0.2, 1);
        }
        .metric-option-item:hover { transform: translateX(6px); border-color: hsl(var(--brand) / 0.5); background: hsl(var(--bg-card)); }
        .metric-option-item.active { border-color: hsl(var(--brand)); background: hsl(var(--brand) / 0.05); }
        .check { width: 22px; height: 22px; border: 2px solid hsl(var(--border)); border-radius: 8px; display: flex; align-items: center; justify-content: center; color: transparent; transition: all 0.2s; }
        .check.active { background: hsl(var(--brand)); border-color: hsl(var(--brand)); color: white; }
        .txt .name { display: block; font-size: 13px; font-weight: 800; color: hsl(var(--text-main)); }
        .txt .cat { font-size: 10px; font-weight: 800; color: hsl(var(--text-muted)); text-transform: uppercase; letter-spacing: 0.05em; }

        .visual-canvas-preview {
          background: hsl(var(--bg-main));
          border-radius: 32px;
          padding: 24px;
          min-height: 480px;
          border: 1px dashed hsl(var(--border));
          display: flex;
          flex-direction: column;
          gap: 20px;
        }

        .reorder-wrapper {
          display: grid;
          grid-template-columns: repeat(auto-fill, minmax(240px, 1fr));
          gap: 16px;
          width: 100%;
        }

        .v-widget { 
          background: hsl(var(--bg-card)); 
          border-radius: 20px; 
          box-shadow: 0 4px 12px rgba(0,0,0,0.03); 
          padding: 20px;
          display: flex;
          flex-direction: column;
          gap: 12px;
          cursor: grab;
          user-select: none;
          border: 1px solid hsl(var(--border));
        }
        .v-widget:active { cursor: grabbing; }

        .v-widget.dash-border {
          background: transparent;
          border: 2px dashed #cbd5e1;
          display: flex;
          align-items: center;
          justify-content: center;
          color: #94a3b8;
          cursor: pointer;
          min-height: 120px;
        }
        .v-widget.dash-border:hover { background: hsl(var(--bg-card)); border-color: #27a376; color: #27a376; }

        .preview-footer {
          margin-top: 16px;
          padding: 12px;
          background: hsl(var(--bg-card));
          border-radius: 12px;
          font-size: 11px;
          font-weight: 800;
          color: hsl(var(--text-muted));
          text-align: center;
        }

        .preset-card {
          display: flex;
          align-items: center;
          gap: 12px;
          padding: 12px;
          background: hsl(var(--bg-main) / 0.5);
          border: 1px solid hsl(var(--border));
          border-radius: 16px;
          cursor: pointer;
          transition: all 0.2s;
          text-align: left;
          width: 100%;
        }

        .preset-card:hover {
          background: hsl(var(--bg-card));
          border-color: hsl(var(--brand) / 0.5);
          transform: translateY(-2px);
        }

        .preset-card .p-icon {
          width: 36px;
          height: 36px;
          border-radius: 10px;
          display: flex;
          align-items: center;
          justify-content: center;
          color: white;
        }

        .preset-card .p-info .t {
          display: block;
          font-size: 12px;
          font-weight: 900;
          color: hsl(var(--text-main));
          text-transform: uppercase;
        }

        .preset-card .p-info .d {
          font-size: 10px;
          color: hsl(var(--text-muted));
          font-weight: 600;
        }

        .v-widget-header {
          display: flex;
          align-items: center;
          gap: 10px;
          color: #27a376;
          margin-bottom: 4px;
        }

        .v-widget-header span { flex: 1; color: #475569; font-size: 11px; font-weight: 800; text-transform: uppercase; letter-spacing: 0.05em; }
        .remove-w { background: #fee2e2; color: #ef4444; border: none; width: 22px; height: 22px; border-radius: 50%; display: flex; align-items: center; justify-content: center; cursor: pointer; transition: 0.2s; }
        .remove-w:hover { background: #fecaca; transform: scale(1.1); }

        .v-value-row { display: flex; justify-content: space-between; align-items: baseline; }
        .v-value-row .val { font-size: 24px; font-weight: 800; color: hsl(var(--text-main)); letter-spacing: -0.02em; }
        .trend-tag { display: flex; align-items: center; gap: 4px; padding: 4px 8px; border-radius: 100px; font-size: 10px; font-weight: 800; }
        .trend-tag.up { background: #f0fdf4; color: #16a34a; }
        .trend-tag.down { background: #fef2f2; color: #ef4444; }

        .v-widget.dash-border.clickable-add { 
          background: transparent; 
          border: 2px dashed #cbd5e1; 
          display: flex; 
          flex-direction: column;
          align-items: center; 
          justify-content: center; 
          color: #94a3b8; 
          gap: 8px;
          font-size: 12px;
          font-weight: 600;
          cursor: pointer;
          transition: all 0.2s;
        }

        .v-widget.dash-border.clickable-add:hover {
          border-color: #27a376;
          color: #27a376;
          background: hsl(var(--bg-card));
        }

        .pulse-highlight {
          animation: pulse-green 1s ease-in-out;
        }

        @keyframes pulse-green {
          0% { transform: scale(1); box-shadow: 0 0 0 0 rgba(39, 163, 118, 0.4); }
          50% { transform: scale(1.02); box-shadow: 0 0 0 10px rgba(39, 163, 118, 0); }
          100% { transform: scale(1); box-shadow: 0 0 0 0 rgba(39, 163, 118, 0); }
        }

        .preview-footer { margin-top: 16px; font-size: 12px; color: #64748b; font-weight: 500; text-align: center; }

        .scope-toggle-container { margin-bottom: 24px; }
        .scope-label { display: block; font-size: 10px; font-weight: 900; color: #94a3b8; margin-bottom: 12px; letter-spacing: 0.05em; }
        .scope-switcher { display: flex; gap: 8px; }
        .scope-btn { 
          flex: 1; 
          display: flex; 
          align-items: center; 
          justify-content: center; 
          gap: 10px; 
          padding: 12px; 
          border-radius: 14px; 
          border: 1px solid hsl(var(--border)); 
          background: hsl(var(--bg-main)); 
          font-size: 11px; 
          font-weight: 800; 
          color: hsl(var(--text-muted)); 
          cursor: pointer; 
          transition: all 0.2s; 
          text-transform: uppercase;
          letter-spacing: 0.05em;
        }
        .scope-btn:hover { border-color: hsl(var(--brand) / 0.5); color: hsl(var(--text-main)); }
        .scope-btn.active { border-color: hsl(var(--brand)); background: hsl(var(--brand) / 0.1); color: hsl(var(--brand)); }
        .scope-btn svg { opacity: 0.6; }
        .scope-btn.active svg { opacity: 1; }

        .settings-panel.full-width { grid-column: 1 / -1; }
        .targets-config-list { display: flex; flex-direction: column; gap: 12px; }
        .target-config-row { 
          display: grid; 
          grid-template-columns: 240px 280px 1fr; 
          gap: 24px; 
          align-items: center; 
          padding: 20px; 
          background: hsl(var(--bg-card)); 
          border-radius: 20px; 
          border: 1px solid hsl(var(--border)); 
          transition: 0.2s;
        }
        .target-config-row:hover { border-color: hsl(var(--brand) / 0.4); background: hsl(var(--bg-card)); }
        
        .m-info { display: flex; align-items: center; gap: 12px; }
        .m-icon-box { width: 36px; height: 36px; border-radius: 10px; background: hsl(var(--bg-main)); display: flex; align-items: center; justify-content: center; box-shadow: 0 4px 10px rgba(0,0,0,0.1); border: 1px solid hsl(var(--border)); }
        .m-text .n { display: block; font-size: 13px; font-weight: 800; color: hsl(var(--text-main)); }
        .m-text .c { font-size: 10px; font-weight: 700; color: hsl(var(--text-muted)); text-transform: uppercase; }

        .mode-selector { display: flex; background: hsl(var(--bg-main)); padding: 4px; border-radius: 12px; gap: 4px; border: 1px solid hsl(var(--border)); }
        .mode-btn { 
          flex: 1; 
          display: flex; 
          align-items: center; 
          justify-content: center; 
          gap: 8px; 
          padding: 8px 12px; 
          border-radius: 8px; 
          border: none; 
          font-size: 10px; 
          font-weight: 900; 
          cursor: pointer; 
          transition: all 0.2s;
          background: transparent;
          color: hsl(var(--text-muted));
        }
        .mode-btn.active { background: hsl(var(--bg-card)); color: hsl(var(--text-main)); box-shadow: 0 4px 12px rgba(0,0,0,0.1); border: 1px solid hsl(var(--border)); }

        .value-input-area { padding-left: 24px; border-left: 2px solid hsl(var(--border)); }
        .manual-input label { display: block; font-size: 10px; font-weight: 900; color: hsl(var(--text-muted)); margin-bottom: 4px; }
        .manual-input input { background: hsl(var(--bg-main)); border: 1px solid hsl(var(--border)); border-radius: 8px; padding: 6px 12px; font-weight: 800; font-size: 14px; width: 120px; outline: none; color: hsl(var(--text-main)); }
        .manual-input input:focus { border-color: hsl(var(--brand)); box-shadow: 0 0 0 3px hsl(var(--brand) / 0.1); }

        .auto-info { display: flex; flex-direction: column; }
        .auto-info .label { font-size: 10px; font-weight: 900; color: #94a3b8; }
        .auto-info .formula { font-size: 13px; font-weight: 800; color: #16a34a; }
      `}</style>
    </div>
  );
};
