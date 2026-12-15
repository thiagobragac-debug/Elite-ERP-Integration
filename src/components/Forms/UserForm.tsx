import React, { useState, useEffect } from 'react';
import { useFormDraft } from '../../hooks/useFormDraft';

import {
  UserPlus,
  Mail,
  Building2,
  Shield,
  Camera,
  CheckCircle2,
  User,
  Tag,
  Activity,
  Briefcase,
} from 'lucide-react';
import { SidePanel } from '../Layout/SidePanel';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { ToggleSwitch } from '../UI/ToggleSwitch';
import { SearchableSelect } from './SearchableSelect';

interface UserFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
  initialData?: any;
  actionId?: number;
}

export const UserForm: React.FC<UserFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialData,
  actionId,
}) => {
  const { activeFarm, farms, activeTenantId } = useTenant();
  const INITIAL_FORM = {
    name: '',
    email: '',
    phone: '',
    profile_id: '',
    status: 'active',
    company_id: '',
    fazendas_permitidas: [] as string[],
    cargo_id: '',
    // 'admin' = administrador (acesso total); 'perfil' = acesso conforme o perfil escolhido.
    access_type: 'perfil' as 'perfil' | 'admin',
  };
  const { formData, setFormData, clearDraft } = useFormDraft({
    key: `user_form_${activeTenantId}`,
    initialState: INITIAL_FORM,
    isOpen,
    isEditMode: !!initialData,
  });
  const [profiles, setProfiles] = useState<any[]>([]);
  const [cargos, setCargos] = useState<any[]>([]);

  useEffect(() => {
    if (!isOpen || !initialData) {
      return;
    }
    let fazendas: string[] = [];
    if (Array.isArray(initialData.fazendas_permitidas)) {
      fazendas = initialData.fazendas_permitidas;
    } else if (typeof initialData.fazendas_permitidas === 'string') {
      try {
        fazendas = JSON.parse(initialData.fazendas_permitidas);
      } catch (e) {
        fazendas = [];
      }
    }
    if (!Array.isArray(fazendas)) {
      fazendas = [];
    }

    setFormData({
      name: initialData.name || '',
      email: initialData.email || '',
      phone: initialData.phone || '',
      profile_id: initialData.perfil_id || '',
      status: initialData.status || 'active',
      company_id: initialData.unidade_id || '',
      fazendas_permitidas: fazendas,
      cargo_id: initialData.cargo_id || '',
      access_type: ['ADMIN', 'ADMINISTRADOR'].includes(
        String(initialData.base_role ?? '').toUpperCase()
      )
        ? 'admin'
        : 'perfil',
    });
  }, [isOpen, initialData]);

  const fetchProfiles = async () => {
    if (!activeTenantId) {
      return;
    }
    const { data, error } = await supabase
      .from('perfis_usuario')
      .select('id, nome')
      .eq('tenant_id', activeTenantId);

    if (data && !error) {
      setProfiles(data.map((p) => ({ id: p.id, name: p.nome })));
    } else {
      setProfiles([]);
    }
  };

  const fetchCargos = async () => {
    if (!activeTenantId) {
      return;
    }
    const { data, error } = await supabase
      .from('cargos')
      .select('id, nome')
      .eq('tenant_id', activeTenantId)
      .eq('is_active', true);

    if (data && !error) {
      setCargos(data.map((c) => ({ id: c.id, name: c.nome })));
    } else {
      setCargos([]);
    }
  };

  useEffect(() => {
    if (isOpen) {
      queueMicrotask(() => {
        fetchProfiles();
        fetchCargos();
      });
    }
  }, [isOpen]);

  const [loading, setLoading] = useState(false);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setLoading(true);
    try {
      await onSubmit(formData);
      clearDraft();
    } finally {
      setLoading(false);
    }
  };

  return (
    <SidePanel
      size="medium"
      isOpen={isOpen}
      onClose={onClose}
      onCancel={() => {
        clearDraft();
        onClose();
      }}
      onSubmit={handleSubmit}
      title={initialData ? 'Editar Usuário' : 'Convidar Novo Usuário'}
      subtitle={
        initialData
          ? 'Atualize as permissões e dados de acesso deste usuário.'
          : 'O usuário receberá um convite por e-mail para acessar o sistema.'
      }
      icon={initialData ? User : UserPlus}
      loading={loading}
      submitLabel={initialData ? 'Salvar Alterações' : 'Enviar Convite'}
    >
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 01</div>
          <h4 className="tauze-section-title">Dados Pessoais</h4>
        </div>

        <div className="tauze-field-group full-width">
          <label className="tauze-label">
            <User size={14} /> Nome Completo
          </label>
          <input
            type="text"
            className="tauze-input"
            placeholder="Ex: João da Silva..."
            value={formData.name}
            onChange={(e) => setFormData({ ...formData, name: e.target.value })}
            required
          />
        </div>

        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Mail size={14} /> E-mail Profissional
            </label>
            <input
              type="email"
              className="tauze-input"
              placeholder="email@empresa.com.br"
              value={formData.email}
              onChange={(e) => setFormData({ ...formData, email: e.target.value })}
              required
            />
          </div>

          {/* Telefone removido: não existe coluna em profiles e o valor nunca era gravado. */}
        </div>
      </section>

      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 02</div>
          <h4 className="tauze-section-title">Permissões de Acesso</h4>
        </div>

        <div className="tauze-field-group full-width">
          <label className="tauze-label">
            <Shield size={14} /> Tipo de acesso
          </label>
          <SearchableSelect
            value={formData.access_type}
            onChange={(val: any) =>
              setFormData({ ...formData, access_type: val === 'admin' ? 'admin' : 'perfil' })
            }
            options={[
              { value: 'perfil', label: 'Por perfil (só o que o perfil permite)' },
              { value: 'admin', label: 'Administrador (acesso total)' },
            ]}
          />
          {formData.access_type === 'admin' && (
            <p style={{ fontSize: '11px', color: 'hsl(var(--text-muted))', marginTop: '6px' }}>
              O administrador vê e altera tudo, inclusive usuários e configurações. A conta precisa
              de pelo menos um administrador ativo.
            </p>
          )}
        </div>

        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Shield size={14} /> Perfil de Acesso
            </label>
            <SearchableSelect
              value={formData.profile_id}
              onChange={(val: any) => setFormData({ ...formData, profile_id: val })}
              options={[
                { value: ``, label: `Selecione um perfil...` },
                ...(profiles || []).map((p) => ({ value: String(p.id), label: String(p.name) })),
              ]}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Briefcase size={14} /> Cargo / Função
            </label>
            <SearchableSelect
              value={formData.cargo_id}
              onChange={(val: any) => setFormData({ ...formData, cargo_id: val })}
              options={[
                { value: ``, label: `Nenhum cargo...` },
                ...(cargos || []).map((c) => ({ value: String(c.id), label: String(c.name) })),
              ]}
            />
          </div>
        </div>

        <div className="tauze-field-group full-width">
          <label className="tauze-label">
            <Building2 size={14} /> Fazendas Permitidas (Acesso Restrito)
          </label>
          <div
            style={{
              display: 'grid',
              gridTemplateColumns: 'repeat(auto-fill, minmax(200px, 1fr))',
              gap: '10px',
              marginTop: '8px',
            }}
          >
            {farms.map((farm) => (
              <label
                key={farm.id}
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: '8px',
                  cursor: 'pointer',
                  fontSize: '13px',
                  background: 'hsl(var(--bg-main))',
                  padding: '10px',
                  borderRadius: '8px',
                  border: '1px solid hsl(var(--border))',
                }}
              >
                <input
                  type="checkbox"
                  checked={formData.fazendas_permitidas.includes(farm.id)}
                  onChange={(e) => {
                    const newPermitidas = e.target.checked
                      ? [...formData.fazendas_permitidas, farm.id]
                      : formData.fazendas_permitidas.filter((id) => id !== farm.id);
                    setFormData({ ...formData, fazendas_permitidas: newPermitidas });
                  }}
                  style={{ width: '16px', height: '16px', accentColor: 'hsl(var(--brand))' }}
                />
                {farm.name}
              </label>
            ))}
            {farms.length === 0 && (
              <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                Nenhuma fazenda cadastrada.
              </span>
            )}
          </div>
          <p style={{ fontSize: '11px', color: 'hsl(var(--text-muted))', marginTop: '6px' }}>
            Sem nenhuma marcada, o usuário enxerga todas as fazendas. Marcando, ele vê e lança dados
            só nas fazendas escolhidas.
          </p>
        </div>
      </section>

      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 03</div>
          <h4 className="tauze-section-title">Controle</h4>
        </div>

        <div className="tauze-field-group full-width">
          <label className="tauze-label">
            <Activity size={14} /> Status do Usuário
          </label>
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'space-between',
              padding: '14px 18px',
              borderRadius: 12,
              border: `2px solid ${formData.status === 'active' ? '#10b98130' : '#ef444430'}`,
              background: formData.status === 'active' ? '#10b98108' : '#ef444408',
              transition: 'all 0.25s ease',
            }}
          >
            <div>
              <div style={{ fontSize: 13, fontWeight: 700, color: 'hsl(var(--text-main))' }}>
                {formData.status === 'active' ? 'Conta Ativa' : 'Conta Bloqueada'}
              </div>
              <div style={{ fontSize: 11, color: 'hsl(var(--text-muted))', marginTop: 2 }}>
                {formData.status === 'active'
                  ? 'Usuário pode acessar o sistema normalmente'
                  : 'Login bloqueado — usuário não consegue entrar'}
              </div>
            </div>
            <ToggleSwitch
              checked={formData.status === 'active'}
              onChange={(val: any) =>
                setFormData({ ...formData, status: val ? 'active' : 'inactive' })
              }
              size="lg"
              labelOn="Ativo"
              labelOff="Inativo"
              showStatus={false}
            />
          </div>
        </div>
      </section>
    </SidePanel>
  );
};
