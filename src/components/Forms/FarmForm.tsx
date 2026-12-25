import { decimal } from '../../utils/format';
import React, { useState, useMemo } from 'react';
import { useFormDraft } from '../../hooks/useFormDraft';

import {
  Map,
  Maximize,
  MapPin,
  Building2,
  FileText,
  Hash,
  ChevronDown,
  ChevronUp,
  Leaf,
  Landmark,
  Search,
  Truck,
  Scale,
} from 'lucide-react';
import { showValidationAlert } from '../../utils/validationAlert';
import { fetchCEPData } from '../../utils/cep';
import { TIPO_EXPLORACAO_LABEL } from '../../pages/Finance/LCDPR/utils/lcdprFileBuilder';
import { CodMunIbgeField } from './UI/CodMunIbgeField';
import {
  algumPreenchido,
  maskCAEPF,
  maskCEP,
  soDigitos,
  validarCAEPF,
  validarCEP,
  validarCodMunIbge,
  validarParticipacao,
} from '../../utils/lcdprCadastro';
import { CampoNumero } from '../../components/Form/CampoNumero';
import { SidePanel } from '../Layout/SidePanel';
import { erroAreaUtil } from '../../utils/limitesZootecnicos';
import { useTenant } from '../../contexts/TenantContext';
import { SearchableSelect } from './SearchableSelect';
import { FormSection } from './UI/FormSection';
import { OQueVoceCria } from './OQueVoceCria';
import { useEspeciesParaEscolher } from '../../hooks/useEspeciesParaEscolher';
import { especiesDaFazenda, especiesParaGravar } from '../../utils/especiesDaFazenda';

interface FarmFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
  initialData?: any;
  actionId?: number;
}

export const FarmForm: React.FC<FarmFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialData,
  actionId,
}) => {
  const { companies, activeTenantId } = useTenant();
  const opcoesDeCriacao = useEspeciesParaEscolher(activeTenantId, isOpen && !!activeTenantId);
  const INITIAL_FORM = {
    name: '',
    especies: especiesDaFazenda(),
    registrationNumber: '',
    nirf: '',
    car: '',
    situacao_ambiental: 'Regular',
    totalArea: '',
    area_util: '',
    location: '',
    municipio: '',
    uf: '',
    companyId: '',
    description: '',
    // Dados para o LCDPR (registro 0040), todos opcionais. Padrões = padrões do banco.
    tipo_exploracao: '1',
    participacao_pct: '100',
    lcdpr_caepf: '',
    cep: '',
    endereco: '',
    numero: '',
    complemento: '',
    bairro: '',
    cod_mun_ibge: '',
    configuracoes: {
      peso_minimo_abate_kg: '' as string | number,
      capacidade_max_truck: '' as string | number,
      capacidade_max_carreta: '' as string | number,
      capacidade_max_bitrem: '' as string | number,
      capacidade_max_rodotrem: '' as string | number,
    },
  };
  const { formData, setFormData, clearDraft } = useFormDraft({
    key: `farm_form_${activeTenantId}`,
    initialState: INITIAL_FORM,
    isOpen,
    isEditMode: !!initialData,
  });

  const [loading, setLoading] = useState(false);
  const [locOpen, setLocOpen] = useState(false);
  const [obsOpen, setObsOpen] = useState(false);
  const [configOpen, setConfigOpen] = useState(false);
  // Seção do LCDPR: recolhida, exceto ao editar uma fazenda que já tem dados dela. O estado
  // manual vale só para o item atual (a chave muda quando se abre outro item).
  const chaveItem = isOpen ? String(initialData?.id ?? 'novo') : '';
  const [abertura, setAbertura] = useState({ chave: '', aberto: false });
  const temDadosLcdpr =
    !!initialData &&
    (algumPreenchido([
      initialData.lcdpr_caepf,
      initialData.endereco,
      initialData.cep,
      initialData.cod_mun_ibge,
      initialData.bairro,
      initialData.numero,
    ]) ||
      Number(initialData.tipo_exploracao ?? 1) !== 1 ||
      Number(initialData.participacao_pct ?? 100) !== 100);
  const lcdprOpen = abertura.chave === chaveItem ? abertura.aberto : temDadosLcdpr;
  const setLcdprOpen = (aberto: boolean) => setAbertura({ chave: chaveItem, aberto });
  const [buscandoCep, setBuscandoCep] = useState(false);

  React.useEffect(() => {
    if (!isOpen || !initialData) {
      return;
    }
    setFormData({
      name: initialData.nome || initialData.name || '',
      especies: especiesDaFazenda(initialData.especies),
      registrationNumber: initialData.ie_produtor || initialData.registrationNumber || '',
      nirf: initialData.nirf || '',
      car: initialData.car || '',
      situacao_ambiental: initialData.situacao_ambiental || 'Regular',
      tipo_exploracao: String(initialData.tipo_exploracao ?? '1'),
      participacao_pct:
        initialData.participacao_pct == null ? '100' : String(initialData.participacao_pct),
      lcdpr_caepf: maskCAEPF(initialData.lcdpr_caepf || ''),
      cep: maskCEP(initialData.cep || ''),
      endereco: initialData.endereco || '',
      numero: initialData.numero || '',
      complemento: initialData.complemento || '',
      bairro: initialData.bairro || '',
      cod_mun_ibge: initialData.cod_mun_ibge || '',
      totalArea: (initialData.area_total || initialData.totalArea)?.toString() || '',
      area_util: initialData.area_util?.toString() || '',
      location: initialData.localizacao || initialData.location || '',
      municipio: initialData.municipio || '',
      uf: initialData.uf || '',
      companyId: initialData.unidade_id || initialData.companyId || '',
      description: initialData.observacoes || initialData.description || '',
      configuracoes: {
        peso_minimo_abate_kg: initialData.configuracoes?.peso_minimo_abate_kg || '',
        capacidade_max_truck: initialData.configuracoes?.capacidade_max_truck || '',
        capacidade_max_carreta: initialData.configuracoes?.capacidade_max_carreta || '',
        capacidade_max_bitrem: initialData.configuracoes?.capacidade_max_bitrem || '',
        capacidade_max_rodotrem: initialData.configuracoes?.capacidade_max_rodotrem || '',
      },
    });
  }, [isOpen, initialData]);

  // --- MOTOR MATEMÁTICO DE APROVEITAMENTO ---
  const aproveitamento = useMemo(() => {
    const t = parseFloat(formData.totalArea);
    const u = parseFloat(formData.area_util);
    if (!isNaN(t) && !isNaN(u) && t > 0) {
      const percent = (u / t) * 100;
      return percent > 100 ? 100 : percent;
    }
    return 0;
  }, [formData.totalArea, formData.area_util]);

  const buscarCep = async () => {
    if (soDigitos(formData.cep).length !== 8) {
      return;
    }
    setBuscandoCep(true);
    try {
      const d = await fetchCEPData(formData.cep);
      setFormData((prev) => ({
        ...prev,
        endereco: [d.tipo_logradouro, d.street].filter(Boolean).join(' ') || prev.endereco,
        bairro: d.neighborhood || prev.bairro,
        municipio: prev.municipio || d.city,
        uf: prev.uf || d.state,
      }));
    } catch {
      showValidationAlert('Não foi possível localizar este CEP. Preencha o endereço manualmente.');
    } finally {
      setBuscandoCep(false);
    }
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    const especies = especiesParaGravar(opcoesDeCriacao, formData.especies ?? especiesDaFazenda());
    const erros = [
      especies?.length === 0 ? 'Marque pelo menos uma criação em "O que você cria".' : null,
      erroAreaUtil(formData.totalArea, formData.area_util),
      validarCAEPF(formData.lcdpr_caepf),
      validarCEP(formData.cep),
      validarCodMunIbge(formData.cod_mun_ibge),
      validarParticipacao(formData.participacao_pct),
      String(formData.numero ?? '').trim().length > 6
        ? 'Número do endereço do imóvel aceita no máximo 6 caracteres (use S/N se não há número).'
        : null,
    ].filter((m): m is string => !!m);
    if (erros.length > 0) {
      showValidationAlert(erros);
      return;
    }
    setLoading(true);
    try {
      await onSubmit({ ...formData, especies });
      clearDraft();
    } catch (err) {
      console.error('Error in FarmForm handleSubmit:', err);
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
      title={initialData ? 'Editar Fazenda' : 'Cadastrar Nova Fazenda'}
      subtitle={
        initialData
          ? 'Atualize os dados da sua unidade produtiva.'
          : 'Adicione uma unidade produtiva e vincule a uma empresa.'
      }
      icon={Map}
      loading={loading}
      submitLabel={initialData ? 'Salvar Alterações' : 'Salvar Fazenda'}
    >
      <section className="tauze-form-section">
        <FormSection title="Identificação Básica" badge="PASSO 01" marginTop={0} />
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label htmlFor="fazenda-campo-1" className="tauze-label">
              <Map size={14} /> Nome da Fazenda / Unidade
            </label>
            <input
              id="fazenda-campo-1"
              type="text"
              className="tauze-input"
              placeholder="Ex: Fazenda Santa Maria, Unidade Sul..."
              value={formData.name}
              onChange={(e) => setFormData({ ...formData, name: e.target.value })}
              required
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Building2 size={14} /> Empresa Responsável
            </label>
            <SearchableSelect
              ariaLabel="Empresa Responsável"
              value={formData.companyId}
              onChange={(val: any) => setFormData({ ...formData, companyId: val })}
              options={[
                { value: ``, label: `Selecione a empresa...` },
                ...(companies || []).map((c) => ({ value: String(c.id), label: String(c.name) })),
              ]}
            />
          </div>
        </div>
        <OQueVoceCria
          opcoes={opcoesDeCriacao}
          marcadas={formData.especies ?? especiesDaFazenda()}
          aoMudar={(especies) => setFormData((prev) => ({ ...prev, especies }))}
        />
      </section>

      <section className="tauze-form-section">
        <FormSection title="Compliance e Registros Oficiais" badge="PASSO 02" marginTop={0} />
        <div className="tauze-input-grid grid-col-3">
          <div className="tauze-field-group">
            <label htmlFor="fazenda-campo-2" className="tauze-label">
              <FileText size={14} /> Inscrição Estadual (IE)
            </label>
            <input
              id="fazenda-campo-2"
              type="text"
              className="tauze-input"
              placeholder="Número da IE..."
              value={formData.registrationNumber}
              onChange={(e) => setFormData({ ...formData, registrationNumber: e.target.value })}
            />
          </div>

          <div className="tauze-field-group">
            <label htmlFor="fazenda-campo-3" className="tauze-label">
              <Hash size={14} /> NIRF
              <span className="nirf-badge">Receita Federal</span>
            </label>
            <input
              id="fazenda-campo-3"
              type="text"
              className="tauze-input"
              placeholder="Ex: 1234567-8"
              value={formData.nirf}
              onChange={(e) => setFormData({ ...formData, nirf: e.target.value })}
            />
            <small className="field-hint">Obrigatório para o LCDPR</small>
          </div>

          <div className="tauze-field-group">
            <label htmlFor="fazenda-campo-4" className="tauze-label">
              <Leaf
                size={14}
                style={{ color: formData.situacao_ambiental === 'Regular' ? '#10b981' : '#ef4444' }}
              />
              Cadastro Ambiental (CAR)
            </label>
            <input
              id="fazenda-campo-4"
              type="text"
              className="tauze-input"
              placeholder="BR-0000..."
              value={formData.car}
              onChange={(e) => setFormData({ ...formData, car: e.target.value })}
            />
          </div>
        </div>
        <div className="tauze-input-grid grid-col-3" style={{ marginTop: '16px' }}>
          <div className="tauze-field-group span-1">
            <label htmlFor="fazenda-campo-5" className="tauze-label">
              Situação Ambiental (IBAMA)
            </label>
            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: '8px',
                padding: '8px 12px',
                background:
                  formData.situacao_ambiental === 'Regular'
                    ? 'hsl(var(--brand)/0.1)'
                    : 'rgba(239, 68, 68, 0.1)',
                borderRadius: '12px',
                border: `1px solid ${formData.situacao_ambiental === 'Regular' ? 'hsl(var(--brand)/0.3)' : 'rgba(239, 68, 68, 0.3)'}`,
              }}
            >
              <select
                id="fazenda-campo-5"
                className="tauze-input"
                style={{
                  border: 'none',
                  background: 'transparent',
                  padding: 0,
                  height: 'auto',
                  fontWeight: 700,
                  color:
                    formData.situacao_ambiental === 'Regular' ? 'hsl(var(--brand))' : '#ef4444',
                  width: '100%',
                  outline: 'none',
                  boxShadow: 'none',
                }}
                value={formData.situacao_ambiental}
                onChange={(e) => setFormData({ ...formData, situacao_ambiental: e.target.value })}
              >
                <option value="Regular">✔ Regular / Ativo</option>
                <option value="Pendente">⚠ Pendente / Em Análise</option>
                <option value="Suspenso">⛔ Suspenso / Embargado</option>
              </select>
            </div>
          </div>
        </div>
      </section>

      <section className="tauze-form-section" style={{ padding: 0 }}>
        <FormSection
          title="Dados para o LCDPR (opcional)"
          badge="PASSO 03"
          marginTop={0}
          onClick={() => setLcdprOpen(!lcdprOpen)}
          rightElement={
            <div style={{ color: 'hsl(var(--text-muted))' }}>
              {lcdprOpen ? <ChevronUp size={18} /> : <ChevronDown size={18} />}
            </div>
          }
          className="interactive-header"
        />

        {lcdprOpen && (
          <div style={{ padding: '24px' }}>
            <div className="tauze-form-info-box" style={{ marginBottom: 16 }}>
              <p>
                Só é necessário para quem entrega o <strong>Livro Caixa Digital (LCDPR)</strong>.
                Deixe em branco se não usa. O CAFIR/NIRF e a Inscrição Estadual ficam no Passo 02.
              </p>
            </div>

            <div className="tauze-input-grid grid-col-3">
              <div className="tauze-field-group">
                <label htmlFor="fazenda-campo-6" className="tauze-label">
                  <Landmark size={14} /> Tipo de Exploração
                </label>
                <select
                  id="fazenda-campo-6"
                  className="tauze-input"
                  value={formData.tipo_exploracao ?? '1'}
                  data-testid="tipo-exploracao"
                  onChange={(e) => setFormData({ ...formData, tipo_exploracao: e.target.value })}
                >
                  {Object.entries(TIPO_EXPLORACAO_LABEL).map(([cod, rotulo]) => (
                    <option key={cod} value={cod}>
                      {cod} - {rotulo}
                    </option>
                  ))}
                </select>
              </div>

              <div className="tauze-field-group">
                <label htmlFor="fazenda-campo-7" className="tauze-label">
                  Participação do declarante (%)
                </label>
                <input
                  id="fazenda-campo-7"
                  type="text"
                  inputMode="decimal"
                  className="tauze-input"
                  placeholder="100"
                  value={formData.participacao_pct ?? ''}
                  data-testid="participacao-pct"
                  onChange={(e) => setFormData({ ...formData, participacao_pct: e.target.value })}
                />
                {validarParticipacao(formData.participacao_pct) ? (
                  <small style={{ display: 'block', marginTop: 4, fontSize: 11, color: '#ef4444' }}>
                    {validarParticipacao(formData.participacao_pct)}
                  </small>
                ) : (
                  <small
                    style={{
                      display: 'block',
                      marginTop: 4,
                      fontSize: 11,
                      fontStyle: 'italic',
                      color: 'hsl(var(--text-muted))',
                    }}
                  >
                    Vazio = 100%
                  </small>
                )}
              </div>

              <div className="tauze-field-group">
                <label htmlFor="fazenda-campo-8" className="tauze-label">
                  <FileText size={14} /> CAEPF
                </label>
                <input
                  id="fazenda-campo-8"
                  type="text"
                  inputMode="numeric"
                  className="tauze-input"
                  placeholder="000.000.000/000-00"
                  value={formData.lcdpr_caepf ?? ''}
                  data-testid="lcdpr-caepf"
                  onChange={(e) =>
                    setFormData({ ...formData, lcdpr_caepf: maskCAEPF(e.target.value) })
                  }
                />
                {validarCAEPF(formData.lcdpr_caepf) ? (
                  <small style={{ display: 'block', marginTop: 4, fontSize: 11, color: '#ef4444' }}>
                    {validarCAEPF(formData.lcdpr_caepf)}
                  </small>
                ) : (
                  <small
                    style={{
                      display: 'block',
                      marginTop: 4,
                      fontSize: 11,
                      fontStyle: 'italic',
                      color: 'hsl(var(--text-muted))',
                    }}
                  >
                    Obrigatório na exploração individual
                  </small>
                )}
              </div>
            </div>

            {(Number(formData.tipo_exploracao) !== 1 ||
              (Number.isFinite(Number(String(formData.participacao_pct).replace(',', '.'))) &&
                Number(String(formData.participacao_pct).replace(',', '.')) < 100)) && (
              <div className="tauze-form-info-box" style={{ marginTop: 16 }}>
                <p>
                  Exploração não individual ou participação menor que 100%: cadastre os{' '}
                  <strong>terceiros</strong> (condôminos, arrendadores, parceiros, comodantes) na
                  aba <strong>Terceiros</strong> da página LCDPR, no menu Financeiro.
                </p>
              </div>
            )}

            <label
              className="tauze-label"
              style={{
                marginTop: 20,
                display: 'block',
                borderBottom: '1px solid hsl(var(--border))',
                paddingBottom: 8,
                marginBottom: 16,
              }}
            >
              <MapPin size={14} /> Endereço do imóvel rural
            </label>
            <div className="tauze-input-grid grid-col-3">
              <div className="tauze-field-group">
                <label htmlFor="fazenda-campo-9" className="tauze-label">
                  CEP
                </label>
                <div style={{ display: 'flex', gap: 8 }}>
                  <input
                    id="fazenda-campo-9"
                    type="text"
                    inputMode="numeric"
                    className="tauze-input"
                    placeholder="00000-000"
                    value={formData.cep ?? ''}
                    data-testid="fazenda-cep"
                    onChange={(e) => setFormData({ ...formData, cep: maskCEP(e.target.value) })}
                    onBlur={buscarCep}
                  />
                  <button
                    type="button"
                    className="glass-btn secondary sm"
                    onClick={buscarCep}
                    disabled={buscandoCep || soDigitos(formData.cep).length !== 8}
                    title="Buscar endereço pelo CEP"
                  >
                    <Search size={14} />
                  </button>
                </div>
                {validarCEP(formData.cep) && (
                  <small style={{ display: 'block', marginTop: 4, fontSize: 11, color: '#ef4444' }}>
                    {validarCEP(formData.cep)}
                  </small>
                )}
              </div>
              <div className="tauze-field-group span-2">
                <label htmlFor="fazenda-campo-10" className="tauze-label">
                  Endereço (estrada, rodovia, linha...)
                </label>
                <input
                  id="fazenda-campo-10"
                  type="text"
                  className="tauze-input"
                  placeholder="Ex: Rodovia MT-130, km 45"
                  value={formData.endereco ?? ''}
                  onChange={(e) => setFormData({ ...formData, endereco: e.target.value })}
                />
              </div>
              <div className="tauze-field-group">
                <label htmlFor="fazenda-campo-11" className="tauze-label">
                  Número
                </label>
                <input
                  id="fazenda-campo-11"
                  type="text"
                  className="tauze-input"
                  placeholder="S/N"
                  maxLength={6}
                  value={formData.numero ?? ''}
                  onChange={(e) => setFormData({ ...formData, numero: e.target.value })}
                />
              </div>
              <div className="tauze-field-group">
                <label htmlFor="fazenda-campo-12" className="tauze-label">
                  Complemento
                </label>
                <input
                  id="fazenda-campo-12"
                  type="text"
                  className="tauze-input"
                  value={formData.complemento ?? ''}
                  onChange={(e) => setFormData({ ...formData, complemento: e.target.value })}
                />
              </div>
              <div className="tauze-field-group">
                <label htmlFor="fazenda-campo-13" className="tauze-label">
                  Bairro / Distrito
                </label>
                <input
                  id="fazenda-campo-13"
                  type="text"
                  className="tauze-input"
                  value={formData.bairro ?? ''}
                  onChange={(e) => setFormData({ ...formData, bairro: e.target.value })}
                />
              </div>
              <div className="span-2">
                <CodMunIbgeField
                  value={formData.cod_mun_ibge ?? ''}
                  onChange={(v) => setFormData((prev) => ({ ...prev, cod_mun_ibge: v }))}
                  uf={formData.uf}
                  cidade={formData.municipio}
                  hint="Busca pelo Município e UF (Passo 05)."
                />
              </div>
            </div>
          </div>
        )}
      </section>

      <section className="tauze-form-section">
        <FormSection title="Inteligência Agronômica" badge="PASSO 04" marginTop={0} />
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label htmlFor="fazenda-campo-14" className="tauze-label">
              <Maximize size={14} /> Área Total (ha)
            </label>
            <CampoNumero
              id="fazenda-campo-14"
              casas={2}
              className="tauze-input"
              placeholder="Ex: 1.000,00"
              value={formData.totalArea}
              onChange={(e) => setFormData({ ...formData, totalArea: e.target.value })}
              required
            />
          </div>
          <div className="tauze-field-group">
            <label htmlFor="fazenda-campo-15" className="tauze-label">
              <Leaf size={14} /> Área Útil / Produtiva (ha)
            </label>
            <CampoNumero
              id="fazenda-campo-15"
              casas={2}
              className="tauze-input"
              placeholder="Ex: 800,00"
              value={formData.area_util}
              onChange={(e) => setFormData({ ...formData, area_util: e.target.value })}
            />
          </div>
        </div>

        {erroAreaUtil(formData.totalArea, formData.area_util) && (
          <span role="status" className="tauze-field-error">
            {erroAreaUtil(formData.totalArea, formData.area_util)}
          </span>
        )}

        {parseFloat(formData.totalArea) > 0 && parseFloat(formData.area_util) > 0 && (
          <div
            style={{
              marginTop: '16px',
              background: 'hsl(var(--bg-main)/0.5)',
              padding: '16px',
              borderRadius: '12px',
              border: '1px solid hsl(var(--border))',
            }}
          >
            <div
              style={{
                display: 'flex',
                justifyContent: 'space-between',
                marginBottom: '8px',
                fontSize: '12px',
                fontWeight: 800,
              }}
            >
              <span>Aproveitamento Produtivo</span>
              <span
                style={{
                  color:
                    aproveitamento >= 80 ? '#10b981' : aproveitamento >= 50 ? '#f59e0b' : '#ef4444',
                }}
              >
                {decimal(aproveitamento, 1)}%
              </span>
            </div>
            <div
              style={{
                width: '100%',
                height: '8px',
                background: 'hsl(var(--border))',
                borderRadius: '4px',
                overflow: 'hidden',
              }}
            >
              <div
                style={{
                  height: '100%',
                  width: `${aproveitamento}%`,
                  background:
                    aproveitamento >= 80 ? '#10b981' : aproveitamento >= 50 ? '#f59e0b' : '#ef4444',
                  transition: 'width 0.5s ease',
                }}
              />
            </div>
          </div>
        )}
      </section>

      <section className="tauze-form-section" style={{ padding: 0 }}>
        <FormSection
          title="Localização Padrão IBGE"
          badge="PASSO 05"
          marginTop={0}
          onClick={() => setLocOpen(!locOpen)}
          rightElement={
            <div style={{ color: 'hsl(var(--text-muted))' }}>
              {locOpen ? <ChevronUp size={18} /> : <ChevronDown size={18} />}
            </div>
          }
          className="interactive-header"
        />

        {locOpen && (
          <div style={{ padding: '24px' }}>
            <div className="tauze-input-grid grid-col-3">
              <div className="tauze-field-group">
                <label htmlFor="fazenda-campo-16" className="tauze-label">
                  Município
                </label>
                <input
                  id="fazenda-campo-16"
                  type="text"
                  className="tauze-input"
                  placeholder="Ex: Jataí"
                  value={formData.municipio}
                  onChange={(e) => setFormData({ ...formData, municipio: e.target.value })}
                />
              </div>

              <div className="tauze-field-group">
                <label htmlFor="fazenda-campo-17" className="tauze-label">
                  UF
                </label>
                <input
                  id="fazenda-campo-17"
                  type="text"
                  className="tauze-input"
                  placeholder="GO"
                  maxLength={2}
                  value={formData.uf}
                  onChange={(e) => setFormData({ ...formData, uf: e.target.value.toUpperCase() })}
                />
              </div>

              <div className="tauze-field-group">
                <label htmlFor="fazenda-campo-18" className="tauze-label">
                  <MapPin size={14} /> Exibição da Cidade/UF
                </label>
                <input
                  id="fazenda-campo-18"
                  type="text"
                  className="tauze-input"
                  placeholder="Ex: Jataí - GO"
                  value={formData.location}
                  onChange={(e) => setFormData({ ...formData, location: e.target.value })}
                />
              </div>
            </div>
          </div>
        )}
      </section>

      <section className="tauze-form-section" style={{ padding: 0 }}>
        <FormSection
          title="Detalhes Finais"
          badge="PASSO 06"
          marginTop={0}
          onClick={() => setObsOpen(!obsOpen)}
          rightElement={
            <div style={{ color: 'hsl(var(--text-muted))' }}>
              {obsOpen ? <ChevronUp size={18} /> : <ChevronDown size={18} />}
            </div>
          }
          className="interactive-header"
        />

        {obsOpen && (
          <div style={{ padding: '24px' }}>
            <div className="tauze-input-grid grid-col-1">
              <div className="tauze-field-group">
                <label htmlFor="fazenda-campo-19" className="tauze-label">
                  <FileText size={14} /> Observações / Descrição
                </label>
                <textarea
                  id="fazenda-campo-19"
                  className="tauze-input tauze-textarea"
                  placeholder="Breve descrição da atividade principal da unidade..."
                  value={formData.description}
                  onChange={(e) => setFormData({ ...formData, description: e.target.value })}
                  rows={3}
                />
              </div>
            </div>
          </div>
        )}
      </section>

      <section className="tauze-form-section" style={{ padding: 0 }}>
        <FormSection
          title="Configurações Operacionais & Logística"
          badge="PASSO 07"
          marginTop={0}
          onClick={() => setConfigOpen(!configOpen)}
          rightElement={
            <div style={{ color: 'hsl(var(--text-muted))' }}>
              {configOpen ? <ChevronUp size={18} /> : <ChevronDown size={18} />}
            </div>
          }
          className="interactive-header"
        />

        {configOpen && (
          <div style={{ padding: '24px' }}>
            <div className="tauze-input-grid grid-col-2">
              <div className="tauze-field-group">
                <label htmlFor="fazenda-campo-20" className="tauze-label">
                  <Scale size={14} /> Peso Mín. Abate (kg/cbç)
                </label>
                <CampoNumero
                  id="fazenda-campo-20"
                  className="tauze-input"
                  placeholder="Ex: 500"
                  value={formData.configuracoes.peso_minimo_abate_kg}
                  onChange={(e) =>
                    setFormData({
                      ...formData,
                      configuracoes: {
                        ...formData.configuracoes,
                        peso_minimo_abate_kg: e.target.value ? Number(e.target.value) : '',
                      },
                    })
                  }
                />
              </div>
            </div>

            <label
              className="tauze-label"
              style={{
                marginTop: '16px',
                display: 'block',
                borderBottom: '1px solid var(--border)',
                paddingBottom: '8px',
                marginBottom: '16px',
              }}
            >
              <Truck size={14} /> Capacidade Máxima de Frota (Cabeças)
            </label>
            <div className="tauze-input-grid grid-col-4">
              <div className="tauze-field-group">
                <label
                  htmlFor="fazenda-campo-21"
                  className="tauze-label"
                  style={{ fontSize: '11px' }}
                >
                  Truck
                </label>
                <CampoNumero
                  id="fazenda-campo-21"
                  casas={0}
                  className="tauze-input"
                  placeholder="Ex: 18"
                  value={formData.configuracoes.capacidade_max_truck}
                  onChange={(e) =>
                    setFormData({
                      ...formData,
                      configuracoes: {
                        ...formData.configuracoes,
                        capacidade_max_truck: e.target.value ? Number(e.target.value) : '',
                      },
                    })
                  }
                />
              </div>
              <div className="tauze-field-group">
                <label
                  htmlFor="fazenda-campo-22"
                  className="tauze-label"
                  style={{ fontSize: '11px' }}
                >
                  Carreta
                </label>
                <CampoNumero
                  id="fazenda-campo-22"
                  casas={0}
                  className="tauze-input"
                  placeholder="Ex: 25"
                  value={formData.configuracoes.capacidade_max_carreta}
                  onChange={(e) =>
                    setFormData({
                      ...formData,
                      configuracoes: {
                        ...formData.configuracoes,
                        capacidade_max_carreta: e.target.value ? Number(e.target.value) : '',
                      },
                    })
                  }
                />
              </div>
              <div className="tauze-field-group">
                <label
                  htmlFor="fazenda-campo-23"
                  className="tauze-label"
                  style={{ fontSize: '11px' }}
                >
                  Bi-trem
                </label>
                <CampoNumero
                  id="fazenda-campo-23"
                  casas={0}
                  className="tauze-input"
                  placeholder="Ex: 32"
                  value={formData.configuracoes.capacidade_max_bitrem}
                  onChange={(e) =>
                    setFormData({
                      ...formData,
                      configuracoes: {
                        ...formData.configuracoes,
                        capacidade_max_bitrem: e.target.value ? Number(e.target.value) : '',
                      },
                    })
                  }
                />
              </div>
              <div className="tauze-field-group">
                <label
                  htmlFor="fazenda-campo-24"
                  className="tauze-label"
                  style={{ fontSize: '11px' }}
                >
                  Rodo-trem
                </label>
                <CampoNumero
                  id="fazenda-campo-24"
                  casas={0}
                  className="tauze-input"
                  placeholder="Ex: 45"
                  value={formData.configuracoes.capacidade_max_rodotrem}
                  onChange={(e) =>
                    setFormData({
                      ...formData,
                      configuracoes: {
                        ...formData.configuracoes,
                        capacidade_max_rodotrem: e.target.value ? Number(e.target.value) : '',
                      },
                    })
                  }
                />
              </div>
            </div>
          </div>
        )}
      </section>

      <style>{`
        .nirf-badge {
          margin-left: 6px; font-size: 9px; font-weight: 800;
          padding: 1px 6px; border-radius: 5px;
          background: hsl(var(--brand) / 0.12); color: hsl(var(--brand));
          border: 1px solid hsl(var(--brand) / 0.25);
          letter-spacing: 0.06em; text-transform: uppercase; vertical-align: middle;
        }
        .field-hint {
          display: block; margin-top: 4px; font-size: 11px;
          color: hsl(var(--text-muted)); font-style: italic;
        }
      `}</style>
    </SidePanel>
  );
};
