import { lerTudo } from '../../utils/supabasePaging';
import { decimal } from '../../utils/format';
import { concordar } from '../../lib/concordar';
import React, { useState, useEffect } from 'react';
import toast from 'react-hot-toast';
import { placaValida } from '../../utils/placa';
import { useFormDraft } from '../../hooks/useFormDraft';

import {
  User,
  Hash,
  Calendar,
  Activity,
  ShoppingCart,
  Package,
  Truck,
  FileText,
  Banknote,
  Percent,
  Plus,
  Trash2,
} from 'lucide-react';
import { SidePanel } from '../Layout/SidePanel';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { SearchableSelect } from './SearchableSelect';
import { DateInput } from '../../components/Form/DateInput';
import type { SalesOrderItemInput } from '../../pages/Sales/SalesOrders/types';
import { hojeBrasilia } from '../../utils/date';
import { CampoNumero, CampoMoeda } from '../Form/CampoNumero';

interface SalesOrderFormProps {
  isOpen: boolean;
  onClose: () => void;
  /** Devolver `false` quando a gravação falhar: o painel continua aberto com o que foi digitado. */
  onSubmit: (data: any) => unknown;
  initialData?: any;
  actionId?: number;
}

// Data local (YYYY-MM-DD). Fora do componente para nao ser tratada como chamada impura no render.
const getLocalDateISO = () => hojeBrasilia();

const itemVazio = (): SalesOrderItemInput => ({
  produto_id: '',
  nome: '',
  unidade: '',
  quantidade: 0,
  preco_unitario: 0,
  desconto: 0,
});

const totalItem = (i: SalesOrderItemInput) =>
  Math.max(0, Number(i.quantidade) * Number(i.preco_unitario || 0) - Number(i.desconto || 0));

const brl = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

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
  const [parceirosTodos, setParceirosTodos] = useState<any[]>([]);
  const [products, setProducts] = useState<any[]>([]);
  const [contratosCliente, setContratosCliente] = useState<any[]>([]);

  const { formData, setFormData, clearDraft } = useFormDraft({
    key: `sales_order_form_${activeTenantId}`,
    initialState: {
      clientId: '',
      orderNumber: '',
      date: getLocalDateISO(),
      status: 'pending',
      items: [itemVazio()] as SalesOrderItemInput[],
      transportadora: '',
      placa_veiculo: '',
      numero_gta: '',
      forma_pagamento: '',
      contrato_id: '',
      comissao: 0,
      comissionado_id: '',
      comissao_base: 'LIQUIDO',
      comissao_modo: 'PROPORCIONAL',
      data_entrega_prevista: '',
      observacoes: '',
    },
    isOpen,
    isEditMode: !!initialData,
  });

  // Contratos vigentes e aprovados do cliente escolhido (o pedido pode ser entrega de um contrato).
  useEffect(() => {
    if (!isOpen || !activeTenantId || !formData.clientId) {
      queueMicrotask(() => setContratosCliente([]));
      return;
    }
    let ativo = true;
    supabase
      .from('contratos')
      .select('id, numero_contrato, produto_nome, quantidade, unidade')
      .eq('tenant_id', activeTenantId)
      .eq('cliente_id', formData.clientId)
      .eq('status', 'active')
      .eq('aprovacao', 'APROVADO')
      .order('created_at', { ascending: false })
      .limit(50)
      .then(({ data }) => {
        if (ativo) {
          setContratosCliente(data || []);
        }
      });
    return () => {
      ativo = false;
    };
  }, [isOpen, activeTenantId, formData.clientId]);

  // Clientes ativos e produtos vendáveis (quando o painel abre).
  useEffect(() => {
    if (!isOpen || !activeTenantId) {
      return;
    }
    let cancelado = false;
    lerTudo<any>(
      supabase
        .from('parceiros')
        .select('id, nome')
        .eq('tenant_id', activeTenantId)
        .order('nome')
        .order('id')
    ).then(({ data }) => {
      if (!cancelado) {
        setParceirosTodos(data || []);
      }
    });
    Promise.all([
      lerTudo<any>(
        supabase
          .from('parceiros')
          .select('id, nome, status')
          .eq('tenant_id', activeTenantId)
          .eq('is_customer', true)
          .order('nome')
          .order('id')
      ),
      lerTudo<any>(
        supabase
          .from('produtos')
          .select('id, nome, unidade_medida, custo_medio, preco_custo')
          .eq('tenant_id', activeTenantId)
          .eq('is_sellable', true)
          .eq('is_active', true)
          .is('deleted_at', null)
          .order('nome')
          .order('id')
      ),
    ]).then(([c, p]) => {
      if (cancelado) {
        return;
      }
      setClients(
        (c.data || []).filter(
          (x) => String(x.status || 'ATIVO').toUpperCase() === 'ATIVO' || x.id === formData.clientId
        )
      );
      setProducts(p.data || []);
    });
    return () => {
      cancelado = true;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen, activeTenantId]);

  // Edição: abre com o que está gravado (cabeçalho + itens).
  useEffect(() => {
    if (!actionId || !initialData?.id) {
      return;
    }
    let cancelado = false;
    (async () => {
      const { data: itens } = await supabase
        .from('pedidos_venda_itens')
        .select('produto_id, descricao, quantidade, unidade, preco_unitario, desconto')
        .eq('pedido_id', initialData.id)
        .order('created_at');
      if (cancelado) {
        return;
      }
      let items: SalesOrderItemInput[] = (itens || []).map((i: any) => ({
        produto_id: i.produto_id || '',
        nome: i.descricao || '',
        unidade: i.unidade || '',
        quantidade: Number(i.quantidade) || 0,
        preco_unitario: Number(i.preco_unitario) || 0,
        desconto: Number(i.desconto) || 0,
      }));
      // Pedido antigo (gravado só com 1 produto no cabeçalho, sem linhas de item).
      if (items.length === 0 && initialData.produto_id) {
        const qtd = Number(initialData.quantidade) || 0;
        items = [
          {
            produto_id: initialData.produto_id,
            nome: initialData.produto_nome || '',
            unidade: initialData.unidade || '',
            quantidade: qtd,
            preco_unitario:
              qtd > 0 ? Math.round((Number(initialData.valor_total) / qtd) * 100) / 100 : 0,
            desconto: 0,
          },
        ];
      }
      setFormData({
        clientId: initialData.cliente_id || '',
        orderNumber: initialData.numero_pedido || '',
        date: initialData.data_pedido || getLocalDateISO(),
        status: initialData.status || 'pending',
        items: items.length > 0 ? items : [itemVazio()],
        transportadora: initialData.transportadora || '',
        placa_veiculo: initialData.placa_veiculo || '',
        numero_gta: initialData.numero_gta || '',
        forma_pagamento: initialData.forma_pagamento || '',
        contrato_id: initialData.contrato_id || '',
        comissao: Number(initialData.comissao_percentual) || 0,
        comissionado_id: initialData.comissionado_id || '',
        comissao_base: initialData.comissao_base || 'LIQUIDO',
        comissao_modo: initialData.comissao_modo || 'PROPORCIONAL',
        data_entrega_prevista: initialData.data_entrega_prevista || '',
        observacoes: initialData.observacoes || '',
      });
    })();
    return () => {
      cancelado = true;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [initialData, actionId]);

  const setItem = (idx: number, patch: Partial<SalesOrderItemInput>) =>
    setFormData((prev) => ({
      ...prev,
      items: prev.items.map((it, n) => (n === idx ? { ...it, ...patch } : it)),
    }));

  const total = formData.items.reduce((a, i) => a + totalItem(i), 0);
  // FIN-11: aviso de crédito (limite e títulos vencidos) logo que o cliente é escolhido.
  const [credito, setCredito] = useState<{
    limite: number | null;
    em_aberto: number;
    vencido: number;
    excede: boolean;
  } | null>(null);
  useEffect(() => {
    if (!isOpen || !formData.clientId) {
      queueMicrotask(() => setCredito(null));
      return;
    }
    let cancelado = false;
    supabase
      .rpc('verificar_credito_cliente', { p_cliente: formData.clientId, p_valor: total })
      .then(({ data, error }) => {
        if (!cancelado) {
          setCredito(error ? null : (data as any));
        }
      });
    return () => {
      cancelado = true;
    };
  }, [isOpen, formData.clientId, total]);
  const comissaoValor = total * ((Number(formData.comissao) || 0) / 100);

  // Margem real: custo médio do estoque (ou preço de custo) x preço de venda. Itens sem custo
  // cadastrado ficam fora da conta e o aviso diz quantos são.
  const custoDe = (produtoId: string) => {
    const p = products.find((x) => String(x.id) === String(produtoId));
    return Number(p?.custo_medio) > 0
      ? Number(p.custo_medio)
      : Number(p?.preco_custo) > 0
        ? Number(p.preco_custo)
        : 0;
  };
  const itensComCusto = formData.items.filter((i) => i.produto_id && custoDe(i.produto_id) > 0);
  const itensSemCusto = formData.items.filter(
    (i) => i.produto_id && custoDe(i.produto_id) <= 0
  ).length;
  const receitaComCusto = itensComCusto.reduce((a, i) => a + totalItem(i), 0);
  const custoTotal = itensComCusto.reduce(
    (a, i) => a + custoDe(i.produto_id) * Number(i.quantidade),
    0
  );
  const margemLiquida =
    receitaComCusto - custoTotal - comissaoValor * (receitaComCusto / (total || 1));
  const margemPct = receitaComCusto > 0 ? (margemLiquida / receitaComCusto) * 100 : null;

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (formData.data_entrega_prevista && formData.data_entrega_prevista < formData.date) {
      toast.error('A entrega prevista não pode ser antes da data do pedido.');
      return;
    }
    if (!placaValida(formData.placa_veiculo)) {
      toast.error('Placa inválida. Use o formato ABC1D23 ou ABC1234, ou deixe em branco.');
      return;
    }
    setLoading(true);
    try {
      const ok = await onSubmit({
        ...formData,
        // linhas totalmente vazias (a tela abre com uma) não contam como item
        items: formData.items.filter((i) => i.produto_id || Number(i.quantidade) > 0),
      });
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
      subtitle="Cliente, itens vendidos, entrega e condições do pedido."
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
              onChange={(val: any) => setFormData({ ...formData, clientId: val, contrato_id: '' })}
              options={[
                { value: '', label: 'Selecione o cliente...' },
                ...(clients || []).map((c) => ({ value: String(c.id), label: String(c.nome) })),
              ]}
            />
            {credito && (credito.vencido > 0 || credito.excede) && (
              <span role="alert" style={{ fontSize: 12, color: 'hsl(var(--warning))' }}>
                ⚠️{' '}
                {credito.vencido > 0
                  ? `Este cliente tem ${brl(credito.vencido)} vencidos em aberto. `
                  : ''}
                {credito.excede
                  ? `Este pedido ultrapassa o limite de crédito (${brl(Number(credito.limite) || 0)}; em aberto ${brl(credito.em_aberto)}): o faturamento a prazo será recusado. `
                  : ''}
                Considere receber à vista ou regularizar antes de faturar.
              </span>
            )}
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Hash size={14} /> Número do Pedido (vazio = gera PV-0001...)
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

        <div className="tauze-input-grid grid-col-3" style={{ marginTop: '16px' }}>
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
              <Calendar size={14} /> Entrega Prevista
            </label>
            <DateInput
              className="tauze-input"
              type="date"
              value={formData.data_entrega_prevista}
              onChange={(e) => setFormData({ ...formData, data_entrega_prevista: e.target.value })}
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
                // "Entregue" só nasce da nota (VEN-03) e só sai dela: para mudar, cancela-se a nota (VEN-01).
                ...(formData.status === 'delivered'
                  ? [{ value: 'delivered', label: 'Entregue (com nota)' }]
                  : [
                      { value: 'pending', label: 'Pendente' },
                      { value: 'canceled', label: 'Cancelado' },
                    ]),
              ]}
            />
          </div>
        </div>
      </section>

      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 02</div>
          <h4 className="tauze-section-title">Itens do Pedido</h4>
        </div>

        {formData.items.map((item, idx) => (
          <div
            key={idx}
            className="tauze-input-grid"
            style={{
              gridTemplateColumns: '3fr 1fr 1fr 1fr 1.2fr auto',
              gap: '12px',
              alignItems: 'end',
              marginBottom: '12px',
            }}
          >
            <div className="tauze-field-group">
              {idx === 0 && (
                <label className="tauze-label">
                  <Package size={14} /> Produto
                </label>
              )}
              <SearchableSelect
                value={item.produto_id}
                onChange={(val: any) => {
                  const p = products.find((x) => String(x.id) === String(val));
                  setItem(idx, {
                    produto_id: val,
                    nome: p?.nome || '',
                    unidade: p?.unidade_medida || item.unidade,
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
              {idx === 0 && (
                <label className="tauze-label">Qtd {item.unidade && `(${item.unidade})`}</label>
              )}
              <CampoNumero
                casas={4}
                milharComPonto
                className="tauze-input"
                min="0"
                value={item.quantidade}
                onChange={(e) => setItem(idx, { quantidade: parseFloat(e.target.value) || 0 })}
              />
            </div>
            <div className="tauze-field-group">
              {idx === 0 && <label className="tauze-label">Preço unit. (R$)</label>}
              <CampoNumero
                casas={4}
                casasMinimas={2}
                milharComPonto
                className="tauze-input"
                min="0"
                value={item.preco_unitario}
                onChange={(e) => setItem(idx, { preco_unitario: parseFloat(e.target.value) || 0 })}
              />
            </div>
            <div className="tauze-field-group">
              {idx === 0 && <label className="tauze-label">Desconto (R$)</label>}
              <CampoMoeda
                className="tauze-input"
                min="0"
                value={item.desconto}
                onChange={(e) => setItem(idx, { desconto: parseFloat(e.target.value) || 0 })}
              />
            </div>
            <div className="tauze-field-group">
              {idx === 0 && <label className="tauze-label">Total</label>}
              <input
                className="tauze-input"
                type="text"
                readOnly
                value={brl(totalItem(item))}
                style={{ fontWeight: 800 }}
              />
            </div>
            <button
              type="button"
              title="Remover item"
              disabled={formData.items.length === 1}
              onClick={() =>
                setFormData((prev) => ({ ...prev, items: prev.items.filter((_, n) => n !== idx) }))
              }
              style={{
                height: '42px',
                border: 'none',
                background: 'transparent',
                cursor: formData.items.length === 1 ? 'not-allowed' : 'pointer',
                opacity: formData.items.length === 1 ? 0.3 : 1,
                color: 'hsl(var(--danger))',
              }}
            >
              <Trash2 size={16} />
            </button>
          </div>
        ))}

        <div
          style={{
            display: 'flex',
            justifyContent: 'space-between',
            alignItems: 'center',
            marginTop: '8px',
          }}
        >
          <button
            type="button"
            className="glass-btn secondary"
            onClick={() =>
              setFormData((prev) => ({ ...prev, items: [...prev.items, itemVazio()] }))
            }
          >
            <Plus size={16} /> Adicionar item
          </button>
          <div style={{ textAlign: 'right' }}>
            <div style={{ fontSize: '11px', fontWeight: 800, color: 'hsl(var(--text-muted))' }}>
              Valor total do pedido
            </div>
            <div style={{ fontSize: '20px', fontWeight: 900, color: 'hsl(var(--success))' }}>
              {brl(total)}
            </div>
            {margemPct !== null && (
              <div
                style={{
                  fontSize: '12px',
                  fontWeight: 700,
                  marginTop: '4px',
                  color: margemPct < 0 ? 'hsl(var(--danger))' : 'hsl(var(--text-muted))',
                }}
              >
                Custo {brl(custoTotal)} • margem {brl(margemLiquida)} ({decimal(margemPct, 1)}%)
                {comissaoValor > 0 ? ' já descontada a comissão' : ''}
                {itensSemCusto > 0
                  ? concordar(` • ${itensSemCusto} item(ns) sem custo cadastrado`)
                  : ''}
              </div>
            )}
          </div>
        </div>
      </section>

      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 03</div>
          <h4 className="tauze-section-title">Entrega, Pagamento e Comissão</h4>
        </div>
        <div className="tauze-input-grid grid-col-3">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Truck size={14} /> Transportadora
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Vazio = retirada / frota própria"
              value={formData.transportadora}
              onChange={(e) => setFormData({ ...formData, transportadora: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Hash size={14} /> Placa do Veículo
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Ex: ABC1D23"
              value={formData.placa_veiculo}
              onChange={(e) =>
                setFormData({ ...formData, placa_veiculo: e.target.value.toUpperCase() })
              }
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <FileText size={14} /> GTA (Guia de Trânsito Animal)
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Número da GTA (venda de animais)"
              value={formData.numero_gta}
              onChange={(e) => setFormData({ ...formData, numero_gta: e.target.value })}
            />
          </div>
        </div>

        <div className="tauze-input-grid grid-col-3" style={{ marginTop: '16px' }}>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <FileText size={14} /> Contrato (opcional)
            </label>
            <SearchableSelect
              value={formData.contrato_id}
              onChange={(val: any) => setFormData({ ...formData, contrato_id: val })}
              options={[
                {
                  value: '',
                  label: formData.clientId ? 'Sem contrato' : 'Escolha o cliente primeiro',
                },
                ...contratosCliente.map((c) => ({
                  value: String(c.id),
                  label: `${c.numero_contrato || String(c.id).slice(0, 8).toUpperCase()} • ${c.produto_nome || 'contrato'}${c.quantidade ? ` • ${Number(c.quantidade).toLocaleString('pt-BR')} ${c.unidade || ''}` : ''}`,
                })),
              ]}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Banknote size={14} /> Forma de Pagamento
            </label>
            <SearchableSelect
              value={formData.forma_pagamento}
              onChange={(val: any) => setFormData({ ...formData, forma_pagamento: val })}
              options={[
                { value: '', label: 'A combinar' },
                { value: 'Pix', label: 'Pix' },
                { value: 'Boleto', label: 'Boleto' },
                { value: 'Transferência', label: 'Transferência / TED' },
                { value: 'À vista', label: 'À vista' },
                { value: 'A prazo', label: 'A prazo' },
              ]}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Percent size={14} /> Comissão (%)
            </label>
            <CampoNumero
              className="tauze-input"
              min="0"
              max="100"
              value={formData.comissao}
              onChange={(e) =>
                setFormData({ ...formData, comissao: parseFloat(e.target.value) || 0 })
              }
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Comissionado (corretor)</label>
            <SearchableSelect
              value={formData.comissionado_id}
              onChange={(val: any) => setFormData({ ...formData, comissionado_id: val })}
              options={[
                { value: '', label: 'Selecione quem recebe a comissão...' },
                // quem compra não recebe comissão da própria compra
                ...(parceirosTodos || [])
                  .filter((c) => String(c.id) !== String(formData.clientId))
                  .map((c) => ({ value: String(c.id), label: String(c.nome) })),
              ]}
            />
            {comissaoValor > 0 && !formData.comissionado_id && (
              <span style={{ fontSize: 11, color: 'hsl(var(--warning))' }}>
                Sem o comissionado, o faturamento não gera a conta a pagar da comissão.
              </span>
            )}
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Valor da Comissão (R$)</label>
            <input
              className="tauze-input"
              type="text"
              readOnly
              value={brl(comissaoValor)}
              style={{ fontWeight: 800 }}
            />
          </div>
        </div>

        {comissaoValor > 0 && (
          <div className="tauze-input-grid grid-col-2" style={{ marginTop: '16px' }}>
            <div className="tauze-field-group">
              <label className="tauze-label">Comissão calculada sobre</label>
              <select
                className="tauze-input"
                value={formData.comissao_base || 'LIQUIDO'}
                onChange={(e) =>
                  setFormData({ ...formData, comissao_base: e.target.value as 'BRUTO' | 'LIQUIDO' })
                }
              >
                <option value="LIQUIDO">Valor líquido (sem o Funrural retido)</option>
                <option value="BRUTO">Valor bruto da nota</option>
              </select>
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">Vencimento da comissão</label>
              <select
                className="tauze-input"
                value={formData.comissao_modo || 'PROPORCIONAL'}
                onChange={(e) =>
                  setFormData({
                    ...formData,
                    comissao_modo: e.target.value as 'NA_EMISSAO' | 'PROPORCIONAL',
                  })
                }
              >
                <option value="PROPORCIONAL">Acompanha cada parcela recebida</option>
                <option value="NA_EMISSAO">Uma conta, no 1º vencimento</option>
              </select>
            </div>
          </div>
        )}

        <div className="tauze-input-grid grid-col-1" style={{ marginTop: '16px' }}>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <FileText size={14} /> Observações
            </label>
            <textarea
              className="tauze-input"
              placeholder="Local de embarque, condições especiais..."
              value={formData.observacoes}
              onChange={(e) => setFormData({ ...formData, observacoes: e.target.value })}
              style={{ minHeight: '60px' }}
            />
          </div>
        </div>
      </section>
    </SidePanel>
  );
};
