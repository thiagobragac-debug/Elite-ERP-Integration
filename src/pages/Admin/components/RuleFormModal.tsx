import { concordar } from '../../../lib/concordar';
import React, { useState, useEffect, useMemo } from 'react';

import { Shield, Layers, Plus, Minus, ArrowRight, Clock, ArrowDown, Info } from 'lucide-react';
import { SidePanel } from '../../../components/Layout/SidePanel';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';
import { CampoNumero } from '../../../components/Form/CampoNumero';
import { rotuloDaFaixa } from './faixaDaRegra';

interface RuleCondition {
  min: string;
  max: string;
}

interface RuleApprover {
  level: number;
  profile: string;
  slaHours?: number;
}

interface RuleFormModalProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
  initialData?: any;
}

export const RuleFormModal: React.FC<RuleFormModalProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialData,
}) => {
  const { activeTenantId } = useTenant();
  const [formData, setFormData] = useState({
    module: '',
    stages: 1,
    active: true,
    permite_autoaprovacao: false,
  });

  // o servidor guarda uma faixa por regra (min_amount e max_amount)
  const [condition, setCondition] = useState<RuleCondition>({ min: '', max: '' });

  const [approvers, setApprovers] = useState<RuleApprover[]>([
    { level: 1, profile: '', slaHours: 48 },
  ]);

  const [cargos, setCargos] = useState<any[]>([]);
  const [usuarios, setUsuarios] = useState<any[]>([]);

  const [prevInitialData, setPrevInitialData] = useState(initialData);
  const [prevIsOpen, setPrevIsOpen] = useState(isOpen);
  if (prevInitialData !== initialData || prevIsOpen !== isOpen) {
    setPrevInitialData(initialData);
    setPrevIsOpen(isOpen);
    if (initialData) {
      setFormData({
        module: initialData.module || '',
        stages: initialData.stages || 1,
        active: initialData.active ?? true,
        permite_autoaprovacao: !!initialData.permite_autoaprovacao,
      });
      // Carrega a faixa e os aprovadores gravados (antes vinha uma faixa fictícia 0–10000).
      setCondition({
        min: initialData.min_amount ? String(initialData.min_amount) : '',
        max: initialData.max_amount != null ? String(initialData.max_amount) : '',
      });
      const gravados: any[] = Array.isArray(initialData.approvers) ? initialData.approvers : [];
      const initApprovers = Array.from({ length: initialData.stages || 1 }).map((_, i) => ({
        level: i + 1,
        profile: gravados.find((a) => a.level === i + 1)?.profile || '',
        slaHours: gravados.find((a) => a.level === i + 1)?.slaHours || 48,
      }));
      setApprovers(initApprovers);
    } else {
      setFormData({
        module: '',
        stages: 1,
        active: true,
        permite_autoaprovacao: false,
      });
      setCondition({ min: '', max: '' });
      setApprovers([{ level: 1, profile: '', slaHours: 48 }]);
    }
  }

  const fetchApproverOptions = async () => {
    try {
      const [cargosRes, usersRes] = await Promise.all([
        supabase
          .from('cargos')
          .select('id, nome')
          .eq('tenant_id', activeTenantId)
          .eq('is_active', true)
          .order('nome'),
        supabase
          .from('profiles_view')
          .select('id, name, email')
          .eq('tenant_id', activeTenantId)
          .order('name'),
      ]);

      if (cargosRes.data) {
        setCargos(cargosRes.data);
      }
      if (usersRes.data) {
        setUsuarios(usersRes.data);
      }
    } catch (err) {
      console.error('Error fetching approver options', err);
    }
  };

  useEffect(() => {
    if (isOpen && activeTenantId) {
      queueMicrotask(() => {
        fetchApproverOptions();
      });
    }
  }, [isOpen, activeTenantId]);

  const handleStageChange = (newStages: number) => {
    setFormData((p) => ({ ...p, stages: newStages }));

    // Adjust approvers array
    setApprovers((prev) => {
      const newApprovers = [...prev];
      if (newStages > prev.length) {
        for (let i = prev.length; i < newStages; i++) {
          newApprovers.push({ level: i + 1, profile: '', slaHours: 48 });
        }
      } else if (newStages < prev.length) {
        newApprovers.splice(newStages);
      }
      return newApprovers;
    });
  };

  const updateApprover = (level: number, field: string, value: any) => {
    setApprovers((prev) => prev.map((a) => (a.level === level ? { ...a, [field]: value } : a)));
  };

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();

    if (condition.min && condition.max && Number(condition.min) > Number(condition.max)) {
      toast.error('O valor mínimo da faixa não pode ser maior que o máximo.');
      return;
    }

    const min = Number(condition.min) || 0;
    const max = condition.max === '' ? null : Number(condition.max);
    onSubmit({ ...formData, condition: rotuloDaFaixa(min, max), min, max, approvers });
  };

  // --- ORÁCULO DE TRADUÇÃO DE BUSINESS RULE ---
  const ruleTranslation = useMemo(() => {
    if (!formData.module) {
      return 'Selecione um módulo para começar.';
    }

    const moduleName = formData.module;
    const cond = condition;
    let valString: string;

    if (cond.min && cond.max) {
      valString = `entre R$ ${Number(cond.min).toLocaleString('pt-BR', { minimumFractionDigits: 2 })} e R$ ${Number(cond.max).toLocaleString('pt-BR', { minimumFractionDigits: 2 })}`;
    } else if (cond.min) {
      valString = `a partir de R$ ${Number(cond.min).toLocaleString('pt-BR', { minimumFractionDigits: 2 })}`;
    } else if (cond.max) {
      valString = `até R$ ${Number(cond.max).toLocaleString('pt-BR', { minimumFractionDigits: 2 })}`;
    } else {
      valString = 'de qualquer valor';
    }

    const levels = formData.stages;
    let maxSLA = 0;
    approvers.forEach((a) => {
      maxSLA += a.slaHours || 0;
    });

    return concordar(
      `Qualquer documento de "${moduleName}" que seja emitido com valor ${valString}, entrará num fluxo mandatório de ${levels} nível(is). O prazo esperado para a aprovação final é de ${maxSLA}h. Quem lançou o documento não aprova, e cada etapa precisa de uma pessoa diferente.`
    );
  }, [formData.module, formData.stages, condition, approvers]);

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={handleSubmit}
      title={initialData ? 'Editar Regra' : 'Nova Regra de Aprovação'}
      subtitle="Configure os gatilhos e níveis de hierarquia"
      icon={Shield}
      submitLabel={initialData ? 'Salvar Alterações' : 'Criar Regra'}
      size="large"
    >
      <div style={{ display: 'flex', flexDirection: 'column', height: '100%' }}>
        <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '24px', flex: 1 }}>
          {/* Lado Esquerdo: Módulo e Condições */}
          <div style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
            <div className="section-title">1. Gatilho da Regra</div>

            <div className="form-group">
              <label>Módulo / Documento *</label>
              <select
                className="tauze-input"
                value={formData.module}
                onChange={(e) => setFormData({ ...formData, module: e.target.value })}
                required
                style={{ width: '100%' }}
              >
                <option value="">Selecione o módulo...</option>
                <option value="Contas a Pagar">Contas a Pagar</option>
                <option value="Pedidos de Compra">Pedidos de Compra</option>
                {formData.module === 'Contratos de Venda' && (
                  <option value="Contratos de Venda" disabled>
                    Contratos de Venda (a alçada é definida em Vendas)
                  </option>
                )}
                {formData.module === 'Adiantamentos' && (
                  <option value="Adiantamentos" disabled>
                    Adiantamentos (seguem a regra de Contas a Pagar)
                  </option>
                )}
              </select>
            </div>

            <div className="form-group">
              <label>Faixa de valor (R$)</label>
              <div className="condition-row">
                <div className="cond-inputs">
                  <div className="input-with-prefix">
                    <span className="prefix">De</span>
                    <CampoNumero
                      className="tauze-input small"
                      placeholder="0,00"
                      aria-label="Valor mínimo da faixa"
                      value={condition.min}
                      onChange={(e) => setCondition((p) => ({ ...p, min: e.target.value }))}
                    />
                  </div>
                  <ArrowRight size={14} style={{ color: '#94a3b8' }} />
                  <div className="input-with-prefix">
                    <span className="prefix">Até</span>
                    <CampoNumero
                      className="tauze-input small"
                      placeholder="Ilimitado"
                      aria-label="Valor máximo da faixa"
                      value={condition.max}
                      onChange={(e) => setCondition((p) => ({ ...p, max: e.target.value }))}
                    />
                  </div>
                </div>
              </div>
              <span
                className="input-hint"
                style={{
                  fontSize: '11px',
                  color: 'hsl(var(--text-muted))',
                  marginTop: '8px',
                  display: 'block',
                }}
              >
                Deixe "Até" vazio para valor ilimitado. Cada regra tem uma faixa: para outra faixa
                ou outro aprovador, crie outra regra.
              </span>
            </div>

            <div
              className="form-group"
              style={{
                marginTop: 'auto',
                paddingTop: '16px',
                borderTop: '1px solid hsl(var(--border))',
              }}
            >
              <label
                className="toggle-label"
                style={{ display: 'flex', alignItems: 'center', gap: '12px', cursor: 'pointer' }}
              >
                <div
                  className={`tauze-switch ${formData.active ? 'active' : ''}`}
                  onClick={() => setFormData({ ...formData, active: !formData.active })}
                >
                  <div className="switch-handle" />
                </div>
                <span style={{ fontWeight: 600, color: 'var(--text-main)', fontSize: '13px' }}>
                  Regra Ativa no Sistema
                </span>
              </label>
            </div>
          </div>

          {/* Lado Direito: Hierarquia e Responsáveis */}
          <div
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: '16px',
              paddingLeft: '24px',
              borderLeft: '1px solid hsl(var(--border))',
            }}
          >
            <div className="section-title">2. Hierarquia de Aprovação</div>

            <div className="form-group">
              <label>Níveis em Cadeia</label>
              <div className="hierarchy-selector">
                <div className="level-control">
                  <button
                    type="button"
                    className="lvl-btn"
                    onClick={() => handleStageChange(Math.max(1, formData.stages - 1))}
                  >
                    <Minus size={16} />
                  </button>
                  <div className="lvl-display">
                    <Layers size={16} className="lvl-icon" />
                    <span>
                      {formData.stages} {formData.stages === 1 ? 'Nível' : 'Níveis'}
                    </span>
                  </div>
                  <button
                    type="button"
                    className="lvl-btn"
                    onClick={() => handleStageChange(Math.min(3, formData.stages + 1))}
                  >
                    <Plus size={16} />
                  </button>
                </div>
              </div>
            </div>

            <div className="approvers-list">
              <label style={{ marginBottom: '12px', display: 'block' }}>
                Árvore de Fluxo (BPMN)
              </label>

              <div
                style={{ display: 'flex', flexDirection: 'column', gap: '0', position: 'relative' }}
              >
                {/* Linha vertical mestra da Árvore */}
                {approvers.length > 1 && (
                  <div
                    style={{
                      position: 'absolute',
                      left: '24px',
                      top: '24px',
                      bottom: '48px',
                      width: '2px',
                      background: 'hsl(var(--border))',
                      zIndex: 0,
                    }}
                  />
                )}

                {approvers.map((app, index) => (
                  <React.Fragment key={app.level}>
                    <div
                      className="approver-card"
                      style={{ position: 'relative', zIndex: 1, background: 'white' }}
                    >
                      <div className="app-level-badge">Etapa {app.level}</div>

                      <div
                        style={{ flex: 1, display: 'flex', flexDirection: 'column', gap: '12px' }}
                      >
                        <select
                          className="tauze-input small"
                          value={app.profile}
                          onChange={(e) => updateApprover(app.level, 'profile', e.target.value)}
                          required
                          style={{ width: '100%', background: 'hsl(var(--bg-main)/0.5)' }}
                        >
                          <option value="">Selecionar Aprovador...</option>
                          <optgroup label="Cargos Corporativos">
                            {cargos.map((c) => (
                              <option key={`cargo_${c.id}`} value={`cargo_${c.id}`}>
                                {c.nome}
                              </option>
                            ))}
                          </optgroup>
                          <optgroup label="Usuários Específicos">
                            {usuarios.map((u) => (
                              <option key={`user_${u.id}`} value={`user_${u.id}`}>
                                {u.name} ({u.email})
                              </option>
                            ))}
                          </optgroup>
                        </select>

                        <div
                          style={{
                            display: 'flex',
                            alignItems: 'center',
                            gap: '8px',
                            background: 'hsl(var(--bg-main)/0.3)',
                            padding: '6px 12px',
                            borderRadius: '8px',
                            border: '1px solid hsl(var(--border))',
                          }}
                        >
                          <Clock size={12} style={{ color: 'hsl(var(--text-muted))' }} />
                          <span
                            style={{
                              fontSize: '11px',
                              fontWeight: 700,
                              color: 'hsl(var(--text-secondary))',
                            }}
                          >
                            SLA (Horas)
                          </span>
                          <CampoNumero
                            casas={0}
                            className="tauze-input small"
                            style={{
                              width: '60px',
                              height: '24px',
                              padding: '0 8px',
                              marginLeft: 'auto',
                            }}
                            value={app.slaHours}
                            onChange={(e) =>
                              updateApprover(app.level, 'slaHours', parseInt(e.target.value) || 0)
                            }
                          />
                        </div>
                      </div>
                    </div>

                    {/* Seta ligando ao próximo */}
                    {index < approvers.length - 1 && (
                      <div
                        style={{
                          position: 'relative',
                          zIndex: 1,
                          display: 'flex',
                          paddingLeft: '17px',
                          margin: '8px 0',
                        }}
                      >
                        <div
                          style={{
                            width: '16px',
                            height: '16px',
                            background: 'white',
                            borderRadius: '50%',
                            display: 'flex',
                            alignItems: 'center',
                            justifyContent: 'center',
                            border: '1px solid hsl(var(--border))',
                          }}
                        >
                          <ArrowDown size={10} style={{ color: 'hsl(var(--text-muted))' }} />
                        </div>
                      </div>
                    )}
                  </React.Fragment>
                ))}
              </div>
              <span
                className="input-hint"
                style={{
                  fontSize: '11px',
                  color: 'hsl(var(--text-muted))',
                  marginTop: '12px',
                  display: 'block',
                }}
              >
                O prazo é o esperado para cada etapa: a Central mostra quando atrasa, mas não aprova
                nem pula etapa sozinha. A regra vale no servidor, em qualquer tela que gere o
                documento.
              </span>
              <label
                style={{
                  display: 'flex',
                  alignItems: 'flex-start',
                  gap: 8,
                  marginTop: 12,
                  fontSize: 12,
                }}
              >
                <input
                  type="checkbox"
                  checked={!!formData.permite_autoaprovacao}
                  onChange={(e) =>
                    setFormData({ ...formData, permite_autoaprovacao: e.target.checked })
                  }
                />
                <span>
                  Quem lança o documento também pode aprová-lo. Use só em fazenda com uma pessoa
                  decidindo tudo: o controle de dois olhos deixa de valer para esta regra.
                </span>
              </label>
            </div>
          </div>
        </div>

        {/* PAINEL ORÁCULO DE RESUMO DE REGRA */}
        <div
          style={{
            marginTop: '24px',
            padding: '16px',
            background: 'hsl(var(--brand)/0.1)',
            border: '1px dashed hsl(var(--brand)/0.4)',
            borderRadius: '12px',
            display: 'flex',
            gap: '16px',
            alignItems: 'center',
          }}
        >
          <Info size={24} style={{ color: 'hsl(var(--brand))', flexShrink: 0 }} />
          <div>
            <div
              style={{
                fontSize: '11px',
                fontWeight: 900,
                color: 'hsl(var(--brand))',
                marginBottom: '4px',
              }}
            >
              Tradução da Regra Preditiva
            </div>
            <div
              style={{
                fontSize: '13px',
                color: 'hsl(var(--text-main))',
                lineHeight: '1.4',
                fontWeight: 500,
              }}
            >
              {ruleTranslation}
            </div>
          </div>
        </div>

        <style>{`
        .section-title {
          font-size: 13px;
          font-weight: 800;
          color: hsl(var(--brand));
          margin-bottom: 4px;
        }

        .condition-row {
          display: flex;
          align-items: center;
          gap: 8px;
        }

        .cond-inputs {
          display: flex;
          align-items: center;
          gap: 8px;
          flex: 1;
          background: hsl(var(--bg-main)/0.5);
          padding: 8px;
          border-radius: 12px;
          border: 1px solid hsl(var(--border));
        }

        .input-with-prefix {
          display: flex;
          align-items: center;
          background: hsl(var(--bg-card));
          border: 1px solid hsl(var(--border));
          border-radius: 8px;
          padding-left: 10px;
          flex: 1;
        }
        
        .input-with-prefix .prefix {
          font-size: 11px;
          font-weight: 700;
          color: #94a3b8;
          margin-right: 4px;
        }

        .input-with-prefix input {
          border: none !important;
          background: transparent;
          padding-left: 4px !important;
          box-shadow: none !important;
          width: 100%;
        }

        .hierarchy-selector {
          background: hsl(var(--bg-card));
          border: 1px solid hsl(var(--border));
          border-radius: 12px;
          padding: 12px;
        }

        .level-control {
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 16px;
        }

        .lvl-btn {
          width: 36px;
          height: 36px;
          border-radius: 10px;
          border: 1px solid hsl(var(--border));
          background: hsl(var(--bg-main));
          color: hsl(var(--text-secondary));
          display: flex;
          align-items: center;
          justify-content: center;
          cursor: pointer;
          transition: 0.2s;
        }

        .lvl-btn:hover {
          background: hsl(var(--brand));
          color: white;
          border-color: hsl(var(--brand));
        }

        .lvl-display {
          display: flex;
          flex-direction: column;
          align-items: center;
          gap: 4px;
          font-weight: 800;
          color: hsl(var(--brand));
          font-size: 14px;
        }

        .lvl-icon {
          color: hsl(var(--brand) / 0.5);
        }

        .approver-card {
          display: flex;
          align-items: center;
          gap: 12px;
          background: hsl(var(--bg-main)/0.4);
          padding: 12px;
          border-radius: 12px;
          border: 1px solid hsl(var(--border));
        }

        .app-level-badge {
          font-size: 10px;
          font-weight: 800;
          color: white;
          background: hsl(var(--brand));
          padding: 4px 8px;
          border-radius: 6px;
          text-transform: uppercase;
        }

        .tauze-switch {
          width: 44px;
          height: 24px;
          background: hsl(var(--border));
          border-radius: 12px;
          position: relative;
          transition: 0.3s;
        }

        .tauze-switch.active {
          background: #10b981;
        }

        .switch-handle {
          width: 20px;
          height: 20px;
          background: hsl(var(--bg-card));
          border-radius: 50%;
          position: absolute;
          top: 2px;
          left: 2px;
          transition: 0.3s;
          box-shadow: 0 2px 4px rgba(0,0,0,0.1);
        }

        .tauze-switch.active .switch-handle {
          transform: translateX(20px);
        }
      `}</style>
      </div>
    </SidePanel>
  );
};
