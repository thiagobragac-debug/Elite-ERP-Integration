import { SearchableSelect } from './SearchableSelect';
import { useFormDraft } from '../../hooks/useFormDraft';

import React, { useState } from 'react';
import {
  Building2,
  CreditCard,
  Hash,
  Info,
  Activity,
  ShieldCheck,
  TrendingUp,
  Tractor,
} from 'lucide-react';
import { SidePanel } from '../Layout/SidePanel';
import { useTenant } from '../../contexts/TenantContext';
import { showValidationAlert } from '../../utils/validationAlert';
import {
  BANCOS_COMUNS,
  soDigitos,
  sugerirCodigoBanco,
  validarCodigoBanco,
} from '../../utils/lcdprCadastro';

interface BankAccountFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
  initialData?: any;
  actionId?: number;
}

export const BankAccountForm: React.FC<BankAccountFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialData,
  actionId,
}) => {
  const { companies, activeCompany, activeTenantId } = useTenant();

  const INITIAL_BANK_FORM = {
    banco: '',
    codigo_banco: '',
    agencia: '',
    conta: '',
    tipo: 'CORRENTE',
    saldo_inicial: '0',
    saldo_inicial_data: '',
    limite_credito: '0',
    benchmark_rendimento: '',
    taxa_juros: '',
    descricao: '',
    unidade_id: activeCompany?.id || (null as string | null),
    is_global: false,
  };

  const { formData, setFormData, clearDraft } = useFormDraft({
    key: `bank_account_form_${activeTenantId}`,
    initialState: INITIAL_BANK_FORM,
    isOpen,
    isEditMode: !!initialData,
  });

  const [loading, setLoading] = useState(false);
  const sugestaoBanco = sugerirCodigoBanco(formData.banco);

  React.useEffect(() => {
    if (!isOpen || !initialData) {
      return;
    }
    setFormData({
      banco: initialData.banco || '',
      codigo_banco: initialData.codigo_banco || '',
      agencia: initialData.agencia || '',
      conta: initialData.conta || '',
      tipo: initialData.tipo || 'CORRENTE',
      saldo_inicial: initialData.saldo_atual?.toString() || '0',
      saldo_inicial_data: '',
      limite_credito: initialData.limite_credito?.toString() || '0',
      benchmark_rendimento: initialData.benchmark_rendimento || '',
      taxa_juros: initialData.taxa_juros || '',
      descricao: initialData.descricao || '',
      unidade_id: initialData.is_global
        ? null
        : initialData.unidade_id || activeCompany?.id || null,
      is_global: initialData.is_global || false,
    });
  }, [initialData, isOpen, activeCompany, actionId]);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    const erroBanco = formData.tipo === 'CAIXA' ? null : validarCodigoBanco(formData.codigo_banco);
    if (erroBanco) {
      showValidationAlert(erroBanco);
      return;
    }
    if (!String(formData.banco || '').trim()) {
      showValidationAlert('Informe o banco ou a instituição da conta.');
      return;
    }
    setLoading(true);
    try {
      await onSubmit(formData);
      clearDraft();
    } catch {
      // a tela já mostrou o aviso do erro; o rascunho fica para o usuário corrigir e salvar de novo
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
      title={initialData ? 'Editar Conta' : 'Nova Conta Bancária'}
      subtitle="Cadastre suas contas para conciliação e fluxo de caixa."
      icon={Building2}
      loading={loading}
      submitLabel={initialData ? 'Salvar Alterações' : 'Salvar Conta'}
      size="medium"
    >
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 01</div>
          <h4 className="tauze-section-title">Dados da Conta</h4>
        </div>

        <div className="tauze-field-group full-width">
          <label className="tauze-label">
            <Building2 size={14} /> Vinculação (CNPJ / Empresa)
          </label>
          <SearchableSelect
            value={formData.is_global ? 'GLOBAL' : formData.unidade_id || ''}
            onChange={(val: any) => {
              if (val === 'GLOBAL') {
                setFormData({ ...formData, is_global: true, unidade_id: null });
              } else {
                setFormData({ ...formData, is_global: false, unidade_id: val });
              }
            }}
            options={[
              { value: 'GLOBAL', label: 'Uso Global (Todos os CNPJs do Grupo)' },
              ...companies.map((c: any) => ({
                value: String(c.id),
                label: `${c.name} - ${c.document}`,
              })),
            ]}
          />
        </div>

        <div className="tauze-input-grid grid-col-2">
          {formData.tipo !== 'CAIXA' && (
            <>
              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Building2 size={14} /> Banco / Instituição
                </label>
                <input
                  type="text"
                  className="tauze-input"
                  placeholder="Ex: Banco do Brasil, Itaú..."
                  value={formData.banco}
                  onChange={(e) => setFormData({ ...formData, banco: e.target.value })}
                  required
                />
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Hash size={14} /> Código do Banco (compensação)
                </label>
                <input
                  type="text"
                  inputMode="numeric"
                  className="tauze-input"
                  placeholder="Ex: 001"
                  maxLength={3}
                  list="bancos-comuns-lista"
                  data-testid="codigo-banco"
                  value={formData.codigo_banco ?? ''}
                  onChange={(e) =>
                    setFormData({
                      ...formData,
                      codigo_banco: soDigitos(e.target.value).slice(0, 3),
                    })
                  }
                />
                <datalist id="bancos-comuns-lista">
                  {BANCOS_COMUNS.map((b) => (
                    <option key={b.codigo} value={b.codigo}>
                      {b.codigo} - {b.nome}
                    </option>
                  ))}
                </datalist>
                {validarCodigoBanco(formData.codigo_banco) ? (
                  <small style={{ display: 'block', marginTop: 4, fontSize: 11, color: '#ef4444' }}>
                    {validarCodigoBanco(formData.codigo_banco)}
                  </small>
                ) : !formData.codigo_banco && sugestaoBanco ? (
                  <small style={{ display: 'block', marginTop: 4, fontSize: 11 }}>
                    Sugestão pelo nome:{' '}
                    <button
                      type="button"
                      data-testid="usar-sugestao-banco"
                      onClick={() => setFormData({ ...formData, codigo_banco: sugestaoBanco })}
                      style={{
                        border: 'none',
                        background: 'transparent',
                        padding: 0,
                        cursor: 'pointer',
                        fontWeight: 700,
                        color: 'hsl(var(--brand))',
                        textDecoration: 'underline',
                      }}
                    >
                      usar {sugestaoBanco}
                    </button>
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
                    3 dígitos; usado no LCDPR (opcional)
                  </small>
                )}
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Hash size={14} /> Agência
                </label>
                <input
                  type="text"
                  className="tauze-input"
                  placeholder="0000"
                  value={formData.agencia}
                  onChange={(e) => setFormData({ ...formData, agencia: e.target.value })}
                  required
                />
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Hash size={14} /> Número da Conta
                </label>
                <input
                  type="text"
                  className="tauze-input"
                  placeholder="00000-0"
                  value={formData.conta}
                  onChange={(e) => setFormData({ ...formData, conta: e.target.value })}
                  required
                />
              </div>
            </>
          )}

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Info size={14} /> Descrição / Apelido
            </label>
            <input
              type="text"
              className="tauze-input"
              placeholder="Ex: Conta Principal"
              value={formData.descricao}
              onChange={(e) => setFormData({ ...formData, descricao: e.target.value })}
            />
          </div>
        </div>

        <div className="tauze-field-group full-width">
          <label className="tauze-label">
            <Activity size={14} /> Tipo de Conta
          </label>
          <div className="tauze-form-radio-group" style={{ gridTemplateColumns: 'repeat(5, 1fr)' }}>
            <div
              className={`tauze-form-radio-item ${formData.tipo === 'CORRENTE' ? 'active' : ''}`}
              onClick={() => setFormData({ ...formData, tipo: 'CORRENTE' })}
            >
              <CreditCard size={16} />
              <span>Corrente</span>
            </div>
            <div
              className={`tauze-form-radio-item ${formData.tipo === 'CUSTEIO' ? 'active' : ''}`}
              style={
                formData.tipo === 'CUSTEIO'
                  ? { background: '#f0fdf4', borderColor: '#166534', color: '#166534' }
                  : {}
              }
              onClick={() => setFormData({ ...formData, tipo: 'CUSTEIO' })}
            >
              <Tractor size={16} />
              <span>Custeio</span>
            </div>
            <div
              className={`tauze-form-radio-item ${formData.tipo === 'POUPANCA' ? 'active' : ''}`}
              onClick={() => setFormData({ ...formData, tipo: 'POUPANCA' })}
            >
              <Building2 size={16} />
              <span>Poupança</span>
            </div>
            <div
              className={`tauze-form-radio-item ${formData.tipo === 'INVESTIMENTO' ? 'active' : ''}`}
              onClick={() => setFormData({ ...formData, tipo: 'INVESTIMENTO' })}
            >
              <Activity size={16} />
              <span>Invest.</span>
            </div>
            <div
              className={`tauze-form-radio-item ${formData.tipo === 'CAIXA' ? 'active' : ''}`}
              onClick={() =>
                setFormData({
                  ...formData,
                  tipo: 'CAIXA',
                  banco: '',
                  codigo_banco: '',
                  agencia: '',
                  conta: '',
                })
              }
            >
              <Hash size={16} />
              <span>Caixa</span>
            </div>
          </div>
        </div>
      </section>

      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 02</div>
          <h4 className="tauze-section-title">Configurações Financeiras</h4>
        </div>

        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <CreditCard size={14} /> {initialData ? 'Saldo atual (R$)' : 'Saldo inicial (R$)'}
            </label>
            <input
              type="number"
              step="0.01"
              className="tauze-input"
              placeholder="0,00"
              value={formData.saldo_inicial}
              onChange={(e) => setFormData({ ...formData, saldo_inicial: e.target.value })}
              required
            />
            {initialData && (
              <span style={{ fontSize: 11, color: 'hsl(var(--text-muted))' }}>
                O saldo se move sozinho com pagamentos e recebimentos. Se você alterar este valor, o
                ajuste fica registrado no extrato.
              </span>
            )}
            {!initialData && (
              <>
                <label className="tauze-label" style={{ marginTop: 8 }}>
                  Saldo valendo desde (opcional)
                </label>
                <input
                  type="date"
                  className="tauze-input"
                  max={new Date().toLocaleDateString('en-CA')}
                  value={formData.saldo_inicial_data}
                  onChange={(e) => setFormData({ ...formData, saldo_inicial_data: e.target.value })}
                />
                <span style={{ fontSize: 11, color: 'hsl(var(--text-muted))' }}>
                  Para uma conta antiga, informe a data do saldo (ex.: 1º de janeiro) e o extrato
                  dos meses anteriores sai certo. Em branco, vale a data de hoje.
                </span>
              </>
            )}
          </div>

          {formData.tipo !== 'CAIXA' && formData.tipo !== 'CUSTEIO' && (
            <div className="tauze-field-group">
              <label className="tauze-label">
                <ShieldCheck size={14} /> Limite de Crédito (R$)
              </label>
              <input
                type="number"
                step="0.01"
                className="tauze-input"
                placeholder="0,00"
                value={formData.limite_credito}
                onChange={(e) => setFormData({ ...formData, limite_credito: e.target.value })}
              />
            </div>
          )}

          {formData.tipo === 'INVESTIMENTO' && (
            <div className="tauze-field-group full-width">
              <label className="tauze-label">
                <TrendingUp size={14} /> Benchmark Rendimento
              </label>
              <select
                className="tauze-input"
                value={formData.benchmark_rendimento}
                onChange={(e) => setFormData({ ...formData, benchmark_rendimento: e.target.value })}
              >
                <option value="">Nenhum</option>
                <option value="100% CDI">100% CDI</option>
                <option value="95% CDI">95% CDI</option>
                <option value="Poupança">Poupança</option>
                <option value="IPCA+">IPCA+</option>
              </select>
            </div>
          )}

          {formData.tipo === 'CUSTEIO' && (
            <div className="tauze-field-group full-width">
              <label className="tauze-label" style={{ color: '#166534' }}>
                <TrendingUp size={14} /> Taxa de Juros a.a. (%)
              </label>
              <input
                type="number"
                step="0.01"
                className="tauze-input"
                placeholder="Ex: 8.5"
                value={formData.taxa_juros}
                onChange={(e) => setFormData({ ...formData, taxa_juros: e.target.value })}
                style={{ borderColor: '#bbf7d0', background: '#f0fdf4' }}
              />
            </div>
          )}
        </div>
      </section>
    </SidePanel>
  );
};
