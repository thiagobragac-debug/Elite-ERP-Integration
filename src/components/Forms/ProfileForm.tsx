import React, { useState, useEffect } from 'react';
import { useFormDraft } from '../../hooks/useFormDraft';

import {
  Shield,
  Lock,
  CheckCircle2,
  AlertCircle,
  FileText,
  Globe,
  MapPin,
  Eye,
  Edit2,
  CheckSquare,
  Trash2,
  Copy,
} from 'lucide-react';
import { acoesRequisicao } from '../../lib/estoqueConsultas';
import { SidePanel } from '../Layout/SidePanel';
import { SearchableSelect } from './SearchableSelect';

interface ProfileFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
  initialData?: any;
  actionId?: number;
}

const MODULES = [
  { id: 'bovinocultura', label: 'Bovinocultura & Lotes', actions: ['read', 'write', 'delete'] },
  { id: 'financeiro', label: 'Gestão Financeira', actions: ['read', 'write', 'approve', 'delete'] },
  // FIN-05: quem não marcar estas duas segue a permissão geral do Financeiro; marcar só "ver" tira a ação.
  { id: 'financeiro_baixa', label: 'Financeiro: baixar títulos', actions: ['read', 'write'] },
  {
    id: 'financeiro_estorno',
    label: 'Financeiro: estornar e ajustar saldo',
    actions: ['read', 'write'],
  },
  {
    id: 'comercial',
    label: 'Comercial & Contratos',
    actions: ['read', 'write', 'approve', 'delete'],
  },
  {
    id: 'compras',
    label: 'Suprimentos & Compras',
    actions: ['read', 'write', 'approve', 'delete'],
  },
  {
    id: 'logistica',
    label: 'Estoque & Armazéns',
    actions: ['read', 'write', 'approve', 'delete'],
  },
  // EST-25: quem só requisita materiais (celular do campo). O servidor pede a ação `create`.
  {
    id: 'logistica_requisicao',
    label: 'Estoque: só requisitar materiais',
    actions: ['read', 'write'],
  },
  { id: 'frota', label: 'Máquinas & Frota', actions: ['read', 'write', 'delete'] },
  // FRO-24: quem não marcar estas duas segue a permissão geral da Frota; marcar restringe só a tela.
  { id: 'frota_fretes', label: 'Frota: fretes', actions: ['read', 'write', 'delete'] },
  { id: 'frota_bomba', label: 'Frota: bomba interna', actions: ['read', 'write', 'delete'] },
  { id: 'mercado', label: 'Mercado & Cotações', actions: ['read', 'write', 'delete'] },
  // ADM-11: a Administração se divide como o servidor já divide (fn_pode_modulo).
  {
    id: 'admin_users',
    label: 'Administração: usuários e perfis',
    actions: ['read', 'write', 'delete'],
  },
  {
    id: 'admin_config',
    label: 'Administração: empresas, fazendas e configurações',
    actions: ['read', 'write', 'delete'],
  },
  { id: 'admin_billing', label: 'Administração: assinatura e faturas', actions: ['read', 'write'] },
  { id: 'admin_audit', label: 'Administração: auditoria', actions: ['read'] },
];

const ADMIN_IDS = MODULES.filter((m) => m.id.startsWith('admin_')).map((m) => m.id);

/** Perfil antigo com a chave única "admin": vira as quatro chaves, com as ações que cada uma aceita. */
export function expandirAdministracao(perms: Record<string, string[]>): Record<string, string[]> {
  const saida = { ...perms };
  const geral = saida.admin;
  delete saida.admin;
  if (Array.isArray(geral) && geral.length > 0) {
    MODULES.filter((m) => ADMIN_IDS.includes(m.id)).forEach((m) => {
      if (!saida[m.id]) {
        saida[m.id] = geral.filter((a) => m.actions.includes(a));
      }
    });
  }
  return saida;
}

const BOV_TELAS = [
  { id: 'dashboard', label: 'Dashboard (indicadores)' },
  { id: 'animais', label: 'Animais' },
  { id: 'lotes', label: 'Lotes' },
  { id: 'pastos', label: 'Pastos' },
  { id: 'pesagem', label: 'Pesagem & GMD' },
  { id: 'nutricao', label: 'Nutrição' },
  { id: 'sanidade', label: 'Sanidade' },
  { id: 'reproducao', label: 'Reprodução' },
  { id: 'confinamento', label: 'Confinamento' },
  { id: 'romaneios', label: 'Embarques & Romaneios' },
  { id: 'compras', label: 'Compra de animais' },
];

const TEMPLATES = [
  { value: 'none', label: 'Começar do Zero' },
  { value: 'admin', label: 'Administrador Total' },
  { value: 'proprietario', label: 'Proprietário / Diretor' },
  { value: 'gerente_fazenda', label: 'Gerente da Fazenda' },
  { value: 'capataz', label: 'Capataz / Vaqueiro (campo)' },
  { value: 'veterinario', label: 'Veterinário / Responsável Técnico' },
  { value: 'comprador', label: 'Comprador (suprimentos)' },
  { value: 'financeiro', label: 'Financeiro (contas e baixas)' },
  { value: 'contador', label: 'Contador (somente leitura fiscal)' },
  { value: 'auditor', label: 'Auditor / Certificadora (somente leitura)' },
  { value: 'cfo', label: 'Diretor Financeiro (CFO)' },
  { value: 'operador', label: 'Operador / Lançador' },
];

// Perfis prontos da rotina de fazenda: nome e descrição sugeridos quando o campo está vazio.
const TEMPLATE_INFO: Record<string, { nome: string; descricao: string }> = {
  proprietario: {
    nome: 'Proprietário',
    descricao: 'Vê e decide tudo, inclusive aprovações; não exclui dados do sistema.',
  },
  gerente_fazenda: {
    nome: 'Gerente da Fazenda',
    descricao: 'Opera todos os módulos da fazenda; financeiro só lança, sem aprovar nem excluir.',
  },
  capataz: {
    nome: 'Capataz / Vaqueiro',
    descricao: 'Lança pesagem, manejo e consumo de insumos; não vê financeiro.',
  },
  veterinario: {
    nome: 'Veterinário',
    descricao: 'Lança sanidade, reprodução e manejo; consulta o estoque de medicamentos.',
  },
  comprador: {
    nome: 'Comprador',
    descricao: 'Cotações, pedidos e notas de entrada; consulta estoque.',
  },
  financeiro: {
    nome: 'Financeiro',
    descricao: 'Lança e baixa contas a pagar e a receber; consulta compras e vendas.',
  },
  contador: {
    nome: 'Contador',
    descricao: 'Somente leitura de financeiro, compras, vendas e estoque (LCDPR e conciliação).',
  },
  auditor: {
    nome: 'Auditor / Certificadora',
    descricao: 'Somente leitura de todos os módulos, inclusive o histórico de auditoria.',
  },
};

export const ProfileForm: React.FC<ProfileFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialData,
  actionId,
}) => {
  const INITIAL_FORM = {
    nome: '',
    descricao: '',
    is_global: false,
    permissoes: {} as Record<string, string[]>, // Ex: { pecuaria: ['read', 'write'], financeiro: ['read'] }
  };

  const { formData, setFormData, clearDraft } = useFormDraft({
    key: 'profile_form_admin',
    initialState: INITIAL_FORM,
    isOpen,
    isEditMode: !!initialData,
  });

  const [selectedTemplate, setSelectedTemplate] = useState('none');

  useEffect(() => {
    if (!isOpen || !initialData) {
      return;
    }

    // Migração reversa básica para o novo formato caso seja legado string[]
    let perms: Record<string, string[]> = {};
    if (typeof initialData.permissoes === 'object' && !Array.isArray(initialData.permissoes)) {
      perms = { ...(initialData.permissoes || {}) };
      // Perfis gravados antes da correção usam a chave 'pecuaria' (a matriz usa 'bovinocultura').
      if (perms.pecuaria && !perms.bovinocultura) {
        perms.bovinocultura = perms.pecuaria;
      }
      delete perms.pecuaria;
    } else if (Array.isArray(initialData.permissoes)) {
      // Formato legado (array): 'all' vira acesso total; o resto é mapeado módulo a módulo.
      const legado = initialData.permissoes.map((p: unknown) => String(p).toLowerCase());
      MODULES.forEach((m) => {
        if (
          legado.includes('all') ||
          legado.includes(m.id) ||
          (m.id.startsWith('admin_') && legado.includes('admin'))
        ) {
          perms[m.id] = [...m.actions];
        }
      });
    }
    perms = expandirAdministracao(perms);

    setFormData({
      nome: initialData.nome || '',
      descricao: initialData.descricao || '',
      is_global: initialData.is_global || false,
      permissoes: perms,
    });
    queueMicrotask(() => setSelectedTemplate('none'));
  }, [isOpen, initialData]);

  const applyTemplate = (templateId: string) => {
    setSelectedTemplate(templateId);
    if (templateId === 'none') {
      setFormData((prev) => ({ ...prev, permissoes: {} }));
      return;
    }

    const newPerms: Record<string, string[]> = {};
    if (templateId === 'admin') {
      MODULES.forEach((m) => (newPerms[m.id] = [...m.actions]));
    } else if (templateId === 'cfo') {
      newPerms.financeiro = ['read', 'write', 'approve', 'delete'];
      newPerms.compras = ['read', 'approve'];
      newPerms.comercial = ['read', 'approve'];
      newPerms.bovinocultura = ['read'];
      newPerms.logistica = ['read'];
      newPerms.frota = ['read'];
    } else if (templateId === 'gerente_fazenda') {
      MODULES.forEach((m) => {
        if (!m.id.startsWith('admin_') && m.id !== 'financeiro') {
          newPerms[m.id] = m.actions.filter((a) => a !== 'delete');
        }
      });
      newPerms.financeiro = ['read', 'write'];
    } else if (templateId === 'operador') {
      newPerms.bovinocultura = ['read', 'write'];
      newPerms.logistica = ['read', 'write'];
      newPerms.frota = ['read', 'write'];
    } else if (templateId === 'proprietario') {
      MODULES.forEach((m) => {
        newPerms[m.id] = m.id.startsWith('admin_')
          ? m.actions.filter((a) => a !== 'delete')
          : [...m.actions];
      });
    } else if (templateId === 'capataz') {
      newPerms.bovinocultura = ['read', 'write'];
      // Equipe de campo não vê valores de compra nem de romaneio (LIVE-17).
      newPerms.bovinocultura_compras = [];
      newPerms.bovinocultura_romaneios = [];
      newPerms.logistica = ['read', 'write'];
      newPerms.frota = ['read', 'write'];
      newPerms.frota_fretes = [];
    } else if (templateId === 'veterinario') {
      newPerms.bovinocultura = ['read', 'write'];
      newPerms.bovinocultura_compras = [];
      newPerms.bovinocultura_romaneios = [];
      newPerms.logistica = ['read'];
    } else if (templateId === 'comprador') {
      newPerms.compras = ['read', 'write'];
      newPerms.logistica = ['read'];
    } else if (templateId === 'financeiro') {
      newPerms.financeiro = ['read', 'write'];
      newPerms.compras = ['read'];
      newPerms.comercial = ['read'];
      newPerms.admin_billing = ['read', 'write']; // paga a assinatura e vê faturas, sem mexer em usuários
    } else if (templateId === 'contador') {
      ['financeiro', 'compras', 'comercial', 'logistica'].forEach(
        (id) => (newPerms[id] = ['read'])
      );
      newPerms.admin_audit = ['read'];
    } else if (templateId === 'auditor') {
      MODULES.forEach((m) => (newPerms[m.id] = ['read']));
    }

    if (newPerms.logistica_requisicao) {
      newPerms.logistica_requisicao = acoesRequisicao(newPerms.logistica_requisicao);
    }

    // Sugere nome e descrição quando ainda estão em branco (não sobrescreve o que o usuário digitou).
    const info = TEMPLATE_INFO[templateId];
    if (info) {
      setFormData((prev) => ({
        ...prev,
        nome: prev.nome || info.nome,
        descricao: prev.descricao || info.descricao,
      }));
    }

    setFormData((prev) => ({
      ...prev,
      permissoes: newPerms,
      is_global: templateId === 'admin' || templateId === 'cfo',
    }));
  };

  const toggleAction = (moduleId: string, action: string) => {
    const currentModulePerms = formData.permissoes[moduleId] || [];
    let updatedPerms = [...currentModulePerms];

    if (updatedPerms.includes(action)) {
      updatedPerms = updatedPerms.filter((a) => a !== action);
    } else {
      updatedPerms.push(action);
      // Auto-check read if writing/approving/deleting
      if (action !== 'read' && !updatedPerms.includes('read')) {
        updatedPerms.push('read');
      }
    }

    // Auto-uncheck others if unchecking read
    if (action === 'read' && !updatedPerms.includes('read')) {
      updatedPerms = [];
    }

    if (moduleId === 'logistica_requisicao') {
      updatedPerms = acoesRequisicao(updatedPerms);
    }

    setFormData({
      ...formData,
      permissoes: { ...formData.permissoes, [moduleId]: updatedPerms },
    });
  };

  const hasAction = (moduleId: string, action: string) => {
    return (formData.permissoes[moduleId] || []).includes(action);
  };

  const toggleFullRow = (moduleId: string, actions: string[]) => {
    const current = (formData.permissoes[moduleId] || []).filter(
      (a) => !(moduleId === 'logistica_requisicao' && a === 'create')
    );
    if (current.length === actions.length) {
      setFormData({ ...formData, permissoes: { ...formData.permissoes, [moduleId]: [] } });
    } else {
      setFormData({
        ...formData,
        permissoes: {
          ...formData.permissoes,
          [moduleId]: moduleId === 'logistica_requisicao' ? acoesRequisicao(actions) : [...actions],
        },
      });
    }
  };

  // Permissão por tela da Bovinocultura: sem chaves específicas o perfil vale para todas as telas;
  // com chaves específicas (bovinocultura_<tela>) elas SOBREPÕEM a geral (lista vazia = sem acesso).
  const personalizarBov = Object.keys(formData.permissoes).some((k) =>
    k.startsWith('bovinocultura_')
  );

  const alternarPersonalizacaoBov = () => {
    const novas: Record<string, string[]> = { ...formData.permissoes };
    if (personalizarBov) {
      Object.keys(novas).forEach((k) => {
        if (k.startsWith('bovinocultura_')) {
          delete novas[k];
        }
      });
    } else {
      // começa igual ao acesso geral atual, para a pessoa só ajustar o que quer restringir
      const geral = novas.bovinocultura || [];
      BOV_TELAS.forEach((t) => {
        novas[`bovinocultura_${t.id}`] = geral.filter((a) => a !== 'approve');
      });
    }
    setFormData({ ...formData, permissoes: novas });
  };

  const linhasMatriz: { id: string; label: string; actions: string[]; sub?: boolean }[] = [];
  MODULES.forEach((m) => {
    linhasMatriz.push(m);
    if (m.id === 'bovinocultura' && personalizarBov) {
      BOV_TELAS.forEach((t) =>
        linhasMatriz.push({
          id: `bovinocultura_${t.id}`,
          label: t.label,
          actions: ['read', 'write', 'delete'],
          sub: true,
        })
      );
    }
  });

  const [loading, setLoading] = useState(false);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setLoading(true);
    try {
      // Sem nenhuma ação marcada, a permissão específica não é gravada e vale a do Financeiro em geral.
      const permissoes = { ...formData.permissoes } as Record<string, string[]>;
      ['financeiro_baixa', 'financeiro_estorno'].forEach((k) => {
        if (Array.isArray(permissoes[k]) && permissoes[k].length === 0) {
          delete permissoes[k];
        }
      });
      await onSubmit({ ...formData, permissoes });
      clearDraft();
    } finally {
      setLoading(false);
    }
  };

  return (
    <SidePanel
      size="xxlarge"
      isOpen={isOpen}
      onClose={onClose}
      onCancel={() => {
        clearDraft();
        onClose();
      }}
      onSubmit={handleSubmit}
      title={initialData ? 'Editar Perfil de Acesso' : 'Criar Perfil de Acesso'}
      subtitle="Configure a Matriz de Segregação de Função (SoD) e controle exatamente o que a equipe pode acessar."
      icon={Shield}
      loading={loading}
      submitLabel="Salvar Regras do Perfil"
    >
      <div
        style={{
          display: 'grid',
          gridTemplateColumns: '320px 1fr',
          gap: '32px',
          gridColumn: 'span 2',
        }}
      >
        {/* COLUNA ESQUERDA: DADOS BASE */}
        <div style={{ display: 'flex', flexDirection: 'column', gap: '24px' }}>
          <section
            className="tauze-form-section"
            style={{
              margin: 0,
              padding: '24px',
              background: 'hsl(var(--bg-card))',
              borderRadius: '16px',
              border: '1px solid hsl(var(--border))',
            }}
          >
            <div
              style={{
                fontSize: '12px',
                fontWeight: 800,
                color: 'hsl(var(--text-main))',
                display: 'flex',
                alignItems: 'center',
                gap: '8px',
                borderBottom: '1px solid hsl(var(--border))',
                paddingBottom: '12px',
                marginBottom: '20px',
              }}
            >
              <FileText size={16} color="hsl(var(--brand))" />
              Identificação do Papel
            </div>

            <div className="tauze-field-group">
              <label className="tauze-label">Nome do Perfil</label>
              <input
                type="text"
                className="tauze-input"
                placeholder="Ex: Gerente Geral, Fiscal de Campo"
                value={formData.nome}
                onChange={(e) => setFormData({ ...formData, nome: e.target.value })}
                required
              />
            </div>

            <div className="tauze-field-group" style={{ marginTop: '16px' }}>
              <label className="tauze-label">Descrição da Responsabilidade</label>
              <textarea
                className="tauze-input tauze-textarea"
                placeholder="Breve resumo sobre o que este grupo faz."
                value={formData.descricao}
                onChange={(e) => setFormData({ ...formData, descricao: e.target.value })}
                rows={3}
                style={{ minHeight: '60px' }}
              />
            </div>

            <label
              style={{
                display: 'flex',
                alignItems: 'flex-start',
                gap: '8px',
                marginTop: '16px',
                cursor: 'pointer',
                fontSize: '13px',
              }}
            >
              <input
                type="checkbox"
                checked={(formData.permissoes.global_view || []).includes('read')}
                onChange={(e) => {
                  const novas = { ...formData.permissoes };
                  if (e.target.checked) {
                    novas.global_view = ['read'];
                  } else {
                    delete novas.global_view;
                  }
                  setFormData({ ...formData, permissoes: novas });
                }}
                style={{
                  width: '16px',
                  height: '16px',
                  marginTop: '2px',
                  accentColor: 'hsl(var(--brand))',
                }}
              />
              <span>
                Ver todas as fazendas juntas (Visão Global)
                <span
                  style={{ display: 'block', fontSize: '11px', color: 'hsl(var(--text-muted))' }}
                >
                  Vale só para quem não tem fazendas marcadas no cadastro do usuário.
                </span>
              </span>
            </label>
          </section>

          <section
            className="tauze-form-section"
            style={{
              margin: 0,
              padding: '24px',
              background: 'hsl(var(--bg-card))',
              borderRadius: '16px',
              border: '1px solid hsl(var(--border))',
            }}
          >
            <div
              style={{
                fontSize: '12px',
                fontWeight: 800,
                color: 'hsl(var(--text-main))',
                display: 'flex',
                alignItems: 'center',
                gap: '8px',
                borderBottom: '1px solid hsl(var(--border))',
                paddingBottom: '12px',
                marginBottom: '20px',
              }}
            >
              <Globe size={16} color="hsl(var(--brand))" />
              Escopo Territorial
            </div>

            <div
              className="tauze-form-radio-group"
              style={{ flexDirection: 'column', margin: 0, gap: '8px' }}
            >
              <div
                className={`tauze-form-radio-item ${formData.is_global ? 'active' : ''}`}
                onClick={() => setFormData({ ...formData, is_global: true })}
                style={{
                  padding: '12px',
                  display: 'flex',
                  justifyContent: 'flex-start',
                  gap: '12px',
                }}
              >
                <Globe size={18} />
                <div style={{ textAlign: 'left' }}>
                  <div style={{ fontWeight: 800, fontSize: '12px' }}>
                    Holding (Todas as Fazendas)
                  </div>
                  <div style={{ fontSize: '10px', color: 'var(--text-muted)' }}>
                    Vê dados de todos os CNPJs.
                  </div>
                </div>
              </div>
              <div
                className={`tauze-form-radio-item ${!formData.is_global ? 'active' : ''}`}
                onClick={() => setFormData({ ...formData, is_global: false })}
                style={{
                  padding: '12px',
                  display: 'flex',
                  justifyContent: 'flex-start',
                  gap: '12px',
                }}
              >
                <MapPin size={18} />
                <div style={{ textAlign: 'left' }}>
                  <div style={{ fontWeight: 800, fontSize: '12px' }}>Unidade (Restrito)</div>
                  <div style={{ fontSize: '10px', color: 'var(--text-muted)' }}>
                    Preso à unidade logada.
                  </div>
                </div>
              </div>
            </div>
          </section>
        </div>

        {/* COLUNA DIREITA: MATRIZ DE PERMISSÕES */}
        <div style={{ display: 'flex', flexDirection: 'column', gap: '20px' }}>
          <div
            style={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              background: 'hsl(var(--bg-main)/0.3)',
              padding: '16px 20px',
              borderRadius: '12px',
              border: '1px dashed hsl(var(--brand)/0.4)',
            }}
          >
            <div>
              <div style={{ fontSize: '13px', fontWeight: 800 }}>Matriz de Segurança (CRUD)</div>
              <div style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                Preencha os papéis manualmente ou use um atalho.
              </div>
            </div>
            <div style={{ width: '250px' }}>
              <SearchableSelect
                value={selectedTemplate}
                onChange={(val: any) => applyTemplate(val)}
                options={TEMPLATES}
              />
            </div>
          </div>

          <div
            style={{
              background: 'hsl(var(--bg-card))',
              borderRadius: '16px',
              border: '1px solid hsl(var(--border))',
              overflow: 'hidden',
            }}
          >
            <table style={{ width: '100%', borderCollapse: 'collapse', textAlign: 'center' }}>
              <thead>
                <tr
                  style={{
                    background: 'hsl(var(--bg-main))',
                    borderBottom: '1px solid hsl(var(--border))',
                  }}
                >
                  <th
                    style={{
                      padding: '16px',
                      textAlign: 'left',
                      fontSize: '11px',
                      fontWeight: 800,
                      color: 'hsl(var(--text-muted))',
                      textTransform: 'uppercase',
                    }}
                  >
                    Módulo do Sistema
                  </th>
                  <th
                    style={{
                      padding: '16px',
                      fontSize: '11px',
                      fontWeight: 800,
                      color: 'hsl(var(--text-muted))',
                      textTransform: 'uppercase',
                    }}
                  >
                    <Eye size={14} style={{ margin: '0 auto 4px' }} /> Visualizar
                  </th>
                  <th
                    style={{
                      padding: '16px',
                      fontSize: '11px',
                      fontWeight: 800,
                      color: 'hsl(var(--text-muted))',
                      textTransform: 'uppercase',
                    }}
                  >
                    <Edit2 size={14} style={{ margin: '0 auto 4px' }} /> Criar/Editar
                  </th>
                  <th
                    style={{
                      padding: '16px',
                      fontSize: '11px',
                      fontWeight: 800,
                      color: 'hsl(var(--success))',
                      textTransform: 'uppercase',
                    }}
                  >
                    <CheckSquare size={14} style={{ margin: '0 auto 4px' }} /> Aprovar
                  </th>
                  <th
                    style={{
                      padding: '16px',
                      fontSize: '11px',
                      fontWeight: 800,
                      color: 'hsl(var(--danger))',
                      textTransform: 'uppercase',
                    }}
                  >
                    <Trash2 size={14} style={{ margin: '0 auto 4px' }} /> Excluir
                  </th>
                  <th style={{ padding: '16px', width: '40px' }} />
                </tr>
              </thead>
              <tbody>
                {linhasMatriz.map((mod) => {
                  const perms = formData.permissoes[mod.id] || [];
                  const isAll =
                    perms.filter((a) => !(mod.id === 'logistica_requisicao' && a === 'create'))
                      .length === mod.actions.length && mod.actions.length > 0;

                  return (
                    <tr key={mod.id} style={{ borderBottom: '1px solid hsl(var(--border))' }}>
                      <td
                        style={{
                          padding: '16px',
                          textAlign: 'left',
                          fontSize: mod.sub ? '12px' : '13px',
                          fontWeight: mod.sub ? 500 : 700,
                          paddingLeft: mod.sub ? '36px' : undefined,
                        }}
                      >
                        {mod.label}
                        {mod.id === 'bovinocultura' && (
                          <button
                            type="button"
                            onClick={alternarPersonalizacaoBov}
                            style={{
                              display: 'block',
                              marginTop: 4,
                              background: 'transparent',
                              border: 'none',
                              padding: 0,
                              cursor: 'pointer',
                              fontSize: 11,
                              fontWeight: 700,
                              color: 'hsl(var(--brand))',
                            }}
                          >
                            {personalizarBov
                              ? '− Usar o mesmo acesso em todas as telas'
                              : '+ Personalizar por tela'}
                          </button>
                        )}
                      </td>

                      {['read', 'write', 'approve', 'delete'].map((action) => {
                        const isAvailable = mod.actions.includes(action);
                        const isChecked = hasAction(mod.id, action);
                        return (
                          <td key={action} style={{ padding: '12px' }}>
                            {isAvailable ? (
                              <div
                                onClick={() => toggleAction(mod.id, action)}
                                style={{
                                  display: 'inline-flex',
                                  alignItems: 'center',
                                  justifyContent: 'center',
                                  width: '24px',
                                  height: '24px',
                                  borderRadius: '6px',
                                  border: `2px solid ${isChecked ? 'hsl(var(--brand))' : 'hsl(var(--border))'}`,
                                  background: isChecked ? 'hsl(var(--brand))' : 'transparent',
                                  color: 'white',
                                  cursor: 'pointer',
                                  transition: '0.2s',
                                }}
                              >
                                {isChecked && <CheckCircle2 size={14} strokeWidth={3} />}
                              </div>
                            ) : (
                              <div
                                style={{
                                  width: '8px',
                                  height: '2px',
                                  background: 'hsl(var(--border))',
                                  margin: '0 auto',
                                  borderRadius: '2px',
                                }}
                              />
                            )}
                          </td>
                        );
                      })}

                      <td style={{ padding: '12px' }}>
                        <button
                          type="button"
                          onClick={() => toggleFullRow(mod.id, mod.actions)}
                          title="Marcar/Desmarcar Linha"
                          style={{
                            background: 'transparent',
                            border: 'none',
                            cursor: 'pointer',
                            color: isAll ? 'hsl(var(--brand))' : 'hsl(var(--text-muted))',
                            padding: '4px',
                          }}
                        >
                          <Copy size={14} />
                        </button>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        </div>
      </div>
    </SidePanel>
  );
};
