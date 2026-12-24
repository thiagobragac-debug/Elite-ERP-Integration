import React, { useState } from 'react';
import { useFormDraft } from '../../hooks/useFormDraft';

import {
  User,
  Phone,
  Mail,
  MapPin,
  ShieldCheck,
  CreditCard,
  FileText,
  Search,
  Building2,
  Check,
  ChevronDown,
  Building,
  Star,
} from 'lucide-react';
import { SidePanel } from '../Layout/SidePanel';
import { fetchCNPJData } from '../../utils/cnpj';
import { fetchCEPData } from '../../utils/cep';
import { maskCPFCNPJ } from '../../utils/format';
import { isValidDocument } from '../../utils/validation';
import { useTenant } from '../../contexts/TenantContext';
import { geocodeAddress } from '../../utils/geocoding';
import { supabase } from '../../lib/supabase';
import toast from 'react-hot-toast';
import { SearchableSelect } from './SearchableSelect';
import { FormSection } from './UI/FormSection';
import { CampoNumero, CampoMoeda } from '../Form/CampoNumero';

interface ClientFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => unknown;
  initialData?: any;
  actionId?: number;
}

export const ClientForm: React.FC<ClientFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialData,
  actionId,
}) => {
  const INITIAL_FORM = {
    name: '',
    cnpj: '',
    categoria_id: '',
    email: '',
    telefone: '',
    contato: '',
    inscricao_estadual: '',
    cep: '',
    tipo_logradouro: '',
    logradouro: '',
    numero: '',
    complemento: '',
    bairro: '',
    cidade: '',
    estado: '',
    pais: 'Brasil',
    status: 'ATIVO',
    limite_credito: '',
    tipo_cliente: '',
    prazo_pagamento_dias: '',
    banco: '',
    agencia: '',
    conta: '',
    chave_pix: '',
    is_global: true,
    fazendas_vinculadas: [] as string[],
    latitude: null as number | null,
    longitude: null as number | null,
  };
  const { farms, activeTenantId } = useTenant();
  const [isFarmDropdownOpen, setIsFarmDropdownOpen] = useState(false);

  const { formData, setFormData, clearDraft } = useFormDraft({
    key: `client_form_${activeTenantId}`,
    initialState: INITIAL_FORM,
    isOpen,
    isEditMode: !!initialData,
  });

  // Validação em tempo real de CPF/CNPJ
  const docStatus = (() => {
    const clean = formData.cnpj.replace(/\D/g, '');
    if (!clean) {
      return 'empty';
    }
    if (clean.length < 11) {
      return 'typing';
    }
    return isValidDocument(formData.cnpj) ? 'valid' : 'invalid';
  })();

  const [loading, setLoading] = useState(false);
  const [categories, setCategories] = useState<any[]>([]);

  const fetchCategories = async () => {
    if (!activeTenantId) {
      return;
    }
    const { data } = await supabase
      .from('categorias_sistema')
      .select('id, nome')
      .eq('tenant_id', activeTenantId)
      .eq('modulo', 'parceiros')
      .eq('is_active', true)
      .order('nome');
    if (data) {
      setCategories(data);
    }
  };

  React.useEffect(() => {
    if (!actionId) {
      return;
    } // Ignore on initial mount / refresh

    if (isOpen && activeTenantId) {
      queueMicrotask(() => {
        fetchCategories();
      });
    }
  }, [isOpen, activeTenantId]);

  const handleCategoriaChange = async (val: string) => {
    const existingCat = categories.find((c) => String(c.id) === val);

    if (existingCat) {
      setFormData({ ...formData, categoria_id: val });
    } else if (val && val.trim().length > 0) {
      try {
        const { data, error } = await supabase
          .from('categorias_sistema')
          .insert({
            tenant_id: activeTenantId,
            modulo: 'parceiros',
            nome: val.trim(),
            is_active: true,
          })
          .select()
          .single();

        if (data) {
          fetchCategories();
          setFormData({ ...formData, categoria_id: String(data.id) });
        }
      } catch (err) {
        console.error('[ClientForm] Erro ao criar categoria:', err);
      }
    } else {
      setFormData({ ...formData, categoria_id: '' });
    }
  };

  React.useEffect(() => {
    if (!isOpen || !initialData) {
      return;
    }
    setFormData({
      name: initialData.nome || '',
      cnpj: initialData.cnpj_cpf || initialData.documento || '',
      categoria_id: initialData.categoria_id || '',
      email: initialData.email || '',
      telefone: initialData.telefone || '',
      contato: initialData.contato || '',
      inscricao_estadual: initialData.inscricao_estadual || '',
      cep: initialData.cep || '',
      tipo_logradouro: initialData.tipo_logradouro || '',
      logradouro: initialData.logradouro || '',
      numero: initialData.numero || '',
      complemento: initialData.complemento || '',
      bairro: initialData.bairro || '',
      cidade: initialData.cidade || '',
      estado: initialData.estado || '',
      pais: initialData.pais || 'Brasil',
      status: initialData.status || 'ATIVO',
      limite_credito:
        initialData.limite_credito === null || initialData.limite_credito === undefined
          ? ''
          : String(initialData.limite_credito),
      tipo_cliente: initialData.tipo_cliente || '',
      prazo_pagamento_dias:
        initialData.prazo_pagamento_dias === null || initialData.prazo_pagamento_dias === undefined
          ? ''
          : String(initialData.prazo_pagamento_dias),
      banco: initialData.banco || '',
      agencia: initialData.agencia || '',
      conta: initialData.conta || '',
      chave_pix: initialData.chave_pix || '',
      is_global: initialData.is_global !== undefined ? initialData.is_global : true,
      fazendas_vinculadas: initialData.fazendas_vinculadas || [],
      latitude: initialData.latitude || null,
      longitude: initialData.longitude || null,
    });
  }, [isOpen, initialData]);

  const handleCNPJSearch = async () => {
    const cleanCNPJ = formData.cnpj.replace(/\D/g, '');
    if (cleanCNPJ.length !== 14) {
      return;
    }

    setLoading(true);
    try {
      const data = await fetchCNPJData(cleanCNPJ);

      // Auto-geocoding the fetched address
      const geoQuery = [
        data.logradouro,
        data.numero !== 'SN' && data.numero !== 'S/N' ? data.numero : '',
        data.bairro,
        data.municipio,
        data.uf,
        'Brasil',
      ]
        .filter(Boolean)
        .join(', ');
      const geo = await geocodeAddress(geoQuery);

      setFormData((prev) => ({
        ...prev,
        name: data.razao_social,
        email: data.email || prev.email,
        telefone: data.telefone || prev.telefone,
        cep: data.cep,
        tipo_logradouro: data.tipo_logradouro,
        logradouro: data.logradouro,
        numero: data.numero,
        complemento: data.complemento,
        bairro: data.bairro,
        cidade: data.municipio,
        estado: data.uf,
        pais: 'Brasil',
        latitude: geo.latitude,
        longitude: geo.longitude,
      }));
    } catch (err) {
      toast.error(
        'Não foi possível localizar este CNPJ. Verifique os dados ou digite manualmente.'
      );
    } finally {
      setLoading(false);
    }
  };

  const handleCEPSearch = async () => {
    const cleanCEP = formData.cep.replace(/\D/g, '');
    if (cleanCEP.length !== 8) {
      return;
    }

    setLoading(true);
    try {
      const data = await fetchCEPData(cleanCEP);

      const logradouro = data.street || formData.logradouro;
      const bairro = data.neighborhood || formData.bairro;
      const cidade = data.city || formData.cidade;
      const estado = data.state || formData.estado;

      // Auto-geocoding the fetched address
      const geoQuery = [logradouro, formData.numero, bairro, cidade, estado, 'Brasil']
        .filter(Boolean)
        .join(', ');
      const geo = await geocodeAddress(geoQuery);

      setFormData((prev) => ({
        ...prev,
        tipo_logradouro: data.tipo_logradouro || prev.tipo_logradouro,
        logradouro,
        bairro,
        cidade,
        estado,
        pais: 'BRASIL',
        latitude: geo.latitude || prev.latitude,
        longitude: geo.longitude || prev.longitude,
      }));
    } catch (err) {
      toast.error('Não foi possível localizar este CEP. Verifique os dados ou digite manualmente.');
    } finally {
      setLoading(false);
    }
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (formData.cnpj && !isValidDocument(formData.cnpj)) {
      toast.error('❌ O CPF ou CNPJ informado é inválido. Verifique os números e tente novamente.');
      return;
    }
    if (!String(formData.name || '').trim()) {
      toast.error('Informe o nome / razão social do cliente.');
      return;
    }
    setLoading(true);
    try {
      const ok = await onSubmit(formData);
      if (ok === false) {
        return; // gravação falhou: mantém o painel aberto com o que foi digitado
      }
      clearDraft();
    } finally {
      setLoading(false);
    }
  };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onCancel={() => {
        clearDraft();
        onClose();
      }}
      onSubmit={handleSubmit}
      title={initialData ? 'Editar Parceiro' : 'Novo Parceiro'}
      subtitle="Cadastre um novo comprador ou parceiro de vendas."
      icon={User}
      loading={loading}
      submitLabel={initialData ? 'Salvar Alterações' : 'Salvar Parceiro'}
      size="large"
    >
      <FormSection title="Identificação Fiscal" icon={Building} marginTop={0} />

      <div
        className="form-group full-width"
        style={{
          display: 'grid',
          gridTemplateColumns: '1.2fr 2fr',
          gap: '16px',
          border: 'none',
          padding: 0,
          background: 'transparent',
        }}
      >
        <div
          className="form-group"
          style={{
            margin: 0,
            padding: 0,
            border: 'none',
            background: 'transparent',
            gridColumn: 'span 1',
          }}
        >
          <label>
            <FileText size={14} /> CNPJ / CPF
          </label>
          <div className="tauze-input-with-action">
            <input
              type="text"
              placeholder="00.000.000/0000-00"
              value={formData.cnpj}
              onChange={(e) => setFormData({ ...formData, cnpj: maskCPFCNPJ(e.target.value) })}
              onBlur={handleCNPJSearch}
              className="flex-1"
              style={{
                borderColor:
                  docStatus === 'valid'
                    ? '#10b981'
                    : docStatus === 'invalid'
                      ? '#ef4444'
                      : undefined,
              }}
            />
            <button
              type="button"
              className="action-trigger-btn"
              onClick={handleCNPJSearch}
              title="Buscar dados na Receita"
              disabled={formData.cnpj.replace(/\D/g, '').length !== 14 || loading}
            >
              {loading ? <div className="spinner-tiny" /> : <Search size={18} />}
            </button>
          </div>
          {docStatus === 'valid' && (
            <span
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: 4,
                marginTop: 4,
                fontSize: 11,
                fontWeight: 700,
                color: '#10b981',
              }}
            >
              ✓ CPF/CNPJ válido
            </span>
          )}
          {docStatus === 'invalid' && (
            <span
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: 4,
                marginTop: 4,
                fontSize: 11,
                fontWeight: 700,
                color: '#ef4444',
              }}
            >
              ✗ CPF/CNPJ inválido. Verifique os dígitos.
            </span>
          )}
        </div>

        <div
          className="form-group"
          style={{
            margin: 0,
            padding: 0,
            border: 'none',
            background: 'transparent',
            gridColumn: 'span 1',
          }}
        >
          <label>
            <Building2 size={14} /> Nome / Razão Social
          </label>
          <input
            type="text"
            placeholder="Ex: Frigorífico JBS"
            value={formData.name}
            onChange={(e) => setFormData({ ...formData, name: e.target.value })}
            required
          />
        </div>
      </div>

      <div
        className="form-group full-width"
        style={{
          display: 'grid',
          gridTemplateColumns: '1fr 1fr',
          gap: '16px',
          border: 'none',
          padding: 0,
          background: 'transparent',
        }}
      >
        <div
          className="form-group"
          style={{
            margin: 0,
            padding: 0,
            border: 'none',
            background: 'transparent',
            gridColumn: 'span 1',
          }}
        >
          <label>
            <FileText size={14} /> Inscrição Estadual (Opcional)
          </label>
          <input
            type="text"
            placeholder="Ex: ISENTO ou 123456789"
            value={formData.inscricao_estadual}
            onChange={(e) => setFormData({ ...formData, inscricao_estadual: e.target.value })}
          />
        </div>

        <div
          className="tauze-field-group"
          style={{
            margin: 0,
            padding: 0,
            border: 'none',
            background: 'transparent',
            gridColumn: 'span 1',
          }}
        >
          <label>
            <ShieldCheck size={14} /> Tipo de Parceiro
          </label>
          <SearchableSelect
            value={formData.categoria_id}
            onChange={handleCategoriaChange}
            options={[
              { value: '', label: 'Selecionar...' },
              ...(categories || []).map((cat) => ({
                value: String(cat.id),
                label: String(cat.nome),
              })),
            ]}
            creatable={true}
          />
        </div>
      </div>

      <FormSection title="Contato Comercial" icon={User} />

      <div
        className="form-group full-width"
        style={{
          display: 'grid',
          gridTemplateColumns: '1fr 1fr 1fr',
          gap: '16px',
          border: 'none',
          padding: 0,
          background: 'transparent',
        }}
      >
        <div
          className="form-group"
          style={{
            margin: 0,
            padding: 0,
            border: 'none',
            background: 'transparent',
            gridColumn: 'span 1',
          }}
        >
          <label>
            <User size={14} /> Pessoa de Contato
          </label>
          <input
            type="text"
            placeholder="Nome do contato"
            value={formData.contato}
            onChange={(e) => setFormData({ ...formData, contato: e.target.value })}
          />
        </div>

        <div
          className="form-group"
          style={{
            margin: 0,
            padding: 0,
            border: 'none',
            background: 'transparent',
            gridColumn: 'span 1',
          }}
        >
          <label>
            <Phone size={14} /> Telefone
          </label>
          <input
            type="text"
            placeholder="(00) 00000-0000"
            value={formData.telefone}
            onChange={(e) => setFormData({ ...formData, telefone: e.target.value })}
          />
        </div>

        <div
          className="form-group"
          style={{
            margin: 0,
            padding: 0,
            border: 'none',
            background: 'transparent',
            gridColumn: 'span 1',
          }}
        >
          <label>
            <Mail size={14} /> E-mail
          </label>
          <input
            type="email"
            placeholder="contato@empresa.com"
            value={formData.email}
            onChange={(e) => setFormData({ ...formData, email: e.target.value })}
          />
        </div>
      </div>

      <FormSection title="Endereço Completo" icon={MapPin} marginTop={0} />

      <div
        className="form-group full-width"
        style={{
          display: 'grid',
          gridTemplateColumns: '1.2fr 1fr 3fr',
          gap: '16px',
          border: 'none',
          padding: 0,
          background: 'transparent',
        }}
      >
        <div
          className="form-group"
          style={{
            margin: 0,
            padding: 0,
            border: 'none',
            background: 'transparent',
            gridColumn: 'span 1',
          }}
        >
          <label>CEP</label>
          <div className="tauze-input-with-action">
            <input
              type="text"
              placeholder="00000-000"
              value={formData.cep}
              onChange={(e) => {
                const val = e.target.value.replace(/\D/g, '');
                const masked = val.replace(/^(\d{5})(\d)/, '$1-$2').substring(0, 9);
                setFormData({ ...formData, cep: masked });
              }}
              onBlur={handleCEPSearch}
              className="flex-1"
            />
            <button
              type="button"
              className="action-trigger-btn"
              onClick={handleCEPSearch}
              title="Buscar CEP"
              disabled={formData.cep.replace(/\D/g, '').length !== 8 || loading}
            >
              {loading ? <div className="spinner-tiny" /> : <Search size={18} />}
            </button>
          </div>
        </div>

        <div
          className="form-group"
          style={{
            margin: 0,
            padding: 0,
            border: 'none',
            background: 'transparent',
            gridColumn: 'span 1',
          }}
        >
          <label>Tipo</label>
          <input
            type="text"
            placeholder="Rua, Av..."
            value={formData.tipo_logradouro}
            onChange={(e) => setFormData({ ...formData, tipo_logradouro: e.target.value })}
          />
        </div>

        <div
          className="form-group"
          style={{
            margin: 0,
            padding: 0,
            border: 'none',
            background: 'transparent',
            gridColumn: 'span 1',
          }}
        >
          <label>Logradouro</label>
          <input
            type="text"
            placeholder="Nome da rua ou avenida"
            value={formData.logradouro}
            onChange={(e) => setFormData({ ...formData, logradouro: e.target.value })}
          />
        </div>
      </div>

      <div
        className="form-group full-width"
        style={{
          display: 'grid',
          gridTemplateColumns: '1fr 1.5fr 2fr',
          gap: '16px',
          border: 'none',
          padding: 0,
          background: 'transparent',
        }}
      >
        <div
          className="form-group"
          style={{
            margin: 0,
            padding: 0,
            border: 'none',
            background: 'transparent',
            gridColumn: 'span 1',
          }}
        >
          <label>Número</label>
          <input
            type="text"
            placeholder="123"
            value={formData.numero}
            onChange={(e) => setFormData({ ...formData, numero: e.target.value })}
          />
        </div>

        <div
          className="form-group"
          style={{
            margin: 0,
            padding: 0,
            border: 'none',
            background: 'transparent',
            gridColumn: 'span 1',
          }}
        >
          <label>Complemento</label>
          <input
            type="text"
            placeholder="Sala, Andar, Bloco"
            value={formData.complemento}
            onChange={(e) => setFormData({ ...formData, complemento: e.target.value })}
          />
        </div>

        <div
          className="form-group"
          style={{
            margin: 0,
            padding: 0,
            border: 'none',
            background: 'transparent',
            gridColumn: 'span 1',
          }}
        >
          <label>Bairro</label>
          <input
            type="text"
            placeholder="Nome do bairro"
            value={formData.bairro}
            onChange={(e) => setFormData({ ...formData, bairro: e.target.value })}
          />
        </div>
      </div>

      <div
        className="form-group full-width"
        style={{
          display: 'grid',
          gridTemplateColumns: '2fr 1fr 1.5fr',
          gap: '16px',
          border: 'none',
          padding: 0,
          background: 'transparent',
        }}
      >
        <div
          className="form-group"
          style={{
            margin: 0,
            padding: 0,
            border: 'none',
            background: 'transparent',
            gridColumn: 'span 1',
          }}
        >
          <label>Cidade</label>
          <input
            type="text"
            placeholder="Nome da cidade"
            value={formData.cidade}
            onChange={(e) => setFormData({ ...formData, cidade: e.target.value })}
          />
        </div>

        <div
          className="form-group"
          style={{
            margin: 0,
            padding: 0,
            border: 'none',
            background: 'transparent',
            gridColumn: 'span 1',
          }}
        >
          <label>Estado (UF)</label>
          <input
            type="text"
            placeholder="EX: MT"
            value={formData.estado}
            onChange={(e) => setFormData({ ...formData, estado: e.target.value })}
          />
        </div>

        <div
          className="form-group"
          style={{
            margin: 0,
            padding: 0,
            border: 'none',
            background: 'transparent',
            gridColumn: 'span 1',
          }}
        >
          <label>País</label>
          <input
            type="text"
            value={formData.pais}
            onChange={(e) => setFormData({ ...formData, pais: e.target.value })}
          />
        </div>
      </div>

      <div
        className="form-group full-width"
        style={{
          display: 'grid',
          gridTemplateColumns: '1fr 1.5fr',
          gap: '24px',
          alignItems: 'start',
          border: 'none',
          padding: 0,
          background: 'transparent',
          marginTop: '12px',
        }}
      >
        {/* Left Column */}
        <div style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
          <FormSection title="Situação do Cadastro" icon={Star} marginTop={0} className="mb-0" />

          <div className="form-group full-width" style={{ marginBottom: 0 }}>
            <label>
              <Star size={14} /> Situação
            </label>
            <SearchableSelect
              value={formData.status}
              onChange={(val: any) => setFormData({ ...formData, status: val })}
              options={[
                { value: 'ATIVO', label: 'Ativo' },
                {
                  value: 'INATIVO',
                  label: 'Inativo (some das listas de venda, mantém o histórico)',
                },
                { value: 'BLOQUEADO', label: 'Bloqueado (não deve receber vendas)' },
              ]}
            />
          </div>

          <div className="form-group full-width" style={{ marginBottom: 0 }}>
            <label>
              <CreditCard size={14} /> Limite de crédito (R$)
            </label>
            <CampoMoeda
              className=""
              min="0"
              placeholder="Vazio = sem limite"
              value={formData.limite_credito}
              onChange={(e) => setFormData({ ...formData, limite_credito: e.target.value })}
            />
            <small style={{ color: 'hsl(var(--text-muted))' }}>
              Vendas a prazo são barradas quando os títulos em aberto mais a nova venda passam deste
              valor.
            </small>
          </div>

          <div className="form-group full-width" style={{ marginBottom: 0 }}>
            <label>Tipo de cliente</label>
            <SearchableSelect
              value={formData.tipo_cliente}
              onChange={(val: any) => setFormData({ ...formData, tipo_cliente: val })}
              options={[
                { value: '', label: 'Não informado' },
                { value: 'FRIGORIFICO', label: 'Frigorífico' },
                { value: 'LEILOEIRA', label: 'Leiloeira' },
                { value: 'PRODUTOR', label: 'Produtor rural' },
                { value: 'CONFINADOR', label: 'Confinador' },
                { value: 'COOPERATIVA', label: 'Cooperativa' },
                { value: 'OUTRO', label: 'Outro' },
              ]}
            />
            <small style={{ color: 'hsl(var(--text-muted))' }}>
              O tipo orienta quem recolhe o Funrural, se há comissão (leilão) e o prazo de
              pagamento.
            </small>
          </div>

          <div className="form-group full-width" style={{ marginBottom: 0 }}>
            <label>Prazo padrão de pagamento (dias)</label>
            <CampoNumero
              casas={0}
              className=""
              min="0"
              max="365"
              placeholder="Vazio = sem prazo padrão"
              value={formData.prazo_pagamento_dias}
              onChange={(e) => setFormData({ ...formData, prazo_pagamento_dias: e.target.value })}
            />
          </div>

          <div className="form-group full-width" style={{ marginBottom: 0 }}>
            <label>Dados bancários do cliente (para devolução e acertos)</label>
            <div style={{ display: 'grid', gridTemplateColumns: '1.4fr 0.8fr 1fr', gap: 8 }}>
              <input
                type="text"
                placeholder="Banco"
                value={formData.banco}
                onChange={(e) => setFormData({ ...formData, banco: e.target.value })}
              />
              <input
                type="text"
                placeholder="Agência"
                value={formData.agencia}
                onChange={(e) => setFormData({ ...formData, agencia: e.target.value })}
              />
              <input
                type="text"
                placeholder="Conta"
                value={formData.conta}
                onChange={(e) => setFormData({ ...formData, conta: e.target.value })}
              />
            </div>
            <input
              type="text"
              style={{ marginTop: 8 }}
              placeholder="Chave PIX"
              value={formData.chave_pix}
              onChange={(e) => setFormData({ ...formData, chave_pix: e.target.value })}
            />
          </div>
        </div>

        {/* Right Column */}
        <div style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
          <FormSection
            title="Abrangência e Visibilidade"
            icon={Building2}
            marginTop={0}
            className="mb-0"
          />

          <div className="form-group full-width" style={{ marginBottom: 0 }}>
            <div
              className="tauze-toggle-row"
              onClick={() => setFormData({ ...formData, is_global: !formData.is_global })}
            >
              <div className={`tauze-toggle-switch ${formData.is_global ? 'active' : ''}`} />
              <div className="toggle-label-group">
                <span className="toggle-title">Habilitar em todas as fazendas (Global)</span>
                <span className="toggle-desc">
                  Este parceiro estará visível em todas as unidades do grupo.
                </span>
              </div>
            </div>
          </div>

          {!formData.is_global && (
            <div className="form-group full-width" style={{ marginBottom: 0 }}>
              <label>Vincular a Fazendas Específicas</label>
              <div className="tauze-multi-select-container">
                <div
                  className="tauze-multi-select-trigger"
                  onClick={() => setIsFarmDropdownOpen(!isFarmDropdownOpen)}
                >
                  <div className="selected-chips">
                    {formData.fazendas_vinculadas.length === 0 ? (
                      <span className="placeholder">Nenhuma fazenda selecionada</span>
                    ) : (
                      formData.fazendas_vinculadas.map((fid) => {
                        const farm = farms.find((f) => f.id === fid);
                        return (
                          <span key={fid} className="tauze-chip">
                            {farm?.name || 'Fazenda'}
                            <button
                              type="button"
                              onClick={(e) => {
                                e.stopPropagation();
                                setFormData({
                                  ...formData,
                                  fazendas_vinculadas: formData.fazendas_vinculadas.filter(
                                    (id) => id !== fid
                                  ),
                                });
                              }}
                            >
                              ×
                            </button>
                          </span>
                        );
                      })
                    )}
                  </div>
                  <ChevronDown
                    size={18}
                    className={`chevron ${isFarmDropdownOpen ? 'open' : ''}`}
                  />
                </div>

                {isFarmDropdownOpen && (
                  <div className="tauze-multi-select-dropdown">
                    {farms.map((farm) => (
                      <div
                        key={farm.id}
                        className={`dropdown-item ${formData.fazendas_vinculadas.includes(farm.id) ? 'selected' : ''}`}
                        onClick={() => {
                          const isSelected = formData.fazendas_vinculadas.includes(farm.id);
                          setFormData({
                            ...formData,
                            fazendas_vinculadas: isSelected
                              ? formData.fazendas_vinculadas.filter((id) => id !== farm.id)
                              : [...formData.fazendas_vinculadas, farm.id],
                          });
                        }}
                      >
                        <div className="checkbox-mini">
                          {formData.fazendas_vinculadas.includes(farm.id) && <Check size={12} />}
                        </div>
                        <span>{farm.name}</span>
                      </div>
                    ))}
                  </div>
                )}
              </div>
            </div>
          )}
        </div>
      </div>

      <style>{`
        .tauze-toggle-row {
          display: flex;
          align-items: center;
          gap: 16px;
          padding: 16px;
          background: hsl(var(--bg-main) / 0.3);
          border: 1px solid hsl(var(--border));
          border-radius: 16px;
          cursor: pointer;
          transition: 0.2s;
        }

        .tauze-toggle-row:hover {
          border-color: hsl(var(--brand) / 0.5);
          background: hsl(var(--bg-main) / 0.5);
        }

        .tauze-toggle-switch {
          width: 44px;
          height: 24px;
          background: #cbd5e1;
          border-radius: 100px;
          position: relative;
          transition: 0.3s cubic-bezier(0.4, 0, 0.2, 1);
        }

        .tauze-toggle-switch::after {
          content: '';
          position: absolute;
          left: 3px;
          top: 3px;
          width: 18px;
          height: 18px;
          background: hsl(var(--bg-card));
          border-radius: 50%;
          transition: 0.3s cubic-bezier(0.4, 0, 0.2, 1);
          box-shadow: 0 2px 4px rgba(0,0,0,0.1);
        }

        .tauze-toggle-switch.active {
          background: #10b981;
        }

        .tauze-toggle-switch.active::after {
          left: calc(100% - 21px);
        }

        .toggle-label-group {
          display: flex;
          flex-direction: column;
          gap: 2px;
        }

        .toggle-title {
          font-size: 13px;
          font-weight: 800;
          color: hsl(var(--text-main));
        }

        .toggle-desc {
          font-size: 11px;
          color: hsl(var(--text-muted));
          font-weight: 500;
        }

        .tauze-multi-select-container {
          position: relative;
          width: 100%;
        }

        .tauze-multi-select-trigger {
          min-height: 48px;
          padding: 8px 16px;
          background: hsl(var(--bg-card));
          border: 1px solid hsl(var(--border));
          border-radius: 12px;
          display: flex;
          align-items: center;
          justify-content: space-between;
          cursor: pointer;
          transition: 0.2s;
        }

        .tauze-multi-select-trigger:hover {
          border-color: hsl(var(--brand) / 0.5);
        }

        .selected-chips {
          display: flex;
          flex-wrap: wrap;
          gap: 6px;
        }

        .tauze-chip {
          display: flex;
          align-items: center;
          gap: 6px;
          background: hsl(var(--brand) / 0.1);
          color: hsl(var(--brand));
          padding: 4px 10px;
          border-radius: 8px;
          font-size: 11px;
          font-weight: 800;
          text-transform: uppercase;
        }

        .tauze-chip button {
          border: none;
          background: transparent;
          color: inherit;
          font-size: 14px;
          padding: 0;
          cursor: pointer;
          line-height: 1;
        }

        .placeholder {
          color: hsl(var(--text-muted));
          font-size: 13px;
        }

        .chevron {
          color: hsl(var(--text-muted));
          transition: 0.3s;
        }

        .chevron.open {
          transform: rotate(180deg);
        }

        .tauze-multi-select-dropdown {
          position: absolute;
          top: calc(100% + 4px);
          left: 0;
          right: 0;
          background: hsl(var(--bg-card));
          border: 1px solid hsl(var(--border));
          border-radius: 12px;
          box-shadow: var(--shadow-lg);
          z-index: 50;
          max-height: 200px;
          overflow-y: auto;
          padding: 6px;
        }

        .dropdown-item {
          display: flex;
          align-items: center;
          gap: 12px;
          padding: 10px 12px;
          border-radius: 8px;
          cursor: pointer;
          transition: 0.2s;
          font-size: 13px;
          font-weight: 600;
        }

        .dropdown-item:hover {
          background: hsl(var(--bg-main));
        }

        .dropdown-item.selected {
          color: hsl(var(--brand));
          background: hsl(var(--brand) / 0.05);
        }

        .checkbox-mini {
          width: 18px;
          height: 18px;
          border: 2px solid hsl(var(--border-strong));
          border-radius: 4px;
          display: flex;
          align-items: center;
          justify-content: center;
          transition: 0.2s;
        }

        .selected .checkbox-mini {
          background: hsl(var(--brand));
          border-color: hsl(var(--brand));
          color: white;
        }
      `}</style>
      <style>{`
        .tauze-input-with-action {
          position: relative;
          display: flex;
          align-items: center;
        }

        .tauze-input-with-action input {
          width: 100%;
          padding-right: 46px !important;
        }

        .action-trigger-btn {
          position: absolute;
          right: 8px;
          width: 32px;
          height: 32px;
          border-radius: 8px;
          border: none;
          background: hsl(var(--bg-main));
          color: hsl(var(--brand));
          display: flex;
          align-items: center;
          justify-content: center;
          cursor: pointer;
          transition: 0.2s;
        }

        .action-trigger-btn:hover:not(:disabled) {
          background: hsl(var(--brand));
          color: white;
        }

        .action-trigger-btn:disabled {
          opacity: 0.5;
          cursor: not-allowed;
          color: hsl(var(--text-muted));
        }

        .spinner-tiny {
          width: 16px;
          height: 16px;
          border: 2px solid hsl(var(--brand) / 0.3);
          border-top-color: hsl(var(--brand));
          border-radius: 50%;
          animation: spin 0.8s linear infinite;
        }

        @keyframes spin {
          to { transform: rotate(360deg); }
        }
      `}</style>
    </SidePanel>
  );
};
