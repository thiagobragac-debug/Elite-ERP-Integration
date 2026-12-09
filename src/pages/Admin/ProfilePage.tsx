import React, { useEffect, useState } from 'react';

import { User, Monitor, Lock, Save } from 'lucide-react';
import { motion } from 'framer-motion';
import toast from 'react-hot-toast';
import { useTenant } from '../../contexts/TenantContext';
import { useTheme } from '../../contexts/ThemeContext';
import { supabase } from '../../lib/supabase';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { hasOptedOut, optInAnalytics, optOutAnalytics } from '../../lib/analytics';
import { SegurancaPerfil } from './profile/SegurancaPerfil';

const rotuloPapel = (papel?: string | null) => {
  const p = String(papel ?? '').toUpperCase();
  if (p === 'SAAS_ADMIN') {
    return 'Administrador do SaaS';
  }
  if (p === 'ADMIN' || p === 'ADMINISTRADOR') {
    return 'Administrador';
  }
  return 'Usuário';
};

export const ProfilePage: React.FC = () => {
  const { userProfile, refreshProfile } = useTenant();
  const { theme, toggleTheme } = useTheme();
  const [activeSubTab, setActiveSubTab] = useState<'info' | 'pref' | 'security'>('info');

  const telefoneSalvo = String(
    (userProfile?.settings as Record<string, unknown> | null)?.telefone ?? ''
  );
  const [formData, setFormData] = useState({
    name: userProfile?.full_name || '',
    phone: telefoneSalvo,
  });
  // O perfil chega depois da tela: preenche quando carregar (sem sobrescrever o que a pessoa digitou).
  const [preencheu, setPreencheu] = useState(!!userProfile);
  useEffect(() => {
    if (userProfile && !preencheu) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- preenche o formulário quando o perfil chega
      setFormData({ name: userProfile.full_name || '', phone: telefoneSalvo });
      setPreencheu(true);
    }
  }, [userProfile, preencheu, telefoneSalvo]);

  // Análise de uso (PostHog): desativável de verdade; a escolha vale neste navegador.
  const [shareUsage, setShareUsage] = useState(() => !hasOptedOut());
  const toggleShareUsage = () => {
    if (shareUsage) {
      optOutAnalytics();
    } else {
      optInAnalytics();
    }
    setShareUsage(!shareUsage);
  };

  const [isSaving, setIsSaving] = useState(false);
  const [saved, setSaved] = useState(false);

  const handleSave = async () => {
    if (!userProfile?.id) {
      return;
    }
    const nome = formData.name.trim();
    if (!nome) {
      toast.error('Informe o seu nome.');
      return;
    }
    setIsSaving(true);
    const { error } = await supabase
      .from('profiles')
      .update({
        full_name: nome,
        settings: { ...(userProfile.settings ?? {}), telefone: formData.phone.trim() },
      })
      .eq('id', userProfile.id);
    if (error) {
      setIsSaving(false);
      toast.error('Não foi possível salvar. Tente de novo.');
      return;
    }
    await supabase.auth.updateUser({ data: { full_name: nome } });
    await refreshProfile();
    setIsSaving(false);
    setSaved(true);
    setTimeout(() => setSaved(false), 3000);
  };

  return (
    <div className="profile-page-container">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Administração', href: '/admin/intelligence' },
              { label: 'Meu Perfil' },
            ]}
          />
          <h1 className="page-title">Meu Perfil</h1>
          <p className="page-subtitle">
            Seus dados, sua senha, a verificação em duas etapas e os acessos à sua conta.
          </p>
        </div>
      </header>

      <div className="profile-layout-grid">
        {/* Left Sidebar - Quick Info */}
        <div className="profile-aside">
          <div className="profile-card main-info">
            <div className="avatar-section">
              <div className="avatar-circle">{userProfile?.full_name?.charAt(0) || 'U'}</div>
              <h3>{userProfile?.full_name}</h3>
              <span className="role-badge">{rotuloPapel(userProfile?.role)}</span>
            </div>

            <nav className="profile-nav">
              <button
                className={`nav-item ${activeSubTab === 'info' ? 'active' : ''}`}
                onClick={() => setActiveSubTab('info')}
              >
                <User size={18} />
                <span>Dados Pessoais</span>
              </button>
              <button
                className={`nav-item ${activeSubTab === 'pref' ? 'active' : ''}`}
                onClick={() => setActiveSubTab('pref')}
              >
                <Monitor size={18} />
                <span>Preferências</span>
              </button>
              <button
                className={`nav-item ${activeSubTab === 'security' ? 'active' : ''}`}
                onClick={() => setActiveSubTab('security')}
              >
                <Lock size={18} />
                <span>Segurança</span>
              </button>
            </nav>
          </div>
        </div>

        {/* Main Content Area */}
        <div className="profile-main">
          {activeSubTab === 'info' && (
            <motion.div
              initial={{ opacity: 0, x: 10 }}
              animate={{ opacity: 1, x: 0 }}
              className="content-panel"
            >
              <div className="panel-header">
                <h3>Informações Básicas</h3>
                <p>Estes dados são usados para identificação em relatórios e auditorias.</p>
              </div>

              <div className="fields-grid">
                <div className="tauze-field">
                  <label>Nome Completo</label>
                  <input
                    type="text"
                    value={formData.name}
                    onChange={(e) => setFormData({ ...formData, name: e.target.value })}
                  />
                </div>
                <div className="tauze-field">
                  <label>E-mail (Principal)</label>
                  <input type="email" value={userProfile?.email ?? ''} readOnly disabled />
                </div>
                <div className="tauze-field">
                  <label>Telefone / WhatsApp</label>
                  <input
                    type="text"
                    placeholder="(00) 00000-0000"
                    value={formData.phone}
                    onChange={(e) => setFormData({ ...formData, phone: e.target.value })}
                  />
                </div>
                <div className="tauze-field">
                  <label>Tipo de acesso</label>
                  <input type="text" value={rotuloPapel(userProfile?.role)} readOnly disabled />
                </div>
              </div>

              <div className="panel-footer">
                <button
                  className={`primary-btn ${saved ? 'success' : ''}`}
                  onClick={() => void handleSave()}
                  disabled={isSaving}
                  style={saved ? { background: '#16a34a', borderColor: '#16a34a' } : {}}
                >
                  <Save size={18} />
                  {isSaving ? 'Salvando…' : saved ? 'Alterações salvas' : 'Salvar alterações'}
                </button>
              </div>
            </motion.div>
          )}

          {activeSubTab === 'pref' && (
            <motion.div
              initial={{ opacity: 0, x: 10 }}
              animate={{ opacity: 1, x: 0 }}
              className="content-panel"
            >
              <div className="panel-header">
                <h3>Preferências de Interface</h3>
                <p>Personalize como o sistema se comporta para você.</p>
              </div>

              <div className="switches-list">
                <div className="pref-switch" onClick={toggleTheme} style={{ cursor: 'pointer' }}>
                  <div className="info">
                    <span className="t">Tema escuro</span>
                    <span className="d">Muda as cores do sistema neste navegador.</span>
                  </div>
                  <div className={`toggle ${theme === 'dark' ? 'active' : ''}`} />
                </div>
                <div
                  className="pref-switch"
                  onClick={toggleShareUsage}
                  style={{ cursor: 'pointer' }}
                >
                  <div className="info">
                    <span className="t">Compartilhar dados de uso</span>
                    <span className="d">
                      Ajuda a melhorar o produto (sem e-mail e sem gravação de tela). Vale para este
                      navegador.
                    </span>
                  </div>
                  <div className={`toggle ${shareUsage ? 'active' : ''}`} />
                </div>
              </div>
            </motion.div>
          )}

          {activeSubTab === 'security' && (
            <motion.div
              initial={{ opacity: 0, x: 10 }}
              animate={{ opacity: 1, x: 0 }}
              className="content-panel"
            >
              <div className="panel-header">
                <h3>Segurança da conta</h3>
                <p>Senha, verificação em duas etapas e os aparelhos conectados.</p>
              </div>

              <SegurancaPerfil />
            </motion.div>
          )}
        </div>
      </div>

      <style>{`
        .profile-page-container { padding: 0; }
        .profile-layout-grid {
          display: grid;
          grid-template-columns: 320px 1fr;
          gap: 32px;
          margin-top: 32px;
        }

        .profile-card {
          background: hsl(var(--bg-card));
          border-radius: 32px;
          border: 1px solid #f1f5f9;
          padding: 32px;
          box-shadow: 0 4px 20px rgba(0,0,0,0.02);
        }
        [data-theme='dark'] .profile-card {
          background: #1e293b;
          border-color: #334155;
        }

        .avatar-section {
          text-align: center;
          margin-bottom: 40px;
        }

        .avatar-circle {
          width: 120px;
          height: 120px;
          background: #0f172a;
          color: white;
          border-radius: 44px;
          margin: 0 auto 24px;
          display: flex;
          align-items: center;
          justify-content: center;
          font-size: 48px;
          font-weight: 800;
          position: relative;
        }
        [data-theme='dark'] .avatar-circle {
          background: #020617;
        }

        .avatar-edit-btn {
          position: absolute;
          bottom: -4px;
          right: -4px;
          width: 36px;
          height: 36px;
          background: hsl(var(--bg-card));
          border: 1px solid hsl(var(--border));
          border-radius: 12px;
          display: flex;
          align-items: center;
          justify-content: center;
          box-shadow: 0 4px 12px rgba(0,0,0,0.1);
        }
        [data-theme='dark'] .avatar-edit-btn {
          background: #334155;
          border-color: #475569;
          color: white;
        }

        .avatar-section h3 { font-size: 20px; font-weight: 900; color: #1e293b; margin-bottom: 8px; }
        [data-theme='dark'] .avatar-section h3 { color: #f8fafc; }

        .role-badge {
          display: inline-block;
          padding: 6px 16px;
          background: #f0fdf4;
          color: #16a34a;
          border-radius: 100px;
          font-size: 11px;
          font-weight: 900;
          text-transform: uppercase;
          letter-spacing: 0.05em;
        }
        [data-theme='dark'] .role-badge {
          background: rgba(22, 163, 74, 0.2);
        }

        .profile-nav {
          display: flex;
          flex-direction: column;
          gap: 8px;
        }

        .nav-item {
          display: flex;
          align-items: center;
          gap: 12px;
          padding: 14px 20px;
          border-radius: 16px;
          color: #64748b;
          font-weight: 700;
          transition: 0.2s;
          background: transparent;
        }

        .nav-item:hover { background: hsl(var(--bg-main)); color: #1e293b; }
        [data-theme='dark'] .nav-item:hover { background: #334155; color: #f8fafc; }
        .nav-item.active { background: #0f172a; color: white; }
        [data-theme='dark'] .nav-item.active { background: #16a34a; color: white; }

        .content-panel {
          background: hsl(var(--bg-card));
          border-radius: 32px;
          border: 1px solid #f1f5f9;
          padding: 40px;
          min-height: 500px;
          display: flex;
          flex-direction: column;
        }
        [data-theme='dark'] .content-panel {
          background: #1e293b;
          border-color: #334155;
        }

        .panel-header { margin-bottom: 32px; border-bottom: 1px solid #f1f5f9; padding-bottom: 24px; }
        [data-theme='dark'] .panel-header { border-color: #334155; }
        .panel-header h3 { font-size: 22px; font-weight: 900; color: #1e293b; margin-bottom: 8px; }
        [data-theme='dark'] .panel-header h3 { color: #f8fafc; }
        .panel-header p { color: #64748b; font-size: 14px; font-weight: 500; }
        [data-theme='dark'] .panel-header p { color: #94a3b8; }

        .fields-grid {
          display: grid;
          grid-template-columns: 1fr 1fr;
          gap: 24px;
        }

        .tauze-field label { display: block; font-size: 11px; font-weight: 800; color: #94a3b8; margin-bottom: 10px; text-transform: uppercase; }
        .tauze-field input {
          width: 100%;
          padding: 14px 20px;
          background: hsl(var(--bg-main));
          border: 2px solid #f1f5f9;
          border-radius: 16px;
          font-size: 15px;
          font-weight: 700;
          color: #1e293b;
          outline: none;
          transition: 0.2s;
        }
        [data-theme='dark'] .tauze-field input {
          background: #0f172a;
          border-color: #1e293b;
          color: #f8fafc;
        }
        .tauze-field input:focus { border-color: #16a34a; background: hsl(var(--bg-card)); }
        [data-theme='dark'] .tauze-field input:focus { background: #1e293b; border-color: #16a34a; }
        .tauze-field input:disabled { opacity: 0.5; cursor: not-allowed; }

        .panel-footer { margin-top: auto; padding-top: 40px; border-top: 1px solid #f1f5f9; }
        [data-theme='dark'] .panel-footer { border-color: #334155; }

        .switches-list { display: flex; flex-direction: column; gap: 16px; }
        .pref-switch {
          display: flex;
          justify-content: space-between;
          align-items: center;
          padding: 24px;
          background: hsl(var(--bg-main));
          border-radius: 24px;
          border: 1px solid #f1f5f9;
        }
        [data-theme='dark'] .pref-switch {
          background: #0f172a;
          border-color: #1e293b;
        }
        .pref-switch .t { display: block; font-size: 15px; font-weight: 800; color: #1e293b; margin-bottom: 4px; }
        [data-theme='dark'] .pref-switch .t { color: #f8fafc; }
        .pref-switch .d { display: block; font-size: 12px; color: #64748b; font-weight: 600; }
        [data-theme='dark'] .pref-switch .d { color: #94a3b8; }

        .toggle { width: 50px; height: 26px; background: #e2e8f0; border-radius: 20px; position: relative; cursor: pointer; transition: 0.3s; }
        [data-theme='dark'] .toggle { background: #334155; }
        .toggle::after { content: ''; position: absolute; left: 4px; top: 4px; width: 18px; height: 18px; background: hsl(var(--bg-card)); border-radius: 50%; transition: 0.3s; }
        .toggle.active { background: #16a34a; }
        .toggle.active::after { left: 28px; }
      `}</style>
    </div>
  );
};
