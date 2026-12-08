import React, { useState, useEffect } from 'react';
import { useFormDraft } from '../../hooks/useFormDraft';

import {
  User,
  Hash,
  Calendar,
  DollarSign,
  Activity,
  ShoppingCart,
  Package,
  Scale,
} from 'lucide-react';
import { SidePanel } from '../Layout/SidePanel';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { SearchableSelect } from './SearchableSelect';
import { DateInput } from '../../components/Form/DateInput';

interface SalesOrderFormProps {
  isOpen: boolean;
  onClose: () => void;
  /** Devolver `false` quando a gravação falhar: o painel continua aberto com o que foi digitado. */
  onSubmit: (data: any) => unknown;
  initialData?: any;
  actionId?: number;
}

// Data local (YYYY-MM-DD). Fora do componente para nao ser tratada como chamada impura no render.
const getLocalDateISO = () =>
  new Date(Date.now() - new Date().getTimezoneOffset() * 60000).toISOString().split('T')[0];

const arredonda = (n: number) => Math.round(n * 100) / 100;

export const SalesOrderForm: React.FC<SalesOrderFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialData,
  actionId,
}) => {
  const { activeTenantId } = useTenant();
  const [loading, setLoading] = useState(false);
  const [clients, setClients] = useState<any[]>([]);
  const [products, setProducts] = useState<any[]>([]);

  const { formData, setFormData, clearDraft } = useFormDraft({
    key: `sales_order_form_${activeTenantId}`,
    initialState: {
      clientId: '',
      orderNumber: '',
      date: getLocalDateISO(),
      status: 'pending',
      productId: '',
      quantity: 0,
      unit: '',
      unitPrice: 0,
      totalValue: 0,
    },
    isOpen,
    isEditMode: !!initialData,
  });

  // Clientes ativos e produtos vendáveis (quando o painel abre).
  useEffect(() => {
    if (!isOpen || !activeTenantId) {
      return;
    }
    let cancelado = false;
    Promise.all([
      supabase
        .from('parceiros')
        .select('id, nome, status')
        .eq('tenant_id', activeTenantId)
        .eq('is_customer', true)
        .order('nome'),
      supabase
        .from('produtos')
        .select('id, nome, unidade_medida')
        .eq('tenant_id', activeTenantId)
        .eq('is_sellable', true)
        .eq('is_active', true)
        .is('deleted_at', null)
        .order('nome'),
    ]).then(([c, p]) => {
      if (cancelado) {
        return;
      }
      setClients(
        (c.data || []).filter(
          (x) =>
            String(x.status || 'ATIVO').toUpperCase() === 'ATIVO' || x.id === formData.clientId
        )
      );
      setProducts(p.data || []);
    });
    return () => {
      cancelado = true;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen, activeTenantId]);

  // Edição: abre com o que está gravado (antes o painel abria vazio e sobrescrevia o pedido).
  useEffect(() => {
    if (!actionId || !initialData) {
      return;
    }
    const qtd = Number(initialData.quantidade) || 0;
    const total = Number(initialData.valor_total) || 0;
    setFormData({
      clientId: initialData.cliente_id || '',
      orderNumber: initialData.numero_pedido || '',
      date: initialData.data_pedido || getLocalDateISO(),
      status: initialData.status || 'pending',
      productId: initialData.produto_id || '',
      quantity: qtd,
      unit: initialData.unidade || '',
      unitPrice: qtd > 0 ? arredonda(total / qtd) : 0,
      totalValue: total,
    });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [initialData, actionId]);

  // Valor = quantidade × preço unitário quando os dois estão preenchidos; senão vale o digitado.
  const totalCalculado = formData.quantity > 0 && formData.unitPrice > 0;
  useEffect(() => {
    if (totalCalculado) {
      const total = arredonda(formData.quantity * formData.unitPrice);
      if (total !== formData.totalValue) {
        setFormData((prev) => ({ ...prev, totalValue: total }));
      }
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [formData.quantity, formData.unitPrice]);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setLoading(true);
    try {
      const ok = await onSubmit(formData);
      if (ok === false) {
        return; // gravação falhou: mantém o painel aberto com o que foi digitado
      }
      clearDraft();
      onClose();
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
      title={initialData?.id ? 'Editar Pedido de Venda' : 'Novo Pedido de Venda'}
      subtitle="Registre o cliente, o produto vendido, a quantidade e o valor combinado."
      icon={ShoppingCart}
      loading={loading}
      submitLabel={initialData?.id ? 'Salvar Alterações' : 'Salvar Pedido'}
      size="xxlarge"
    >
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 01</div>
          <h4 className="tauze-section-title">Identificação do Pedido</h4>
        </div>
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <User size={14} /> Cliente / Comprador
            </label>
            <SearchableSelect
              value={formData.clientId}
              onChange={(val: any) => setFormData({ ...formData, clientId: val })}
              options={[
                { value: '', label: 'Selecione o cliente...' },
                ...(clients || []).map((c) => ({ value: String(c.id), label: String(c.nome) })),
              ]}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Hash size={14} /> Número do Pedido (deixe vazio para gerar PV-0001...)
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Ex: PV-0001"
              value={formData.orderNumber}
              onChange={(e) => setFormData({ ...formData, orderNumber: e.target.value })}
            />
          </div>
        </div>

        <div className="tauze-input-grid grid-col-2" style={{ marginTop: '16px' }}>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Calendar size={14} /> Data do Pedido
            </label>
            <DateInput
              className="tauze-input"
              type="date"
              value={formData.date}
              onChange={(e) => setFormData({ ...formData, date: e.target.value })}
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
                { value: 'pending', label: 'Pendente' },
                { value: 'delivered', label: 'Entregue' },
                { value: 'canceled', label: 'Cancelado' },
              ]}
            />
          </div>
        </div>
      </section>

      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 02</div>
          <h4 className="tauze-section-title">Produto e Valores</h4>
        </div>
        <div className="tauze-input-grid grid-col-3">
          <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
            <label className="tauze-label">
              <Package size={14} /> Produto vendido
            </label>
            <SearchableSelect
              value={formData.productId}
              onChange={(val: any) => {
                const p = products.find((x) => String(x.id) === String(val));
                setFormData({
                  ...formData,
                  productId: val,
                  unit: p?.unidade_medida || formData.unit,
                });
              }}
              options={[
                { value: '', label: 'Selecione o produto...' },
                ...(products || []).map((p) => ({
                  value: String(p.id),
                  label: `${p.nome}${p.unidade_medida ? ` (${p.unidade_medida})` : ''}`,
                })),
              ]}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Scale size={14} /> Quantidade {formData.unit ? `(${formData.unit})` : ''}
            </label>
            <input
              className="tauze-input"
              type="number"
              step="0.01"
              min="0"
              value={formData.quantity}
              onChange={(e) =>
                setFormData({ ...formData, quantity: parseFloat(e.target.value) || 0 })
              }
            />
          </div>
        </div>

        <div className="tauze-input-grid grid-col-2" style={{ marginTop: '16px' }}>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <DollarSign size={14} /> Preço por {formData.unit || 'unidade'} (R$)
            </label>
            <input
              className="tauze-input"
              type="number"
              step="0.01"
              min="0"
              value={formData.unitPrice}
              onChange={(e) =>
                setFormData({ ...formData, unitPrice: parseFloat(e.target.value) || 0 })
              }
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label" style={{ color: 'hsl(var(--brand))' }}>
              <DollarSign size={14} /> Valor Total (R$)
            </label>
            <input
              className="tauze-input"
              type="number"
              step="0.01"
              min="0"
              value={formData.totalValue}
              readOnly={totalCalculado}
              title={
                totalCalculado
                  ? 'Calculado: quantidade × preço'
                  : 'Informe o valor total (ou preencha quantidade e preço para calcular)'
              }
              onChange={(e) =>
                setFormData({ ...formData, totalValue: parseFloat(e.target.value) || 0 })
              }
              style={{
                fontWeight: '800',
                border: '1px dashed hsl(var(--brand)/0.5)',
                color: 'hsl(var(--brand))',
              }}
            />
          </div>
        </div>
        <p
          style={{
            marginTop: '12px',
            fontSize: '11px',
            color: 'hsl(var(--text-muted))',
            fontWeight: 600,
          }}
        >
          Cada pedido registra um produto. Para vender mais de um produto ao mesmo cliente, registre
          um pedido por produto.
        </p>
      </section>
    </SidePanel>
  );
};
