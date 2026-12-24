import { quantia } from '../../utils/format';
import { lerTudo } from '../../utils/supabasePaging';
import React, { useState, useEffect, useMemo } from 'react';
import { useFormDraft } from '../../hooks/useFormDraft';

import {
  BarChart2,
  Package,
  Plus,
  Trash2,
  DollarSign,
  Truck,
  Calendar,
  CreditCard,
  Hash,
  Trophy,
  ClipboardList,
} from 'lucide-react';
import toast from 'react-hot-toast';
import { SidePanel } from '../Layout/SidePanel';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { SearchableSelect } from './SearchableSelect';
import { motion } from 'framer-motion';
import { DateInput } from '../../components/Form/DateInput';
import { CampoNumero } from '../Form/CampoNumero';

interface QuotationFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
  initialData?: any;
  actionId?: number;
}

export const QuotationForm: React.FC<QuotationFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialData,
  actionId,
}) => {
  const { activeFarm, activeTenantId } = useTenant();
  const { formData, setFormData, clearDraft } = useFormDraft({
    key: `quotation_form_${activeTenantId}`,
    initialState: {
      request_id: '',
      item_id: '',
      quantity: '',
      unit: 'Unidades',
      suppliers: [
        {
          supplier_id: '',
          price: '',
          freight: '',
          delivery_days: '',
          payment_terms: '',
          validity: '',
        },
      ],
    },
    isOpen,
    isEditMode: !!initialData,
  });

  const [products, setProducts] = useState<any[]>([]);
  const [suppliersList, setSuppliersList] = useState<any[]>([]);
  const [requests, setRequests] = useState<any[]>([]);
  // Embalagens do produto escolhido (saco, caixa...): a cotação pode ser por embalagem.
  const [embalagens, setEmbalagens] = useState<any[]>([]);
  const [loading, setLoading] = useState(false);
  // COM-03: solicitação com vários itens = um mapa por item, no mesmo grupo. Cada fornecedor dá o preço por item.
  const [grupoItens, setGrupoItens] = useState<
    {
      idx: number;
      produto_id: string;
      nome: string;
      quantidade: number;
      unidade: string;
      selected: boolean;
    }[]
  >([]);
  const emGrupo = grupoItens.length > 0;
  const itensDoGrupo = grupoItens.filter((g) => g.selected);

  useEffect(() => {
    // Edição: carrega o mapa gravado sempre que o painel abre. Antes dependia de `actionId`,
    // que nenhuma tela envia, e o painel abria em branco.
    if (!isOpen) {
      return;
    }

    if (initialData) {
      setFormData({
        request_id: initialData.request_id || '',
        item_id: initialData.produto_id || '',
        quantity: initialData.quantidade?.toString() || '',
        unit: initialData.unidade || 'Unidades',
        suppliers: initialData.dados_fornecedores || [
          {
            supplier_id: '',
            price: '',
            freight: '',
            delivery_days: '',
            payment_terms: '',
            validity: '',
          },
        ],
      });
    }
  }, [initialData, isOpen, actionId]);

  const fetchData = async () => {
    if (!activeFarm) {
      return;
    }
    // Só produtos ativos e compráveis: o mesmo critério do pedido e da nota.
    const { data: pData } = await lerTudo<any>(
      supabase
        .from('produtos')
        .select('id, nome, unidade_medida')
        .eq('tenant_id', activeFarm.tenantId)
        .eq('is_active', true)
        .eq('is_purchasable', true)
        .is('deleted_at', null)
        .order('nome')
        .order('id')
    );
    const { data: sData } = await lerTudo<any>(
      supabase
        .from('parceiros')
        .select('id, nome, status')
        .eq('tenant_id', activeFarm.tenantId)
        .eq('is_supplier', true)
        .order('nome')
        .order('id')
    );
    // Só solicitação já aprovada na triagem pode virar cotação (o servidor também confere).
    const { data: rData } = await supabase
      .from('solicitacoes_compra')
      .select('id, titulo, itens, status')
      .eq('tenant_id', activeFarm.tenantId)
      .eq('status', 'approved')
      .order('created_at', { ascending: false })
      .limit(100);
    if (pData) {
      setProducts(pData);
    }
    if (sData) {
      // Fornecedor inativo ou bloqueado não recebe cotação nova; em edição, os que já estão no
      // mapa continuam listados para a proposta não ficar sem nome.
      const jaNoMapa = new Set(
        (initialData?.dados_fornecedores || []).map((s: any) => String(s?.supplier_id))
      );
      setSuppliersList(sData.filter((s) => s.status === 'ATIVO' || jaNoMapa.has(String(s.id))));
    }
    setRequests(rData || []);
  };

  useEffect(() => {
    if (isOpen && activeFarm) {
      queueMicrotask(fetchData);
    }
  }, [isOpen, activeFarm]);

  // Ao escolher o produto, a unidade passa a ser a do cadastro (e as embalagens viram opções).
  useEffect(() => {
    if (!formData.item_id || !activeFarm) {
      queueMicrotask(() => setEmbalagens([]));
      return;
    }
    let ativo = true;
    supabase
      .from('produto_embalagens')
      .select('id, descricao, fator')
      .eq('tenant_id', activeFarm.tenantId)
      .eq('produto_id', formData.item_id)
      .then(({ data }) => ativo && setEmbalagens(data || []));
    return () => {
      ativo = false;
    };
  }, [formData.item_id, activeFarm]);

  const produtoEscolhido = products.find((pr) => String(pr.id) === String(formData.item_id));
  const unidadeBase = produtoEscolhido?.unidade_medida || 'UN';
  const opcoesUnidade = [
    { value: unidadeBase, label: `${unidadeBase} (unidade do cadastro)` },
    ...embalagens.map((e) => ({
      value: String(e.descricao),
      label: `${e.descricao} (${Number(e.fator)} ${unidadeBase})`,
    })),
  ];

  const addSupplier = () => {
    setFormData({
      ...formData,
      suppliers: [
        ...formData.suppliers,
        {
          supplier_id: '',
          price: '',
          freight: '',
          delivery_days: '',
          payment_terms: '',
          validity: '',
        },
      ],
    });
  };

  const removeSupplier = (index: number) => {
    setFormData({
      ...formData,
      suppliers: formData.suppliers.filter((_, i) => i !== index),
    });
  };

  const updateSupplier = (index: number, field: string, value: string) => {
    const newSuppliers = [...formData.suppliers];
    newSuppliers[index] = { ...newSuppliers[index], [field]: value };
    setFormData({ ...formData, suppliers: newSuppliers });
  };

  const updateSupplierPrice = (index: number, itemIdx: number, value: string) => {
    const lista: any[] = [...formData.suppliers];
    lista[index] = {
      ...lista[index],
      prices: { ...(lista[index].prices || {}), [itemIdx]: value },
    };
    setFormData({ ...formData, suppliers: lista });
  };

  const quantityNum = Number(formData.quantity) || 0;

  const calculateTCO = (sup: any) => {
    const freight = Number(sup.freight) || 0;
    if (emGrupo) {
      const itens = itensDoGrupo.map((g) => Number(sup.prices?.[g.idx]) || 0);
      if (itens.length === 0 || itens.some((p) => p === 0)) {
        return null;
      }
      return itensDoGrupo.reduce((s, g, i) => s + itens[i] * g.quantidade, 0) + freight;
    }
    const price = Number(sup.price) || 0;
    if (price === 0) {
      return null;
    }
    return price * quantityNum + freight;
  };

  // Algoritmo em tempo real para encontrar o menor Custo Total
  const bestSupplierIndex = useMemo(() => {
    if (quantityNum <= 0 && !emGrupo) {
      return -1;
    }
    let minTCO = Infinity;
    let bestIdx = -1;
    formData.suppliers.forEach((sup, idx) => {
      if (sup.supplier_id && (sup.price || emGrupo)) {
        const tco = calculateTCO(sup);
        if (tco !== null && tco < minTCO) {
          minTCO = tco;
          bestIdx = idx;
        }
      }
    });
    return bestIdx;
  }, [formData.suppliers, quantityNum, grupoItens]);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();

    if (emGrupo) {
      if (itensDoGrupo.length === 0) {
        toast.error('Marque pelo menos um item da solicitação.');
        return;
      }
      const props: any[] = formData.suppliers;
      if (props.some((s) => !s.supplier_id)) {
        toast.error('Selecione o fornecedor de todas as propostas ou remova a linha em branco.');
        return;
      }
      if (new Set(props.map((s) => s.supplier_id)).size !== props.length) {
        toast.error('O mesmo fornecedor aparece em mais de uma proposta.');
        return;
      }
      if (props.length < 2) {
        toast.error('Um mapa de cotação compara propostas: informe pelo menos 2 fornecedores.');
        return;
      }
      if (props.some((s) => itensDoGrupo.some((g) => !(Number(s.prices?.[g.idx]) > 0)))) {
        toast.error('Informe o preço de cada item em todas as propostas.');
        return;
      }
      if (props.some((s) => s.delivery_days === '' || Number(s.delivery_days) < 0)) {
        toast.error('Informe o prazo de entrega (zero ou mais dias) em todas as propostas.');
        return;
      }
      setLoading(true);
      try {
        // frete do fornecedor vai inteiro no mapa do primeiro item e zero nos demais
        const mapas = itensDoGrupo.map((g, pos) => ({
          item_id: g.produto_id,
          quantity: String(g.quantidade),
          unit: g.unidade,
          solicitacao_item_idx: g.idx,
          suppliers: props.map((s) => ({
            supplier_id: s.supplier_id,
            price: s.prices[g.idx],
            freight: pos === 0 ? s.freight : '0',
            delivery_days: s.delivery_days,
            payment_terms: s.payment_terms,
            validity: s.validity,
          })),
        }));
        await onSubmit({ ...formData, mapas });
        clearDraft();
        setGrupoItens([]);
      } catch (error) {
        console.error('Error submitting quotation group:', error);
      } finally {
        setLoading(false);
      }
      return;
    }
    // O botão do painel não dispara a validação nativa (`required`): confere aqui.
    if (!formData.item_id) {
      toast.error('Selecione o item que será cotado.');
      return;
    }
    if (!(Number(formData.quantity) > 0)) {
      toast.error('Informe a quantidade (maior que zero).');
      return;
    }
    const propostas = formData.suppliers;
    if (propostas.some((s) => !s.supplier_id)) {
      toast.error('Selecione o fornecedor de todas as propostas ou remova a linha em branco.');
      return;
    }
    const ids = propostas.map((s) => s.supplier_id);
    if (new Set(ids).size !== ids.length) {
      toast.error('O mesmo fornecedor aparece em mais de uma proposta.');
      return;
    }
    if (propostas.some((s) => !(Number(s.price) > 0))) {
      toast.error('Todas as propostas precisam de preço unitário maior que zero.');
      return;
    }
    if (propostas.some((s) => s.delivery_days === '' || Number(s.delivery_days) < 0)) {
      toast.error('Informe o prazo de entrega (zero ou mais dias) em todas as propostas.');
      return;
    }
    if (propostas.some((s) => Number(s.freight || 0) < 0)) {
      toast.error('O frete não pode ser negativo.');
      return;
    }
    if (propostas.length < 2) {
      toast.error('Um mapa de cotação compara propostas: informe pelo menos 2 fornecedores.');
      return;
    }

    setLoading(true);
    try {
      // A página grava, avisa e fecha o painel. O rascunho só é descartado se gravou.
      await onSubmit(formData);
      clearDraft();
    } catch (error) {
      console.error('Error submitting quotation:', error);
    } finally {
      setLoading(false);
    }
  };

  return (
    <SidePanel
      size="large"
      isOpen={isOpen}
      onClose={onClose}
      onCancel={() => {
        clearDraft();
        onClose();
      }}
      onSubmit={handleSubmit}
      title={initialData ? 'Editar Mapa de Cotação' : 'Novo Mapa de Cotação'}
      subtitle="Equalização financeira: Compare TCO (Custo Total) e prazos para tomada de decisão."
      icon={BarChart2}
      loading={loading}
      submitLabel={initialData ? 'Salvar Alterações' : 'Concluir Equalização'}
    >
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 01</div>
          <h4 className="tauze-section-title">Identificação do Item e Demanda</h4>
        </div>

        <div className="tauze-input-grid grid-col-1" style={{ marginBottom: '16px' }}>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <ClipboardList size={14} /> Preencher a partir de uma Solicitação de Compra aprovada
            </label>
            <SearchableSelect
              value={formData.request_id}
              onChange={(val: any) => {
                // Solicitação com um item: preenche o item. Com vários: todos entram na cotação (grupo).
                const sol = requests.find((r) => String(r.id) === String(val));
                const lista: any[] = Array.isArray(sol?.itens) ? sol.itens : [];
                const comProduto = lista
                  .map((it, idx) => ({ it, idx }))
                  .filter(({ it }) => it?.produto_id);
                if (comProduto.length >= 2) {
                  setGrupoItens(
                    comProduto.map(({ it, idx }) => ({
                      idx,
                      produto_id: String(it.produto_id),
                      nome: String(
                        it.nome ||
                          products.find((p) => String(p.id) === String(it.produto_id))?.nome ||
                          'Item'
                      ),
                      quantidade: Number(it.quantidade) || 0,
                      unidade: it.unidade || 'UN',
                      selected: true,
                    }))
                  );
                  setFormData({ ...formData, request_id: val, item_id: '', quantity: '' });
                  return;
                }
                setGrupoItens([]);
                const item = lista[0] || null;
                setFormData({
                  ...formData,
                  request_id: val,
                  ...(item?.produto_id
                    ? {
                        item_id: String(item.produto_id),
                        quantity: String(item.quantidade || ''),
                        unit: item.unidade || formData.unit,
                      }
                    : {}),
                });
              }}
              options={[
                { value: '', label: 'Cotação avulsa (sem solicitação)' },
                ...requests.map((r) => ({
                  value: String(r.id),
                  label: String(r.titulo),
                })),
              ]}
            />
          </div>
        </div>

        {emGrupo && (
          <div className="tauze-field-group" style={{ marginBottom: 12 }}>
            <label className="tauze-label">
              <Package size={14} /> Itens da solicitação (todos entram na cotação)
            </label>
            {grupoItens.map((g) => (
              <label
                key={g.idx}
                style={{ display: 'flex', gap: 8, alignItems: 'center', fontSize: 13 }}
              >
                <input
                  type="checkbox"
                  checked={g.selected}
                  onChange={(e) =>
                    setGrupoItens(
                      grupoItens.map((x) =>
                        x.idx === g.idx ? { ...x, selected: e.target.checked } : x
                      )
                    )
                  }
                />
                {g.nome} — {quantia(g.quantidade)} {g.unidade}
              </label>
            ))}
          </div>
        )}
        <div
          className="tauze-input-grid grid-col-2"
          style={emGrupo ? { display: 'none' } : undefined}
        >
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Package size={14} /> Item para Cotação
            </label>
            <SearchableSelect
              value={formData.item_id}
              onChange={(val: any) => {
                const pr = products.find((x) => String(x.id) === String(val));
                setFormData({
                  ...formData,
                  item_id: val,
                  unit: pr?.unidade_medida || formData.unit,
                });
              }}
              options={[
                { value: '', label: 'Selecione o produto...' },
                ...(products || []).map((p) => ({ value: String(p.id), label: String(p.nome) })),
              ]}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Hash size={14} /> Quantidade (Base de Cálculo) & Unidade
            </label>
            <div style={{ display: 'flex', gap: '8px' }}>
              <CampoNumero
                casas={4}
                milharComPonto
                className="tauze-input"
                placeholder="Ex: 100"
                style={{ flex: 1, border: quantityNum > 0 ? '1px solid hsl(var(--brand))' : '' }}
                value={formData.quantity}
                onChange={(e) => setFormData({ ...formData, quantity: e.target.value })}
                required
              />
              <div style={{ flex: 1 }}>
                <SearchableSelect
                  value={formData.unit}
                  onChange={(val: any) => setFormData({ ...formData, unit: val })}
                  options={opcoesUnidade}
                />
              </div>
            </div>
          </div>
        </div>
      </section>

      <section className="tauze-form-section">
        <div
          className="tauze-section-header"
          style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}
        >
          <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
            <div className="tauze-section-badge">PASSO 02</div>
            <h4 className="tauze-section-title">Comparativo de Fornecedores (TCO)</h4>
          </div>
          <button
            type="button"
            className="glass-btn primary"
            onClick={addSupplier}
            style={{ fontSize: '11px', height: '32px' }}
          >
            <Plus size={14} /> Novo fornecedor
          </button>
        </div>

        <div className="tauze-input-grid grid-col-1">
          <div
            className="suppliers-list"
            style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}
          >
            {formData.suppliers.map((sup, idx) => {
              const tco = calculateTCO(sup);
              const isWinner = idx === bestSupplierIndex && tco !== null;

              return (
                <motion.div
                  initial={{ opacity: 0, y: 10 }}
                  animate={{ opacity: 1, y: 0 }}
                  key={idx}
                  style={{
                    position: 'relative',
                    display: 'flex',
                    flexDirection: 'column',
                    gap: '12px',
                    padding: '20px',
                    background: isWinner ? 'hsl(142 71% 45% / 0.05)' : 'hsl(var(--bg-card))',
                    borderRadius: '16px',
                    border: isWinner ? '2px solid #10b981' : '1px solid hsl(var(--border))',
                    boxShadow: isWinner ? '0 8px 32px rgba(16, 185, 129, 0.15)' : 'none',
                    transition: 'all 0.3s',
                  }}
                >
                  {isWinner && (
                    <div
                      style={{
                        position: 'absolute',
                        top: '-12px',
                        left: '20px',
                        background: '#10b981',
                        color: '#fff',
                        padding: '4px 12px',
                        borderRadius: '20px',
                        fontSize: '10px',
                        fontWeight: 900,
                        display: 'flex',
                        alignItems: 'center',
                        gap: '4px',
                        letterSpacing: '0.05em',
                      }}
                    >
                      <Trophy size={12} />
                      Menor custo TCO
                    </div>
                  )}

                  {/* Top Row: Supplier & Remove btn */}
                  <div style={{ display: 'flex', gap: '12px', alignItems: 'flex-end' }}>
                    <div style={{ flex: 1 }}>
                      <label className="tauze-label" style={{ fontSize: '10px' }}>
                        Fornecedor
                      </label>
                      <SearchableSelect
                        value={sup.supplier_id}
                        onChange={(val: any) => updateSupplier(idx, 'supplier_id', val)}
                        options={[
                          { value: '', label: 'Selecione o Fornecedor...' },
                          ...(suppliersList || []).map((s) => ({
                            value: String(s.id),
                            label: String(s.nome),
                          })),
                        ]}
                      />
                    </div>
                    {formData.suppliers.length > 1 && (
                      <button
                        type="button"
                        onClick={() => removeSupplier(idx)}
                        aria-label={`Remover fornecedor ${idx + 1} da cotação`}
                        title="Remover este fornecedor"
                        style={{
                          height: '42px',
                          width: '42px',
                          display: 'flex',
                          alignItems: 'center',
                          justifyContent: 'center',
                          background: 'hsl(var(--destructive)/0.1)',
                          color: 'hsl(var(--destructive))',
                          border: 'none',
                          borderRadius: '12px',
                          cursor: 'pointer',
                        }}
                      >
                        <Trash2 size={16} />
                      </button>
                    )}
                  </div>

                  {/* Middle Row: Price, Freight, Delivery */}
                  <div
                    style={{ display: 'grid', gridTemplateColumns: 'repeat(3, 1fr)', gap: '12px' }}
                  >
                    <div>
                      <label className="tauze-label" style={{ fontSize: '10px' }}>
                        <DollarSign size={12} />{' '}
                        {emGrupo ? 'Preço unitário por item' : 'Preço Unitário'}
                      </label>
                      {emGrupo ? (
                        itensDoGrupo.map((g) => (
                          <CampoNumero
                            casas={4}
                            casasMinimas={2}
                            milharComPonto
                            key={g.idx}
                            className="tauze-input"
                            aria-label={`Preço de ${g.nome}`}
                            placeholder={`${g.nome} (R$)`}
                            style={{ marginBottom: 4 }}
                            value={(sup as any).prices?.[g.idx] ?? ''}
                            onChange={(e) => updateSupplierPrice(idx, g.idx, e.target.value)}
                          />
                        ))
                      ) : (
                        <CampoNumero
                          casas={4}
                          casasMinimas={2}
                          milharComPonto
                          className="tauze-input"
                          placeholder="R$ 0,00"
                          value={sup.price}
                          onChange={(e) => updateSupplier(idx, 'price', e.target.value)}
                          required
                        />
                      )}
                    </div>
                    <div>
                      <label className="tauze-label" style={{ fontSize: '10px' }}>
                        <Truck size={12} /> Custo Frete Total
                      </label>
                      <CampoNumero
                        className="tauze-input"
                        placeholder="R$ 0,00 (0 se CIF)"
                        value={sup.freight}
                        onChange={(e) => updateSupplier(idx, 'freight', e.target.value)}
                      />
                    </div>
                    <div>
                      <label className="tauze-label" style={{ fontSize: '10px' }}>
                        <Calendar size={12} /> Prazo Entrega (Dias)
                      </label>
                      <CampoNumero
                        casas={0}
                        className="tauze-input"
                        placeholder="0"
                        value={sup.delivery_days}
                        onChange={(e) => updateSupplier(idx, 'delivery_days', e.target.value)}
                        required
                      />
                    </div>
                  </div>

                  {/* Bottom Row: Payment, Validity and Auto TCO */}
                  <div
                    style={{
                      display: 'grid',
                      gridTemplateColumns: '1.5fr 1fr 1.5fr',
                      gap: '12px',
                      alignItems: 'center',
                      borderTop: '1px dashed hsl(var(--border))',
                      paddingTop: '12px',
                      marginTop: '4px',
                    }}
                  >
                    <div>
                      <label className="tauze-label" style={{ fontSize: '10px' }}>
                        <CreditCard size={12} /> Condição de Pagamento
                      </label>
                      <SearchableSelect
                        value={sup.payment_terms}
                        onChange={(val: any) => updateSupplier(idx, 'payment_terms', val)}
                        options={[
                          { value: '', label: 'Selecione...' },
                          { value: 'À Vista', label: 'À Vista' },
                          { value: '15 Dias', label: '15 Dias' },
                          { value: '30 Dias', label: '30 Dias' },
                          { value: '30/60/90', label: '30/60/90' },
                        ]}
                      />
                    </div>
                    <div>
                      <label className="tauze-label" style={{ fontSize: '10px' }}>
                        Validade (Proposta)
                      </label>
                      <DateInput
                        className="tauze-input"
                        type="date"
                        value={sup.validity}
                        onChange={(e) => updateSupplier(idx, 'validity', e.target.value)}
                      />
                    </div>
                    <div
                      style={{
                        display: 'flex',
                        flexDirection: 'column',
                        alignItems: 'flex-end',
                        justifyContent: 'center',
                      }}
                    >
                      <span
                        style={{
                          fontSize: '10px',
                          fontWeight: 800,
                          color: 'hsl(var(--text-muted))',
                        }}
                      >
                        CUSTO TOTAL (TCO)
                      </span>
                      <span
                        style={{
                          fontSize: '18px',
                          fontWeight: 900,
                          color: isWinner ? '#10b981' : 'hsl(var(--text-main))',
                        }}
                      >
                        {tco !== null
                          ? `R$ ${tco.toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`
                          : 'R$ 0,00'}
                      </span>
                    </div>
                  </div>
                </motion.div>
              );
            })}
          </div>
        </div>
      </section>
    </SidePanel>
  );
};
