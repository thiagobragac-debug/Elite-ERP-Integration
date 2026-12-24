import React, { useState, useEffect, useRef } from 'react';
import toast from 'react-hot-toast';
import { Shield, Globe, Monitor, LayoutGrid, Lock, Target } from 'lucide-react';
import { motion, AnimatePresence } from 'framer-motion';
import { useLocation } from 'react-router-dom';
import { useTenant } from '../../contexts/TenantContext';
import { supabase } from '../../lib/supabase';
import { logAudit } from '../../utils/audit';
import { useAuth } from '../../contexts/AuthContext';
import { useTheme } from '../../contexts/ThemeContext';
import { CampoNumero } from '../../components/Form/CampoNumero';
import { KPI_CATALOGO, KPI_PADRAO } from '../Dashboard/kpiCatalog';
import { SeletorDeIndicadores } from '../Dashboard/components/SeletorDeIndicadores';

/** O que cada aba grava: salvar uma não regrava as outras com o que estiver na tela. */
type AbaSistema = 'system' | 'governance' | 'bi' | 'canvas';

export const SystemSettingsTab: React.FC<{
  activeTab: string;
  triggerSave: number;
  onSaveStatus: (isSaving: boolean, success: boolean) => void;
}> = ({ activeTab, triggerSave, onSaveStatus }) => {
  const location = useLocation();
  const { tenant, refreshData } = useTenant();
  const { user } = useAuth();
  const { theme, toggleTheme } = useTheme();

  const handleSetTheme = (targetTheme: 'light' | 'dark') => {
    if (theme !== targetTheme) {
      toggleTheme();
    }
  };

  const [isSaving, setIsSaving] = useState(false);
  const [saveSuccess, setSaveSuccess] = useState(false);
  const [indicadores, setIndicadores] = useState<string[]>(KPI_PADRAO);
  /** vazio = usa a meta de cada lote */
  const [metaGmd, setMetaGmd] = useState('');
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
      const doPainel = tenant?.settings?.selected_metrics;
      if (Array.isArray(doPainel) && doPainel.length > 0) {
        setIndicadores(doPainel.map(String));
      }
      const alvo = (
        tenant?.settings?.metric_targets as
          | { gmd?: { mode?: string; manualValue?: number } }
          | undefined
      )?.gmd;
      setMetaGmd(alvo?.mode === 'manual' && alvo.manualValue ? String(alvo.manualValue) : '');

      const dbAlerts = tenant?.settings?.sidebar_alerts as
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
  }, [location.pathname, tenant]);

  useEffect(() => {
    onSaveStatus(isSaving, saveSuccess);
  }, [isSaving, saveSuccess]);

  const handleSave = async () => {
    if (!tenant?.id) {
      return;
    }
    if (activeTab === 'bi' && metaGmd !== '' && !(Number(metaGmd) > 0 && Number(metaGmd) <= 3)) {
      toast.error('A meta de GMD precisa ficar entre 0,001 e 3 kg por dia.');
      return;
    }
    setIsSaving(true);
    setSaveSuccess(false);

    const daAba: Record<AbaSistema, Record<string, unknown>> = {
      system: { sidebar_alerts: sidebarAlerts },
      governance: { bloquear_embarque_carencia: bloquearCarencia },
      bi: {
        metric_targets: {
          gmd: metaGmd === '' ? { mode: 'auto' } : { mode: 'manual', manualValue: Number(metaGmd) },
        },
      },
      canvas: { selected_metrics: indicadores },
    };
    const mudancas = daAba[activeTab as AbaSistema];

    // Lê antes de gravar: as preferências da empresa são um objeto só, e outra pessoa pode ter salvado outra aba.
    const { data: atual, error: erroLer } = await supabase
      .from('tenants')
      .select('settings')
      .eq('id', tenant.id)
      .single();
    const antes = (atual?.settings as Record<string, unknown> | null) ?? {};
    const { data: gravado, error } = erroLer
      ? { data: null, error: erroLer }
      : await supabase
          .from('tenants')
          .update({
            settings: { ...antes, ...mudancas, updated_at: new Date().toISOString() } as any,
          })
          .eq('id', tenant.id)
          .select('id');
    if (error || !gravado?.length) {
      console.error('Erro ao salvar no banco:', error);
      toast.error(
        error
          ? `Não foi possível salvar as configurações: ${error.message}`
          : 'Nada foi salvo: seu perfil não pode alterar as configurações da empresa.'
      );
      setIsSaving(false);
      return;
    }
    await logAudit({
      tenant_id: tenant.id,
      user_id: user?.id,
      action: 'UPDATE_SETTINGS',
      entity: 'tenant_settings',
      entity_id: tenant.id,
      old_data: Object.fromEntries(Object.keys(mudancas).map((k) => [k, antes[k]])),
      new_data: mudancas,
    });
    await refreshData();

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
  const toggleBloquearCarencia = () => setBloquearCarencia((prev) => !prev);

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
                      <input type="text" value={tenant?.nome ?? ''} readOnly />
                    </div>
                    <div className="tauze-field">
                      <label>Fuso Horário</label>
                      <input type="text" value="Brasília (GMT-3)" readOnly />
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
                      <span className="d">Ative em Meu Perfil › Segurança.</span>
                    </div>
                    <div className="premium-switch">
                      <div className="info">
                        <span className="t">Logs de Auditoria</span>
                        <span className="d">Rastrear todas as ações do sistema.</span>
                      </div>
                      <span className="d">Sempre ativo</span>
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
                    <h3>Regras Operacionais</h3>
                  </div>
                  <div className="switch-list">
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
                        onClick={toggleBloquearCarencia}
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
              <section className="settings-panel">
                <div className="panel-header">
                  <Target size={18} />
                  <h3>Meta de GMD do rebanho</h3>
                </div>
                <div className="tauze-field">
                  <label htmlFor="meta-gmd">Meta única para toda a empresa (kg/dia)</label>
                  <CampoNumero
                    id="meta-gmd"
                    casas={3}
                    value={metaGmd}
                    placeholder="Ex.: 0,850"
                    onChange={(e) => setMetaGmd(e.target.value)}
                  />
                  <span className="d">
                    Deixe em branco para o painel usar a meta de cada lote, pesada pelas cabeças.
                  </span>
                </div>
              </section>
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
              <section className="settings-panel">
                <div className="panel-header">
                  <LayoutGrid size={18} />
                  <h3>Painel padrão da empresa</h3>
                </div>
                <p className="d" style={{ marginTop: 0 }}>
                  Vale para quem não montou o próprio painel. Cada pessoa pode mudar o seu no botão
                  Personalizar, no Painel.
                </p>
                <SeletorDeIndicadores
                  disponiveis={KPI_CATALOGO}
                  escolhidos={indicadores}
                  onChange={setIndicadores}
                />
              </section>
            </motion.div>
          )}
        </AnimatePresence>
      </main>

      <style>{`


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

      `}</style>
    </div>
  );
};
