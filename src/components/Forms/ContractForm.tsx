import React, { useState, useEffect } from 'react';
import { useFormDraft } from '../../hooks/useFormDraft';

import {
  FileText,
  User,
  Calendar,
  DollarSign,
  Building2,
  Hash,
  Settings,
  Users,
  Coins,
  Package,
  Activity,
  BarChart2,
} from 'lucide-react';
import { SidePanel } from '../Layout/SidePanel';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { SearchableSelect } from './SearchableSelect';
import { DateInput } from '../../components/Form/DateInput';
import { extrairObjeto, objetoDoContrato } from '../../utils/contratoObjeto';

interface ContractFormProps {
  isOpen: boolean;
  onClose: () => void;
  /** Devolver `false` quando a gravação falhar: o painel continua aberto com o que foi digitado. */
  onSubmit: (data: any) => unknown;
  /** Contrato existente (tem `id`) ou rascunho pré-preenchido (ex.: vindo da calculadora B3). */
  initialData?: any;
  actionId?: number;
}

// Data local (YYYY-MM-DD) calculada fora do render para manter a pureza
const todayLocalISO = () =>
  new Date(Date.now() - new Date().getTimezoneOffset() * 60000).toISOString().split('T')[0];

const arredonda = (n: number) => Math.round(n * 100) / 100;
const txt = (v: unknown) => (v === null || v === undefined ? '' : String(v));

export const ContractForm: React.FC<ContractFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialData,
  actionId,
}) => {
  const { activeTenantId } = useTenant();

  const { formData, setFormData, clearDraft } = useFormDraft({
    key: `contract_form_${activeTenantId}`,
    initialState: {
      contract_number: '',
      type: 'Venda de Gado (Futuro)',
      party_id: '',
      party_type: 'client' as 'client' | 'supplier',
      currency: 'BRL',
      product_name: '',
      product_quantity: 0,
      product_unit: '@',
      product_price: 0,
      price_mechanism: 'fixed',
      start_date: todayLocalISO(),
      end_date: '',
      total_value: 0,
      status: 'active',
      description: '',
      // VEN-04: termos de entrega e de preço (vazio = não definido; nenhum valor padrão)
      entrega_inicio: '',
      entrega_fim: '',
      tolerancia_pct: '',
      multa_pct: '',
      base_preco: '',
      rendimento_minimo_pct: '',
      praca: '',
      indexador: '',
      indexador_vencimento: '',
      diferencial_base: '',
      prazo_pagamento_dias: '',
      categoria_animal: '',
    },
    isOpen,
    isEditMode: !!initialData,
  });

  const [parties, setParties] = useState<any[]>([]);
  const [loading, setLoading] = useState(false);
  const isEdit = !!initialData?.id;

  // Abre o contrato existente (ou o rascunho vindo de outra tela) com o que está GRAVADO.
  useEffect(() => {
    if (!actionId || !initialData) {
      return;
    }
    const { clausulas } = extrairObjeto(initialData.descricao ?? initialData.description);
    const objeto = objetoDoContrato(initialData);
    const eCliente = initialData.cliente_id || !initialData.fornecedor_id;
    setFormData({
      contract_number: initialData.numero_contrato || '',
      type: initialData.tipo || 'Venda de Gado (Futuro)',
      party_id: initialData.cliente_id || initialData.fornecedor_id || '',
      party_type: eCliente ? 'client' : 'supplier',
      currency: objeto?.moeda || 'BRL',
      // Contrato gravado traz o objeto na descrição; rascunho de outra tela (ex.: calculadora B3)
      // traz product_* direto.
      product_name:
        objeto?.produto ||
        initialData.product_name ||
        (String(initialData.tipo || '').includes('Gado') ? 'Boi gordo' : ''),
      product_quantity: objeto?.quantidade ?? (Number(initialData.product_quantity) || 0),
      product_unit: objeto?.unidade || initialData.product_unit || '@',
      product_price: objeto?.preco ?? (Number(initialData.product_price) || 0),
      price_mechanism:
        objeto?.mecanismo || (Number(initialData.valor_total) > 0 ? 'fixed' : 'to_fix'),
      start_date: initialData.data_inicio || todayLocalISO(),
      end_date: initialData.data_fim || '',
      total_value: Number(initialData.valor_total) || 0,
      status: initialData.status || 'active',
      description: clausulas,
      entrega_inicio: initialData.entrega_inicio || '',
      entrega_fim: initialData.entrega_fim || '',
      tolerancia_pct: txt(initialData.tolerancia_pct),
      multa_pct: txt(initialData.multa_pct),
      base_preco: initialData.base_preco || '',
      rendimento_minimo_pct: txt(initialData.rendimento_minimo_pct),
      praca: initialData.praca || '',
      indexador: initialData.indexador || '',
      indexador_vencimento: initialData.indexador_vencimento || '',
      diferencial_base: txt(initialData.diferencial_base),
      prazo_pagamento_dias: txt(initialData.prazo_pagamento_dias),
      categoria_animal: initialData.categoria_animal || '',
    });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [initialData, actionId]);

  // Parceiros do papel escolhido (cliente OU fornecedor); inativos/bloqueados só se já forem o do contrato.
  useEffect(() => {
    if (!isOpen || !activeTenantId) {
      return;
    }
    let cancelado = false;
    supabase
      .from('parceiros')
      .select('id, nome, status')
      .eq('tenant_id', activeTenantId)
      .eq(formData.party_type === 'client' ? 'is_customer' : 'is_supplier', true)
      .order('nome')
      .then(({ data }) => {
        if (!cancelado && data) {
          setParties(
            data.filter(
              (p) =>
                String(p.status || 'ATIVO').toUpperCase() === 'ATIVO' || p.id === formData.party_id
            )
          );
        }
      });
    return () => {
      cancelado = true;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen, activeTenantId, formData.party_type]);

  // Preço fixo: valor = volume × preço quando os dois estão preenchidos. Sem eles, o valor
  // digitado/carregado é preservado (antes, abrir a edição zerava o valor do contrato).
  useEffect(() => {
    if (
      formData.price_mechanism === 'fixed' &&
      formData.product_quantity > 0 &&
      formData.product_price > 0
    ) {
      const total = arredonda(formData.product_quantity * formData.product_price);
      if (total !== formData.total_value) {
        setFormData((prev) => ({ ...prev, total_value: total }));
      }
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [formData.product_quantity, formData.product_price, formData.price_mechanism]);

  const totalCalculado =
    formData.price_mechanism === 'fixed' &&
    formData.product_quantity > 0 &&
    formData.product_price > 0;

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setLoading(true);
    try {
      const ok = await onSubmit({
        ...formData,
        total_value: formData.price_mechanism === 'fixed' ? formData.total_value : 0,
      });
      if (ok === false) {
        return; // gravação falhou: mantém o painel aberto
      }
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
      title={isEdit ? 'Editar Contrato' : 'Novo Contrato / Hedge'}
      subtitle="Registre contratos de compra, venda ou proteção de preço com o parceiro, o objeto e o prazo."
      icon={FileText}
      loading={loading}
      submitLabel={isEdit ? 'Salvar Alterações' : 'Registrar Contrato'}
    >
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 01</div>
          <h4 className="tauze-section-title">Dados Gerais do Contrato</h4>
        </div>
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Settings size={14} /> Tipo de Operação
            </label>
            <SearchableSelect
              value={formData.type}
              onChange={(val: any) => setFormData({ ...formData, type: val })}
              options={[
                { value: 'Venda de Gado (Futuro)', label: 'Venda de Gado (Futuro)' },
                { value: 'Venda de Grãos', label: 'Venda de Grãos' },
                { value: 'Compra de Grãos (Barter)', label: 'Compra de Grãos (Barter)' },
                { value: 'Arrendamento de Terras', label: 'Arrendamento de Terras' },
                { value: 'Hedge / Derivativos', label: 'Hedge / Derivativos' },
                { value: 'Prestação de Serviço', label: 'Prestação de Serviço' },
              ]}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Hash size={14} /> Número do Contrato
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Ex: CNT-2026-088..."
              value={formData.contract_number}
              onChange={(e) => setFormData({ ...formData, contract_number: e.target.value })}
              required
            />
          </div>
        </div>

        <div className="tauze-input-grid grid-col-3" style={{ marginTop: '16px' }}>
          <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
            <label className="tauze-label">
              <Users size={14} /> Parceiro Comercial
            </label>
            <div style={{ display: 'grid', gridTemplateColumns: '1fr 2fr', gap: '8px' }}>
              <div className="tauze-form-radio-group" style={{ margin: 0 }}>
                <div
                  className={`tauze-form-radio-item ${formData.party_type === 'client' ? 'active' : ''}`}
                  onClick={() => setFormData({ ...formData, party_type: 'client', party_id: '' })}
                  style={{ padding: '8px', fontSize: '11px' }}
                >
                  <User size={14} /> Cliente
                </div>
                <div
                  className={`tauze-form-radio-item ${formData.party_type === 'supplier' ? 'active' : ''}`}
                  onClick={() => setFormData({ ...formData, party_type: 'supplier', party_id: '' })}
                  style={{ padding: '8px', fontSize: '11px' }}
                >
                  <Building2 size={14} /> Fornecedor
                </div>
              </div>
              <SearchableSelect
                value={formData.party_id}
                onChange={(val: any) => setFormData({ ...formData, party_id: val })}
                options={[
                  { value: '', label: 'Selecione o parceiro...' },
                  ...(parties || []).map((p) => ({ value: String(p.id), label: String(p.nome) })),
                ]}
              />
            </div>
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Coins size={14} /> Moeda
            </label>
            <SearchableSelect
              value={formData.currency}
              onChange={(val: any) => setFormData({ ...formData, currency: val })}
              options={[
                { value: 'BRL', label: 'BRL (Real)' },
                { value: 'USD', label: 'USD (Dólar)' },
              ]}
            />
          </div>
        </div>
      </section>

      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 02</div>
          <h4 className="tauze-section-title">Objeto do Contrato e Precificação</h4>
        </div>

        <div className="tauze-input-grid grid-col-4">
          <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
            <label className="tauze-label">
              <Package size={14} /> Produto / Ativo-Objeto
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Ex: Boi gordo, Novilha, Soja, Milho..."
              value={formData.product_name}
              onChange={(e) => setFormData({ ...formData, product_name: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Activity size={14} /> Volume Total
            </label>
            <input
              className="tauze-input"
              type="number"
              step="0.01"
              min="0"
              value={formData.product_quantity}
              onChange={(e) =>
                setFormData({ ...formData, product_quantity: parseFloat(e.target.value) || 0 })
              }
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Hash size={14} /> Unidade
            </label>
            <SearchableSelect
              value={formData.product_unit}
              onChange={(val: any) => setFormData({ ...formData, product_unit: val })}
              options={[
                { value: '@', label: 'Arrobas (@)' },
                { value: 'CAB', label: 'Cabeças (CAB)' },
                { value: 'KG', label: 'Quilogramas (KG)' },
                { value: 'SC', label: 'Sacas (SC)' },
                { value: 'TON', label: 'Toneladas (TON)' },
                { value: 'UN', label: 'Unidades' },
              ]}
            />
          </div>
        </div>

        <div
          className="tauze-input-grid grid-col-3"
          style={{
            marginTop: '16px',
            background: 'hsl(var(--brand)/0.05)',
            padding: '16px',
            borderRadius: '12px',
            border: '1px solid hsl(var(--brand)/0.2)',
          }}
        >
          <div className="tauze-field-group">
            <label className="tauze-label">
              <BarChart2 size={14} /> Mecanismo de Preço
            </label>
            <SearchableSelect
              value={formData.price_mechanism}
              onChange={(val: any) => setFormData({ ...formData, price_mechanism: val })}
              options={[
                { value: 'fixed', label: 'Preço Fixo Fechado' },
                { value: 'to_fix', label: 'A Fixar na Entrega' },
                { value: 'exchange', label: 'Referência de Bolsa (B3/CBOT)' },
              ]}
            />
          </div>

          {formData.price_mechanism === 'fixed' ? (
            <>
              <div className="tauze-field-group">
                <label className="tauze-label">
                  <DollarSign size={14} /> Preço por {formData.product_unit} ({formData.currency})
                </label>
                <input
                  className="tauze-input"
                  type="number"
                  step="0.01"
                  min="0"
                  value={formData.product_price}
                  onChange={(e) =>
                    setFormData({ ...formData, product_price: parseFloat(e.target.value) || 0 })
                  }
                />
              </div>
              <div className="tauze-field-group">
                <label className="tauze-label" style={{ color: 'hsl(var(--brand))' }}>
                  <DollarSign size={14} /> Valor Total do Contrato ({formData.currency})
                </label>
                <input
                  className="tauze-input"
                  type="number"
                  step="0.01"
                  min="0"
                  value={formData.total_value}
                  readOnly={totalCalculado}
                  title={
                    totalCalculado
                      ? 'Calculado: volume × preço'
                      : 'Informe o valor total (ou preencha volume e preço para calcular)'
                  }
                  onChange={(e) =>
                    setFormData({ ...formData, total_value: parseFloat(e.target.value) || 0 })
                  }
                  style={{
                    fontWeight: '800',
                    background: totalCalculado ? 'transparent' : undefined,
                    border: '1px dashed hsl(var(--brand)/0.5)',
                    color: 'hsl(var(--brand))',
                  }}
                />
              </div>
            </>
          ) : (
            <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
              <label className="tauze-label">
                <DollarSign size={14} /> Valor Total
              </label>
              <input
                className="tauze-input"
                type="text"
                value="[Valor em aberto: o preço será fixado depois]"
                readOnly
                style={{
                  fontWeight: '800',
                  background: 'hsl(var(--bg-card))',
                  fontStyle: 'italic',
                  color: 'hsl(var(--text-muted))',
                }}
              />
            </div>
          )}
        </div>
      </section>

      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <h4 className="tauze-section-title">Entrega e preço (opcional)</h4>
        </div>
        <p style={{ fontSize: 12, color: 'hsl(var(--text-muted))', margin: '0 0 12px' }}>
          Termos que se discutem com o comprador. Alimentam o saldo, o alerta de janela vencida e a
          multa estimada na execução do contrato. Mudar qualquer um deles pede nova aprovação.
        </p>
        <div className="tauze-input-grid grid-col-4">
          <div className="tauze-field-group">
            <label className="tauze-label">Janela de entrega: início</label>
            <input
              className="tauze-input"
              type="date"
              value={formData.entrega_inicio}
              onChange={(e) => setFormData({ ...formData, entrega_inicio: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Janela de entrega: fim</label>
            <input
              className="tauze-input"
              type="date"
              value={formData.entrega_fim}
              onChange={(e) => setFormData({ ...formData, entrega_fim: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Tolerância de volume (%)</label>
            <input
              className="tauze-input"
              type="number"
              step="0.01"
              min="0"
              max="100"
              value={formData.tolerancia_pct}
              onChange={(e) => setFormData({ ...formData, tolerancia_pct: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Multa por descumprimento (%)</label>
            <input
              className="tauze-input"
              type="number"
              step="0.01"
              min="0"
              max="100"
              value={formData.multa_pct}
              onChange={(e) => setFormData({ ...formData, multa_pct: e.target.value })}
            />
          </div>
        </div>
        <div className="tauze-input-grid grid-col-4" style={{ marginTop: '16px' }}>
          <div className="tauze-field-group">
            <label className="tauze-label">Base do preço</label>
            <SearchableSelect
              value={formData.base_preco}
              onChange={(val: any) => setFormData({ ...formData, base_preco: val })}
              options={[
                { value: '', label: 'Não definido' },
                { value: 'CARCACA', label: 'Carcaça (@)' },
                { value: 'PESO_VIVO', label: 'Peso vivo (kg)' },
                { value: 'CABECA', label: 'Cabeça' },
              ]}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Rendimento mínimo de carcaça (%)</label>
            <input
              className="tauze-input"
              type="number"
              step="0.01"
              min="0"
              max="100"
              value={formData.rendimento_minimo_pct}
              onChange={(e) => setFormData({ ...formData, rendimento_minimo_pct: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Praça</label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Ex.: Cáceres/MT"
              value={formData.praca}
              onChange={(e) => setFormData({ ...formData, praca: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Categoria do animal</label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Ex.: Boi gordo, vaca gorda"
              value={formData.categoria_animal}
              onChange={(e) => setFormData({ ...formData, categoria_animal: e.target.value })}
            />
          </div>
        </div>
        <div className="tauze-input-grid grid-col-4" style={{ marginTop: '16px' }}>
          <div className="tauze-field-group">
            <label className="tauze-label">Indexador do preço a fixar</label>
            <SearchableSelect
              value={formData.indexador}
              onChange={(val: any) => setFormData({ ...formData, indexador: val })}
              options={[
                { value: '', label: 'Não definido' },
                { value: 'CEPEA', label: 'CEPEA' },
                { value: 'B3', label: 'B3 (futuro)' },
                { value: 'MANUAL', label: 'Manual' },
              ]}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Vencimento do indexador</label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Ex.: BGIF27"
              value={formData.indexador_vencimento}
              onChange={(e) => setFormData({ ...formData, indexador_vencimento: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Diferencial de base (R$/@)</label>
            <input
              className="tauze-input"
              type="number"
              step="0.01"
              value={formData.diferencial_base}
              onChange={(e) => setFormData({ ...formData, diferencial_base: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Prazo de pagamento (dias)</label>
            <input
              className="tauze-input"
              type="number"
              step="1"
              min="0"
              max="365"
              value={formData.prazo_pagamento_dias}
              onChange={(e) => setFormData({ ...formData, prazo_pagamento_dias: e.target.value })}
            />
          </div>
        </div>
      </section>

      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 03</div>
          <h4 className="tauze-section-title">Prazos e Cláusulas</h4>
        </div>
        <div className="tauze-input-grid grid-col-3">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Calendar size={14} /> Data de Assinatura / Início
            </label>
            <DateInput
              className="tauze-input"
              type="date"
              value={formData.start_date}
              onChange={(e) => setFormData({ ...formData, start_date: e.target.value })}
              required
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Calendar size={14} /> Data Limite de Entrega / Vencimento
            </label>
            <DateInput
              className="tauze-input"
              type="date"
              value={formData.end_date}
              onChange={(e) => setFormData({ ...formData, end_date: e.target.value })}
              required
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Activity size={14} /> Situação
            </label>
            <SearchableSelect
              value={formData.status}
              onChange={(val: any) => setFormData({ ...formData, status: val })}
              options={[
                { value: 'active', label: 'Vigente' },
                { value: 'completed', label: 'Encerrado' },
              ]}
            />
          </div>
        </div>

        <div className="tauze-input-grid grid-col-1" style={{ marginTop: '16px' }}>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <FileText size={14} /> Cláusulas Principais / Multas e Garantias
            </label>
            <textarea
              className="tauze-input tauze-textarea"
              placeholder="Descreva as condições de entrega, penalidades por atraso, padrão de qualidade, CPR atrelada..."
              value={formData.description}
              onChange={(e) => setFormData({ ...formData, description: e.target.value })}
              rows={3}
              style={{ minHeight: '60px' }}
            />
          </div>
        </div>
      </section>
    </SidePanel>
  );
};
