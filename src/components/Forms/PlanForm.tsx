import React, { useEffect } from 'react';
import { useFormDraft } from '../../hooks/useFormDraft';

import {
  Check,
  Server,
  Users,
  HardDrive,
  Building2,
  Activity,
  CheckSquare,
  Square,
  Globe,
  ShieldAlert,
  Star,
  PiggyBank,
  DollarSign,
  Map,
} from 'lucide-react';
import { SearchableSelect } from './SearchableSelect';
import { SidePanel } from '../Layout/SidePanel';
import { ToggleSwitch } from '../UI/ToggleSwitch';
import { SAAS_MODULES } from '../../config/saasModules';
import { CampoNumero } from '../Form/CampoNumero';
import toast from 'react-hot-toast';
import {
  CRIACOES_ALEM_DO_GADO,
  gravarLimitesDoPlano,
  lerLimitesDoPlano,
  type CampoDoLimite,
  type Situacao,
} from '../../utils/limitesPorCriacao';

interface PlanFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
  initialData?: any;
  isSubmitting?: boolean;
  actionId?: number;
}

export const PlanForm: React.FC<PlanFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialData,
  isSubmitting = false,
  actionId,
}) => {
  const INITIAL_FORM = {
    name: '',
    price: '',
    billingCycle: 'monthly',
    stripePlanId: '',
    pagarMePlanId: '',
    asaasPlanId: '',
    usersLimit: '',
    storageLimit: '',
    animalsLimit: '',
    companiesLimit: '',
    farmsLimit: '',
    pricePerUserExtra: '',
    pricePerAnimalExtra: '',
    modules: ['Dashboard', 'Administração'] as string[],
    features: '',
    // Novas regras de negócio avançadas
    isPublic: true,
    isRecommended: false,
    overagePolicy: 'auto_addon',
    setupFee: '',
    toleranciaAnimais: '',
    limitesPorCriacao: lerLimitesDoPlano(),
  };

  const { formData, setFormData, clearDraft } = useFormDraft({
    key: 'plan_form_admin',
    initialState: INITIAL_FORM,
    isOpen,
    isEditMode: !!initialData,
  });

  useEffect(() => {
    if (!isOpen || !initialData) {
      return;
    }

    setFormData({
      name: initialData.name || '',
      price: initialData.price || '',
      billingCycle: initialData.billing_cycle || 'monthly',
      stripePlanId: initialData.stripe_plan_id || '',
      pagarMePlanId: initialData.pagarme_plan_id || '',
      asaasPlanId: initialData.asaas_plan_id || '',
      usersLimit: initialData.users_limit || '',
      storageLimit: initialData.storage_gb || '',
      animalsLimit: initialData.animals_limit || '',
      companiesLimit: initialData.companies_limit || '',
      farmsLimit: initialData.farms_limit || '',
      pricePerUserExtra: initialData.price_per_user_extra || '',
      pricePerAnimalExtra: initialData.price_per_animal_extra || '',
      modules: initialData.modules || ['Dashboard', 'Administração'],
      features: Array.isArray(initialData.features)
        ? initialData.features.join('\n')
        : initialData.features || '',
      isPublic:
        initialData.is_public !== undefined
          ? initialData.is_public
          : (initialData.settings?.isPublic ?? true),
      isRecommended: initialData.settings?.isRecommended ?? false,
      overagePolicy:
        initialData.settings?.overagePolicy === 'soft_limit'
          ? 'auto_addon'
          : (initialData.settings?.overagePolicy ?? 'auto_addon'),
      setupFee: initialData.settings?.setupFee ?? '',
      toleranciaAnimais: initialData.settings?.tolerancia_animais ?? '',
      limitesPorCriacao: lerLimitesDoPlano(initialData.limites_criacao),
    });
  }, [isOpen, initialData]);

  // null = a lista de planos não conseguiu ler os limites: mostrar "não incluída" faria o salvamento apagá-los
  const limitesNaoLidos = !!initialData && initialData.limites_criacao === null;
  // rascunho guardado antes deste campo existir vem sem ele
  const limites = formData.limitesPorCriacao ?? lerLimitesDoPlano();
  const mudarLimite = (criacao: string, campo: Partial<CampoDoLimite>) =>
    setFormData({
      ...formData,
      limitesPorCriacao: { ...limites, [criacao]: { ...limites[criacao], ...campo } },
    });

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onCancel={() => {
        clearDraft();
        onClose();
      }}
      onSubmit={(e) => {
        e.preventDefault();
        const {
          isPublic,
          isRecommended,
          overagePolicy,
          setupFee,
          toleranciaAnimais,
          limitesPorCriacao: _limites,
          ...restData
        } = formData;
        const porCriacao = limitesNaoLidos ? null : gravarLimitesDoPlano(limites);
        if (porCriacao && 'falta' in porCriacao) {
          toast.error(`Informe quantos animais o plano permite em ${porCriacao.falta}.`);
          return;
        }
        clearDraft();
        onSubmit({
          ...restData,
          is_public: isPublic,
          limitesPorCriacao: porCriacao,
          features: restData.features.split('\n').filter((f) => f.trim()),
          settings: {
            // mantém as chaves que não têm campo aqui (sem_restricao, restringir_telas_no_servidor)
            ...(initialData?.settings ?? {}),
            isRecommended,
            overagePolicy,
            setupFee,
            tolerancia_animais: String(Math.max(0, Math.trunc(Number(toleranciaAnimais) || 0))),
          },
        });
      }}
      title={initialData ? 'Editar Plano SaaS' : 'Configurar Novo Plano'}
      icon={Server}
      submitLabel={initialData ? 'Salvar Alterações' : 'Criar Plano SaaS'}
      size="xlarge"
      loading={isSubmitting}
    >
      <div style={{ display: 'flex', flexDirection: 'column', gap: '32px' }}>
        {/* COMERCIAL */}
        <section className="tauze-form-section">
          <div className="tauze-section-header">
            <div className="tauze-section-badge">Comercial</div>
            <h4 className="tauze-section-title">Definições do Produto</h4>
          </div>

          <div className="tauze-input-grid grid-col-2">
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Server size={14} /> Nome do Plano
              </label>
              <input
                className="tauze-input"
                type="text"
                value={formData.name}
                onChange={(e) => setFormData({ ...formData, name: e.target.value })}
                placeholder="Ex: Pro, Enterprise..."
                autoFocus
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">
                <DollarSign size={14} /> Preço Mensal
              </label>
              <input
                className="tauze-input"
                type="text"
                value={formData.price}
                onChange={(e) => setFormData({ ...formData, price: e.target.value })}
                placeholder="R$ 999"
              />
            </div>
          </div>
        </section>

        {/* VISIBILIDADE E POLÍTICAS DE EXCEDENTE */}
        <section className="tauze-form-section">
          <div className="tauze-section-header">
            <div
              className="tauze-section-badge"
              style={{ background: 'hsl(var(--warning)/0.1)', color: 'hsl(var(--warning))' }}
            >
              Políticas
            </div>
            <h4 className="tauze-section-title">Regras de Venda & Excedente</h4>
          </div>

          <div
            style={{
              display: 'grid',
              gridTemplateColumns: '1fr 1fr',
              gap: '16px',
              marginBottom: '24px',
            }}
          >
            <div
              style={{
                padding: '16px',
                borderRadius: '12px',
                border: '1px solid hsl(var(--border))',
                background: 'hsl(var(--bg-main))',
              }}
            >
              <div
                style={{
                  display: 'flex',
                  justifyContent: 'space-between',
                  alignItems: 'center',
                  marginBottom: '8px',
                }}
              >
                <h5
                  style={{
                    margin: 0,
                    fontSize: '12px',
                    fontWeight: 800,
                    display: 'flex',
                    alignItems: 'center',
                    gap: '6px',
                  }}
                >
                  <Globe size={14} color="hsl(var(--brand))" /> Publicar no Site
                </h5>
                <ToggleSwitch
                  checked={formData.isPublic}
                  onChange={(val) => setFormData({ ...formData, isPublic: val })}
                  showStatus={false}
                />
              </div>
              <p style={{ margin: 0, fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                Se ativo, o plano fica visível publicamente na página de Pricing.
              </p>
            </div>

            <div
              style={{
                padding: '16px',
                borderRadius: '12px',
                border: '1px solid hsl(var(--border))',
                background: 'hsl(var(--bg-main))',
              }}
            >
              <div
                style={{
                  display: 'flex',
                  justifyContent: 'space-between',
                  alignItems: 'center',
                  marginBottom: '8px',
                }}
              >
                <h5
                  style={{
                    margin: 0,
                    fontSize: '12px',
                    fontWeight: 800,
                    display: 'flex',
                    alignItems: 'center',
                    gap: '6px',
                  }}
                >
                  <Star size={14} color="hsl(var(--warning))" /> Plano Recomendado
                </h5>
                <ToggleSwitch
                  checked={formData.isRecommended}
                  onChange={(val) => setFormData({ ...formData, isRecommended: val })}
                  showStatus={false}
                />
              </div>
              <p style={{ margin: 0, fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                Destaca este plano com o selo "Mais Popular" nas ofertas.
              </p>
            </div>
          </div>

          <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '16px' }}>
            <div className="tauze-field-group">
              <label className="tauze-label">
                <ShieldAlert size={14} /> Política de Excedente (Overage)
              </label>
              <SearchableSelect
                value={formData.overagePolicy}
                onChange={(val: any) => setFormData({ ...formData, overagePolicy: val })}
                options={[
                  { value: 'hard_limit', label: 'Bloquear Excedente (Requer compra de Add-on)' },
                  { value: 'auto_addon', label: 'Contratar Add-on Automaticamente' },
                ]}
              />
              <p style={{ margin: '6px 0 0', fontSize: '10px', color: 'hsl(var(--text-muted))' }}>
                Determina o comportamento ao atingir os limites de cadastro.
              </p>
            </div>

            <div className="tauze-field-group">
              <label className="tauze-label">
                <PiggyBank size={14} /> Taxa de Adesão (Setup Fee)
              </label>
              <input
                className="tauze-input"
                type="text"
                value={formData.setupFee}
                onChange={(e) => setFormData({ ...formData, setupFee: e.target.value })}
                placeholder="R$ 1.500 (Opcional)"
              />
              <p style={{ margin: '6px 0 0', fontSize: '10px', color: 'hsl(var(--text-muted))' }}>
                Cobrança única de Implantação/Setup.
              </p>
            </div>
          </div>
        </section>

        {/* LIMITES DE OPERAÇÃO */}
        <section className="tauze-form-section">
          <div className="tauze-section-header">
            <div className="tauze-section-badge">Limites</div>
            <h4 className="tauze-section-title">Regras de Operação</h4>
          </div>

          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(5, 1fr)', gap: '16px' }}>
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Users size={14} /> Qtd. de Usuários
              </label>
              <CampoNumero
                casas={0}
                className="tauze-input"
                value={formData.usersLimit}
                onChange={(e) => setFormData({ ...formData, usersLimit: e.target.value })}
                placeholder="Ex: 20"
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Activity size={14} /> Qtd. de Bovinos
              </label>
              <CampoNumero
                casas={0}
                className="tauze-input"
                value={formData.animalsLimit}
                onChange={(e) => setFormData({ ...formData, animalsLimit: e.target.value })}
                placeholder="Ex: 5000"
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="plano-tolerancia-animais">
                <Activity size={14} /> Tolerância de Bovinos
              </label>
              <CampoNumero
                casas={0}
                id="plano-tolerancia-animais"
                className="tauze-input"
                min={0}
                max={999999}
                value={formData.toleranciaAnimais}
                onChange={(e) => setFormData({ ...formData, toleranciaAnimais: e.target.value })}
                placeholder="0"
              />
              <p style={{ margin: '6px 0 0', fontSize: '10px', color: 'hsl(var(--text-muted))' }}>
                Quantos bovinos acima do limite ainda podem ser cadastrados.
              </p>
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Building2 size={14} /> Matrizes (CNPJ/CPF)
              </label>
              <CampoNumero
                casas={0}
                className="tauze-input"
                value={formData.companiesLimit}
                onChange={(e) => setFormData({ ...formData, companiesLimit: e.target.value })}
                placeholder="Ex: 2"
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Map size={14} /> Qtd. de Fazendas
              </label>
              <CampoNumero
                casas={0}
                className="tauze-input"
                value={formData.farmsLimit}
                onChange={(e) => setFormData({ ...formData, farmsLimit: e.target.value })}
                placeholder="Ex: 5"
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">
                <HardDrive size={14} /> Storage Base (GB)
              </label>
              <CampoNumero
                casas={0}
                className="tauze-input"
                value={formData.storageLimit}
                onChange={(e) => setFormData({ ...formData, storageLimit: e.target.value })}
                placeholder="Ex: 100"
              />
            </div>
          </div>
        </section>

        {/* LIMITE DAS OUTRAS CRIAÇÕES */}
        <section className="tauze-form-section">
          <div className="tauze-section-header">
            <div className="tauze-section-badge">Criações</div>
            <h4 className="tauze-section-title">Animais das Outras Criações</h4>
          </div>

          {limitesNaoLidos ? (
            <p role="alert" style={{ margin: 0, fontSize: '12px', color: 'hsl(var(--danger))' }}>
              Não foi possível ler os limites deste plano. Salvar agora mantém os que estão
              gravados.
            </p>
          ) : (
            <>
              <div className="tauze-input-grid grid-col-3">
                {CRIACOES_ALEM_DO_GADO.map(({ id, nome }) => (
                  <div className="tauze-field-group" key={id}>
                    <label className="tauze-label" htmlFor={`plano-limite-${id}`}>
                      <Activity size={14} /> {nome}
                    </label>
                    <SearchableSelect
                      ariaLabel={`${nome} no plano`}
                      value={limites[id].situacao}
                      onChange={(v) => mudarLimite(id, { situacao: v as Situacao })}
                      options={[
                        { value: 'fora', label: 'Não incluída' },
                        { value: 'limite', label: 'Com limite' },
                        { value: 'livre', label: 'Sem limite' },
                      ]}
                    />
                    {limites[id].situacao === 'limite' && (
                      <CampoNumero
                        casas={0}
                        id={`plano-limite-${id}`}
                        className="tauze-input"
                        min={1}
                        value={limites[id].limite}
                        onChange={(e) => mudarLimite(id, { limite: e.target.value })}
                        placeholder="Quantos animais"
                      />
                    )}
                  </div>
                ))}
              </div>
              <p style={{ margin: '8px 0 0', fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                {Number(formData.animalsLimit) > 0
                  ? 'Cada criação tem o seu limite. Uma cheia não bloqueia as outras. Estes limites não aparecem no site.'
                  : 'Este plano não limita bovinos. Enquanto for assim, as outras criações também ficam sem limite.'}
              </p>
            </>
          )}
        </section>

        {/* FINANCEIRO E GATEWAY */}
        <section className="tauze-form-section">
          <div className="tauze-section-header">
            <div className="tauze-section-badge">Financeiro & gateway</div>
            <h4 className="tauze-section-title">Regras de Cobrança & Integrações</h4>
          </div>

          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(4, 1fr)', gap: '16px' }}>
            <div className="tauze-field-group">
              <label className="tauze-label">ID do Plano (Stripe)</label>
              <input
                type="text"
                className="tauze-input"
                placeholder="price_1HhG..."
                value={formData.stripePlanId}
                onChange={(e) => setFormData({ ...formData, stripePlanId: e.target.value })}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">ID do Plano (Pagar.me)</label>
              <input
                type="text"
                className="tauze-input"
                placeholder="plan_..."
                value={formData.pagarMePlanId}
                onChange={(e) => setFormData({ ...formData, pagarMePlanId: e.target.value })}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">ID do Plano (Asaas)</label>
              <input
                type="text"
                className="tauze-input"
                placeholder="sub_..."
                value={formData.asaasPlanId}
                onChange={(e) => setFormData({ ...formData, asaasPlanId: e.target.value })}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">Ciclo de Cobrança</label>
              <SearchableSelect
                value={formData.billingCycle}
                onChange={(val: any) => setFormData({ ...formData, billingCycle: val })}
                options={[
                  { value: 'monthly', label: 'Mensal' },
                  { value: 'annual', label: 'Anual' },
                ]}
              />
            </div>
          </div>
        </section>

        {/* MÓDULOS ECOSSISTEMA */}
        <section className="tauze-form-section">
          <div className="tauze-section-header">
            <div className="tauze-section-badge">Ecossistema</div>
            <h4 className="tauze-section-title">Módulos de Acesso Default</h4>
          </div>

          <div
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: '16px',
            }}
          >
            {SAAS_MODULES.map((module) => {
              // Verifica se o módulo pai está ativo
              const isParentActive = formData.modules.includes(module.id);

              const handleParentToggle = () => {
                let nextModules = [...formData.modules];
                if (isParentActive) {
                  // Desmarca o pai e TODOS os filhos
                  nextModules = nextModules.filter(
                    (m) => m !== module.id && !module.submodules.some((sub) => sub.id === m)
                  );
                } else {
                  // Marca o pai e TODOS os filhos
                  if (!nextModules.includes(module.id)) {
                    nextModules.push(module.id);
                  }
                  module.submodules.forEach((sub) => {
                    if (!nextModules.includes(sub.id)) {
                      nextModules.push(sub.id);
                    }
                  });
                }
                setFormData({ ...formData, modules: nextModules });
              };

              return (
                <div
                  key={module.id}
                  style={{ display: 'flex', flexDirection: 'column', gap: '8px' }}
                >
                  {/* MÓDULO PAI */}
                  <button
                    type="button"
                    onClick={handleParentToggle}
                    style={{
                      display: 'flex',
                      alignItems: 'center',
                      gap: '12px',
                      padding: '12px 16px',
                      borderRadius: '10px',
                      border: '1px solid',
                      borderColor: isParentActive ? 'hsl(var(--brand))' : 'hsl(var(--border))',
                      background: isParentActive
                        ? 'hsl(var(--brand) / 0.05)'
                        : 'hsl(var(--bg-main))',
                      color: isParentActive ? 'hsl(var(--brand))' : 'hsl(var(--text-main))',
                      fontSize: '14px',
                      fontWeight: 800,
                      transition: 'all 0.2s cubic-bezier(0.4, 0, 0.2, 1)',
                      textAlign: 'left',
                      cursor: 'pointer',
                    }}
                  >
                    {isParentActive ? (
                      <CheckSquare size={18} color="hsl(var(--brand))" />
                    ) : (
                      <Square size={18} color="hsl(var(--text-muted))" />
                    )}
                    {module.label}
                  </button>

                  {/* SUBMÓDULOS */}
                  {module.submodules.length > 0 && isParentActive && (
                    <div
                      style={{
                        display: 'grid',
                        gridTemplateColumns: 'repeat(auto-fill, minmax(200px, 1fr))',
                        gap: '8px',
                        paddingLeft: '32px',
                      }}
                    >
                      {module.submodules.map((sub) => {
                        const isSubActive = formData.modules.includes(sub.id);

                        const handleSubToggle = () => {
                          let nextModules = [...formData.modules];
                          if (isSubActive) {
                            nextModules = nextModules.filter((m) => m !== sub.id);
                          } else {
                            nextModules.push(sub.id);
                          }
                          setFormData({ ...formData, modules: nextModules });
                        };

                        return (
                          <button
                            key={sub.id}
                            type="button"
                            onClick={handleSubToggle}
                            style={{
                              display: 'flex',
                              alignItems: 'center',
                              gap: '8px',
                              padding: '8px 12px',
                              borderRadius: '8px',
                              border: '1px solid',
                              borderColor: isSubActive
                                ? 'hsl(var(--brand) / 0.3)'
                                : 'hsl(var(--border))',
                              background: isSubActive ? 'hsl(var(--brand) / 0.02)' : 'transparent',
                              color: isSubActive
                                ? 'hsl(var(--text-main))'
                                : 'hsl(var(--text-muted))',
                              fontSize: '12px',
                              fontWeight: 600,
                              textAlign: 'left',
                              cursor: 'pointer',
                            }}
                          >
                            {isSubActive ? (
                              <CheckSquare size={14} color="hsl(var(--brand))" />
                            ) : (
                              <Square size={14} color="hsl(var(--text-muted))" />
                            )}
                            {sub.label}
                          </button>
                        );
                      })}
                    </div>
                  )}
                </div>
              );
            })}
          </div>
        </section>

        {/* NOTAS COMERCIAIS */}
        <section className="tauze-form-section">
          <div className="tauze-section-header">
            <div className="tauze-section-badge">Extras</div>
            <h4 className="tauze-section-title">Notas Comerciais</h4>
          </div>
          <div style={{ display: 'grid', gridTemplateColumns: '1fr', gap: '12px' }}>
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Check size={14} /> Funcionalidades Inclusas (Linha por linha)
              </label>
              <textarea
                className="tauze-input tauze-textarea"
                style={{ minHeight: '100px' }}
                value={formData.features}
                onChange={(e) => setFormData({ ...formData, features: e.target.value })}
                placeholder="Ex: Suporte 24h&#10;Consultoria Técnica..."
              />
            </div>
          </div>
        </section>
      </div>
    </SidePanel>
  );
};
