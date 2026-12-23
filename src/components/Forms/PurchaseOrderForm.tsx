import toast from 'react-hot-toast';
import React, { useState, useEffect, useMemo } from 'react';
import { useFormDraft } from '../../hooks/useFormDraft';

import {
  Hash,
  Calendar,
  Building2,
  FileText,
  Truck,
  CreditCard,
  ShoppingCart,
  Banknote,
  Wallet,
  ClipboardList,
  MapPin,
  TrendingDown,
  Settings,
} from 'lucide-react';
import { SidePanel } from '../Layout/SidePanel';
import { InsumoEntryTable } from './InsumoEntryTable';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { SearchableSelect } from './SearchableSelect';
import { DateInput } from '../../components/Form/DateInput';
import { normalizarPropostas, brl } from '../../pages/Purchasing/utils/cotacao';
import { hojeBrasilia, hojeMaisDiasBrasilia } from '../../utils/date';
import { exigeJustificativaSemCotacao } from '../../pages/Purchasing/utils/devolucao';

const todayLocalISO = () => hojeBrasilia();

interface PurchaseOrderFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
  initialData?: any;
  loading?: boolean;
  actionId?: number;
  /** abre o formulário já preenchido com o fornecedor vencedor desta cotação */
  prefillCotacaoId?: string | null;
}

export const PurchaseOrderForm: React.FC<PurchaseOrderFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialData,
  actionId,
  prefillCotacaoId,
}) => {
  const { activeTenantId, activeCompany, companies } = useTenant();
  const [cotacoes, setCotacoes] = useState<any[]>([]);
  const [loading, setLoading] = useState(false);
  const [suppliers, setSuppliers] = useState<any[]>([]);
  const [bankAccounts, setBankAccounts] = useState<any[]>([]);
  const [installmentsList, setInstallmentsList] = useState<any[]>([]);
  const [items, setItems] = useState<any[]>(initialData?.itens || []);
  // EST-04: limite da empresa para comprar sem cotação (0 = desligado)
  const [limiteSemCotacao, setLimiteSemCotacao] = useState(0);
  const [justificativa, setJustificativa] = useState('');
  useEffect(() => {
    if (!isOpen || !activeTenantId) {
      return;
    }
    queueMicrotask(() => setJustificativa(initialData?.justificativa_sem_cotacao || ''));
    supabase
      .from('tenants')
      .select('settings')
      .eq('id', activeTenantId)
      .maybeSingle()
      .then(({ data }) =>
        setLimiteSemCotacao(Number((data?.settings as any)?.compras_sem_cotacao_ate) || 0)
      );
  }, [isOpen, activeTenantId, initialData]);

  const { formData, setFormData, clearDraft } = useFormDraft({
    key: `purchase_order_form_${activeTenantId}`,
    initialState: {
      quotation_id: initialData?.quotation_id || '',
      company_id: initialData?.company_id || activeCompany?.id || '',
      nature_of_operation: initialData?.nature_of_operation || 'Compra para Industrialização',
      order_number: initialData?.order_number || '',
      supplier_id: initialData?.supplier_id || '',
      date: initialData?.date || todayLocalISO(),
      delivery_date: initialData?.delivery_date || '',
      freight_type: initialData?.freight_type || 'CIF',
      freight_value: initialData?.freight_value || '',
      discount: initialData?.discount || '',
      total_value: initialData?.total_value || '0',
      delivery_instructions: initialData?.delivery_instructions || '',
      description: initialData?.description || '', // Old notes
      payment_condition: initialData?.payment_condition || 'vista',
      payment_method: initialData?.payment_method || 'Boleto',
      installments: initialData?.installments || 1,
      bank_account_id: initialData?.bank_account_id || '',
      generate_financial: initialData ? initialData.generate_financial : false,
    },
    isOpen,
    isEditMode: !!initialData,
    itensForaDoRascunho: true,
  });

  const fetchSuppliers = async () => {
    const { data } = await supabase
      .from('parceiros')
      .select('id, nome')
      .eq('tenant_id', activeTenantId)
      .eq('is_supplier', true)
      .eq('status', 'ATIVO')
      .order('nome');
    if (data) {
      setSuppliers(data);
    }
  };

  // Cotações encerradas (fornecedor contratado) que ainda não viraram pedido.
  const fetchCotacoes = async () => {
    const { data: mapas } = await supabase
      .from('mapas_cotacao')
      // '*' traz embalagem_id quando a coluna existir, sem quebrar antes da migration
      .select('*, produtos(nome, unidade_medida, tipo, is_storable)')
      .eq('tenant_id', activeTenantId)
      .eq('status', 'closed')
      .order('created_at', { ascending: false })
      .limit(200);
    const { data: usados } = await supabase
      .from('pedidos_compra')
      .select('cotacao_id, solicitacao_id, itens, status')
      .eq('tenant_id', activeTenantId)
      .not('status', 'in', '(cancelled,rejected)');
    const jaGerados = new Set((usados || []).map((u: any) => u.cotacao_id).filter(Boolean));
    // COM-03: pedido de um grupo leva só o cotacao_id de um mapa; os outros itens do mesmo grupo
    // são reconhecidos pelo produto dentro de um pedido da mesma solicitação.
    const produtosPorSolicitacao = new Map<string, Set<string>>();
    (usados || []).forEach((u: any) => {
      if (!u.solicitacao_id || !Array.isArray(u.itens)) {
        return;
      }
      const s = produtosPorSolicitacao.get(u.solicitacao_id) || new Set<string>();
      u.itens.forEach((it: any) => it?.produto_id && s.add(String(it.produto_id)));
      produtosPorSolicitacao.set(u.solicitacao_id, s);
    });
    setCotacoes(
      (mapas || []).filter(
        (m: any) =>
          !jaGerados.has(m.id) &&
          !(
            m.grupo_id &&
            m.solicitacao_id &&
            produtosPorSolicitacao.get(m.solicitacao_id)?.has(String(m.produto_id))
          )
      )
    );
  };

  const aplicarCotacao = async (id: string, lista: any[] = cotacoes) => {
    const mapa = lista.find((m) => m.id === id);
    if (!mapa) {
      return;
    }
    const vencedor = normalizarPropostas(mapa).find((pr) => pr.vencedor);
    if (!vencedor) {
      toast.error('Esta cotação não tem fornecedor contratado.');
      return;
    }
    // COM-03: cotação de grupo traz todos os itens do grupo em que este fornecedor venceu.
    const doGrupo = mapa.grupo_id
      ? lista.filter(
          (m) =>
            m.grupo_id === mapa.grupo_id &&
            normalizarPropostas(m).find((pr) => pr.vencedor)?.supplier_id === vencedor.supplier_id
        )
      : [mapa];
    const frete = doGrupo.reduce(
      (s, m) => s + (normalizarPropostas(m).find((pr) => pr.vencedor)?.frete || 0),
      0
    );
    const prazo = Math.max(0, Number(vencedor.prazo) || 0);
    const entrega = new Date(Date.now() - new Date().getTimezoneOffset() * 60000 + prazo * 86400000)
      .toISOString()
      .split('T')[0];
    setFormData((prev) => ({
      ...prev,
      quotation_id: id,
      supplier_id: vencedor.supplier_id,
      freight_type: frete > 0 ? 'FOB' : prev.freight_type,
      freight_value: frete > 0 ? String(frete) : '',
      delivery_date: prev.delivery_date || entrega,
      // LIVE-25: insumo de estoque (ração, sal, medicamento) é consumo da atividade, não industrialização.
      // Só sugere; o comprador troca se for outro caso.
      nature_of_operation:
        prev.nature_of_operation === 'Compra para Industrialização' &&
        doGrupo.length > 0 &&
        doGrupo.every((m) => m.produtos?.is_storable)
          ? 'Compra para Uso e Consumo'
          : prev.nature_of_operation,
    }));
    // Cotação feita por embalagem (ex.: "Saco 25 kg"): o item do pedido mantém a embalagem e o
    // fator, para o estoque entrar na unidade base na hora do recebimento.
    const { data: embs } = await supabase
      .from('produto_embalagens')
      .select('id, produto_id, descricao, fator')
      .eq('tenant_id', activeTenantId)
      .in(
        'produto_id',
        doGrupo.map((m) => m.produto_id)
      );
    setItems(
      doGrupo.map((m) => {
        const prop = normalizarPropostas(m).find((pr) => pr.vencedor)!;
        const quantidade = Number(m.quantidade) || 0;
        const emb = (embs || []).find(
          (e: any) =>
            String(e.produto_id) === String(m.produto_id) &&
            (m.embalagem_id
              ? String(e.id) === String(m.embalagem_id)
              : String(e.descricao) === String(m.unidade))
        );
        return {
          id: Math.random().toString(36).slice(2, 11),
          embalagem_id: emb?.id,
          embalagem_fator: emb ? Number(emb.fator) : undefined,
          embalagem_nome: emb?.descricao,
          produto_id: m.produto_id,
          nome: m.produtos?.nome || '',
          quantidade,
          unidade: emb
            ? m.produtos?.unidade_medida || 'UN'
            : m.unidade || m.produtos?.unidade_medida || 'UN',
          preco_unitario: prop.preco,
          despesa_adicional: 0,
          desconto: 0,
          deposito_id: '',
          total: quantidade * prop.preco,
          match_status: 'manual',
          tipo: m.produtos?.tipo,
          is_storable: m.produtos?.is_storable,
        };
      })
    );
    if (doGrupo.length > 1) {
      toast.success(
        `${doGrupo.length} itens do grupo com este fornecedor. Os demais vencedores geram outro pedido.`
      );
    }
  };

  const fetchBankAccounts = async () => {
    const { data } = await supabase
      .from('contas_bancarias')
      .select('id, banco, descricao')
      .eq('tenant_id', activeTenantId)
      .order('banco');
    if (data) {
      setBankAccounts(data);
    }
  };

  useEffect(() => {
    if (activeTenantId) {
      queueMicrotask(() => {
        fetchSuppliers();
        fetchBankAccounts();
        fetchCotacoes();
      });
    }
  }, [activeTenantId]);

  // Veio de "Gerar pedido" na tela de cotações: preenche com o fornecedor contratado.
  useEffect(() => {
    if (isOpen && prefillCotacaoId && !initialData && cotacoes.length > 0) {
      if (formData.quotation_id !== prefillCotacaoId) {
        queueMicrotask(() => aplicarCotacao(prefillCotacaoId));
      }
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen, prefillCotacaoId, cotacoes]);

  // Reseta todo o estado ao fechar o painel (evita dados do último lançamento persistirem)
  useEffect(() => {
    if (!isOpen && !initialData) {
      queueMicrotask(() => {
        setItems([]);
        setInstallmentsList([]);
      });
    }
  }, [isOpen]);

  // Edição: carrega o pedido gravado. `initialData` é a linha de `pedidos_compra` (colunas em
  // português); sem isto o painel abria em branco e salvar exigia redigitar tudo.
  useEffect(() => {
    if (!isOpen || !initialData) {
      return;
    }
    queueMicrotask(() => {
      setFormData((prev) => ({
        ...prev,
        quotation_id: '',
        company_id: activeCompany?.id || '',
        order_number: initialData.numero_pedido || '',
        supplier_id: initialData.fornecedor_id || '',
        date: initialData.data_pedido || todayLocalISO(),
        delivery_date: initialData.previsao_entrega || '',
        freight_type: initialData.frete_tipo || 'CIF',
        freight_value: initialData.frete_valor != null ? String(initialData.frete_valor) : '',
        discount: initialData.desconto != null ? String(initialData.desconto) : '',
        description: initialData.observacoes || '',
        payment_condition: 'vista',
        payment_method: initialData.forma_pagamento || 'Boleto',
        installments: 1,
        generate_financial: false,
      }));
      setItems(Array.isArray(initialData.itens) ? initialData.itens : []);
    });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen, initialData]);

  // Cálculos Financeiros
  const subtotal = useMemo(() => {
    return items.reduce((acc, item) => acc + (Number(item.total) || 0), 0);
  }, [items]);

  const freightValue = parseFloat(formData.freight_value) || 0;
  const discountValue = parseFloat(formData.discount) || 0;

  // Pedido antigo (gravado antes de os itens serem guardados) abre sem itens: mantém o total
  // registrado até o usuário relançar os itens, em vez de zerar e travar a edição.
  const totalRegistrado =
    initialData && items.length === 0 ? Number(initialData.valor_total) || 0 : 0;

  const totalLiquido = useMemo(() => {
    if (totalRegistrado > 0) {
      return totalRegistrado;
    }
    const total = subtotal + freightValue - discountValue;
    return total > 0 ? total : 0;
  }, [subtotal, freightValue, discountValue, totalRegistrado]);

  useEffect(() => {
    setFormData((prev) => ({ ...prev, total_value: totalLiquido.toString() }));
  }, [totalLiquido]);

  const precisaJustificar = exigeJustificativaSemCotacao(
    limiteSemCotacao,
    totalLiquido,
    formData.quotation_id || initialData?.cotacao_id
  );

  const generateInstallments = () => {
    const count = formData.installments;
    const valuePerInstallment = parseFloat((totalLiquido / count).toFixed(2));
    const newList = [];

    for (let i = 1; i <= count; i++) {
      const date = new Date();
      date.setDate(date.getDate() + 30 * i);
      newList.push({
        id: i,
        dueDate: hojeMaisDiasBrasilia(30 * i),
        value:
          i === count
            ? parseFloat((totalLiquido - valuePerInstallment * (count - 1)).toFixed(2))
            : valuePerInstallment,
      });
    }
    setInstallmentsList(newList);
  };

  // Handle installment generation
  useEffect(() => {
    if (formData.payment_condition === 'prazo' && totalLiquido > 0) {
      queueMicrotask(generateInstallments);
    } else {
      queueMicrotask(() => setInstallmentsList([]));
    }
  }, [formData.payment_condition, formData.installments, totalLiquido]);

  const updateInstallment = (id: number, field: string, value: any) => {
    setInstallmentsList((prev) =>
      prev.map((inst) => (inst.id === id ? { ...inst, [field]: value } : inst))
    );
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    // O botão do painel não dispara a validação nativa (`required`): confere aqui.
    // Pedido novo sem número: o servidor numera (EST-04). Na edição o número é obrigatório.
    if (initialData && !String(formData.order_number || '').trim()) {
      toast.error('Informe o número do pedido.');
      return;
    }
    if (!formData.supplier_id) {
      toast.error('Selecione o fornecedor do pedido.');
      return;
    }
    if (!formData.date) {
      toast.error('Informe a data de emissão do pedido.');
      return;
    }
    if (!formData.delivery_date) {
      toast.error('Informe a previsão de entrega.');
      return;
    }
    if (formData.delivery_date < formData.date) {
      toast.error('A previsão de entrega não pode ser anterior à data de emissão.');
      return;
    }
    if (freightValue < 0 || discountValue < 0) {
      toast.error('Frete e desconto não podem ser negativos.');
      return;
    }
    const itensValidos = items.filter(
      (item) => item.produto_id && Number(item.quantidade || 0) > 0
    );
    if (itensValidos.length < items.length) {
      toast.error('Há linhas sem produto ou sem quantidade. Preencha ou remova antes de salvar.');
      return;
    }
    if (totalLiquido <= 0) {
      toast.error('O total do pedido deve ser maior que zero.');
      return;
    }
    if (precisaJustificar && justificativa.trim().length < 15) {
      toast.error('Compra sem cotação acima do limite: justifique com ao menos 15 caracteres.');
      return;
    }
    setLoading(true);
    try {
      await onSubmit({
        ...formData,
        justificativa_sem_cotacao: precisaJustificar ? justificativa.trim() : '',
        itens: itensValidos,
        installmentsList,
        total_value: totalLiquido,
        solicitation_id:
          cotacoes.find((m) => m.id === formData.quotation_id)?.solicitacao_id || null,
      });
      clearDraft();
      onClose();
    } catch (error) {
      console.error('Error submitting order:', error);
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
      title={initialData ? 'Editar Pedido de Compra' : 'Novo Pedido de Compra'}
      subtitle="Formalize o pedido com o parceiro após a cotação."
      icon={ShoppingCart}
      loading={loading}
      submitLabel={initialData ? 'Salvar Alterações' : 'Gerar Pedido'}
      size="xxlarge"
    >
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 01</div>
          <h4 className="tauze-section-title">Identificação do Pedido</h4>
        </div>

        <div
          className="tauze-input-grid"
          style={{
            gridTemplateColumns: '1.4fr 0.9fr 0.8fr 0.9fr 1fr',
            gap: '16px',
            marginBottom: '16px',
          }}
        >
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Building2 size={14} /> Empresa / Unidade Compradora
            </label>
            <SearchableSelect
              value={formData.company_id}
              onChange={(val: any) => setFormData({ ...formData, company_id: val })}
              options={[
                { value: '', label: 'Selecione a empresa...' },
                ...(companies || []).map((c) => ({ value: String(c.id), label: String(c.name) })),
              ]}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Settings size={14} /> Natureza da Operação
            </label>
            <SearchableSelect
              value={formData.nature_of_operation}
              onChange={(val: any) => setFormData({ ...formData, nature_of_operation: val })}
              options={[
                { value: 'Compra para Industrialização', label: 'Compra para Industrialização' },
                { value: 'Compra para Uso e Consumo', label: 'Compra para Uso e Consumo' },
                { value: 'Compra para Comercialização', label: 'Compra para Comercialização' },
                { value: 'Compra para Ativo Imobilizado', label: 'Compra para Ativo Imobilizado' },
                { value: 'Devolução de Venda', label: 'Devolução de Venda' },
              ]}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Calendar size={14} /> Data de Emissão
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
              <Truck size={14} /> Previsão de Entrega
            </label>
            <DateInput
              className="tauze-input"
              type="date"
              value={formData.delivery_date}
              onChange={(e) => setFormData({ ...formData, delivery_date: e.target.value })}
              required
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Hash size={14} /> Número do Pedido (OC)
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Automático se vazio"
              value={formData.order_number}
              onChange={(e) => setFormData({ ...formData, order_number: e.target.value })}
              required={!!initialData}
            />
          </div>
        </div>

        <div className="tauze-input-grid grid-col-3" style={{ marginBottom: '16px' }}>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Building2 size={14} /> Parceiro
            </label>
            <SearchableSelect
              value={formData.supplier_id}
              onChange={(val: any) => setFormData({ ...formData, supplier_id: val })}
              options={[
                { value: '', label: 'Selecione o parceiro...' },
                ...(suppliers || []).map((s) => ({ value: String(s.id), label: String(s.nome) })),
              ]}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Truck size={14} /> Tipo de Frete
            </label>
            <SearchableSelect
              value={formData.freight_type}
              onChange={(val: any) => setFormData({ ...formData, freight_type: val })}
              options={[
                { value: 'CIF', label: 'CIF (Por conta do Fornecedor)' },
                { value: 'FOB', label: 'FOB (Por conta do Comprador)' },
              ]}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <ClipboardList size={14} /> Origem (Cotação)
            </label>
            <SearchableSelect
              value={formData.quotation_id}
              onChange={(val: any) => {
                if (val) {
                  aplicarCotacao(String(val));
                } else {
                  setFormData({ ...formData, quotation_id: '' });
                }
              }}
              options={[
                { value: '', label: 'Criação manual (sem cotação)' },
                ...cotacoes.map((m) => {
                  const venc = normalizarPropostas(
                    m,
                    Object.fromEntries(suppliers.map((sp) => [sp.id, sp.nome]))
                  ).find((pr) => pr.vencedor);
                  return {
                    value: String(m.id),
                    label: `${m.produtos?.nome || 'Item'} · ${venc?.nome || 'fornecedor'} · ${brl(venc?.custoTotal || 0)}`,
                  };
                }),
              ]}
            />
          </div>
        </div>
      </section>

      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 02</div>
          <h4 className="tauze-section-title">Itens e Fechamento Financeiro</h4>
        </div>

        <div className="tauze-input-grid grid-col-1">
          <InsumoEntryTable items={items} onChange={setItems} companyId={formData.company_id} />
        </div>

        {precisaJustificar && (
          <label className="tauze-label" style={{ marginTop: 16, display: 'block' }}>
            Justificativa da compra sem cotação (obrigatória acima de {brl(limiteSemCotacao)})
            <textarea
              className="tauze-input"
              rows={2}
              value={justificativa}
              onChange={(e) => setJustificativa(e.target.value)}
            />
          </label>
        )}

        {/* MEGA RESUMO FINANCEIRO */}
        <div
          style={{
            marginTop: '24px',
            background: 'hsl(var(--bg-main)/0.5)',
            border: '1px solid hsl(var(--border))',
            borderRadius: '16px',
            padding: '24px',
          }}
        >
          <div
            style={{
              display: 'grid',
              gridTemplateColumns: '1fr 1fr 1fr 1.5fr',
              gap: '24px',
              alignItems: 'flex-start',
            }}
          >
            {/* Inputs de Ajuste */}
            <div
              style={{
                display: 'flex',
                flexDirection: 'column',
                gap: '16px',
                gridColumn: 'span 3',
              }}
            >
              <div style={{ display: 'grid', gridTemplateColumns: 'repeat(3, 1fr)', gap: '16px' }}>
                <div
                  style={{
                    padding: '12px',
                    background: 'hsl(var(--bg-card))',
                    borderRadius: '12px',
                    border: '1px solid hsl(var(--border))',
                  }}
                >
                  <span
                    style={{
                      fontSize: '11px',
                      color: 'hsl(var(--text-muted))',
                      fontWeight: 800,
                      textTransform: 'uppercase',
                      display: 'flex',
                      alignItems: 'center',
                      gap: '4px',
                    }}
                  >
                    <ShoppingCart size={12} /> Subtotal dos Itens
                  </span>
                  <div
                    style={{
                      fontSize: '16px',
                      fontWeight: 700,
                      marginTop: '8px',
                      color: 'hsl(var(--text-main))',
                    }}
                  >
                    {subtotal.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}
                  </div>
                </div>

                <div>
                  <label className="tauze-label" style={{ fontSize: '11px' }}>
                    <Truck size={12} /> Valor do Frete (R$)
                  </label>
                  <input
                    className="tauze-input"
                    type="number"
                    step="0.01"
                    placeholder="0.00"
                    value={formData.freight_value}
                    onChange={(e) => setFormData({ ...formData, freight_value: e.target.value })}
                  />
                </div>

                <div>
                  <label className="tauze-label" style={{ fontSize: '11px' }}>
                    <TrendingDown size={12} /> Desconto Global (R$)
                  </label>
                  <input
                    className="tauze-input"
                    type="number"
                    step="0.01"
                    placeholder="0.00"
                    value={formData.discount}
                    onChange={(e) => setFormData({ ...formData, discount: e.target.value })}
                  />
                </div>
              </div>
            </div>

            {/* TOTAL LÍQUIDO */}
            <div
              style={{
                display: 'flex',
                flexDirection: 'column',
                alignItems: 'flex-end',
                justifyContent: 'center',
                background: 'hsl(var(--brand)/0.1)',
                padding: '24px',
                borderRadius: '12px',
                border: '2px dashed hsl(var(--brand)/0.3)',
              }}
            >
              <span
                style={{
                  fontSize: '12px',
                  fontWeight: 800,
                  color: 'hsl(var(--brand))',
                  letterSpacing: '0.05em',
                }}
              >
                TOTAL DO PEDIDO
              </span>
              <span
                style={{
                  fontSize: '28px',
                  fontWeight: 900,
                  color: 'hsl(var(--text-main))',
                  marginTop: '4px',
                }}
              >
                {totalLiquido.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}
              </span>
            </div>
          </div>
        </div>
      </section>

      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 03</div>
          <h4 className="tauze-section-title">Faturamento e Contas a Pagar</h4>
        </div>
        <div
          className="tauze-input-grid"
          style={{
            gridTemplateColumns:
              formData.payment_condition === 'prazo'
                ? '1.5fr 1.5fr 1fr 2fr 1.2fr'
                : '1fr 1fr 1.5fr 1.2fr',
          }}
        >
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Banknote size={14} /> Condição Comercial
            </label>
            <SearchableSelect
              value={formData.payment_condition}
              onChange={(val: any) => setFormData({ ...formData, payment_condition: val })}
              options={[
                { value: 'vista', label: 'À Vista' },
                { value: 'prazo', label: 'Parcelado / A Prazo' },
              ]}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <CreditCard size={14} /> Meio de Pagamento
            </label>
            <SearchableSelect
              value={formData.payment_method}
              onChange={(val: any) => setFormData({ ...formData, payment_method: val })}
              options={[
                { value: 'Boleto', label: 'Boleto' },
                { value: 'Pix', label: 'Pix' },
                { value: 'Transferência', label: 'Transferência / TED' },
                { value: 'Cartão de Crédito', label: 'Cartão de Crédito' },
                { value: 'Dinheiro', label: 'Dinheiro' },
              ]}
            />
          </div>

          {formData.payment_condition === 'prazo' && (
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Hash size={14} /> N° de Parcelas
              </label>
              <input
                className="tauze-input"
                type="number"
                min="1"
                max="48"
                value={formData.installments}
                onChange={(e) =>
                  setFormData({ ...formData, installments: parseInt(e.target.value) || 1 })
                }
                required
              />
            </div>
          )}

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Wallet size={14} /> Conta Bancária / Caixa de Origem
            </label>
            <SearchableSelect
              value={formData.bank_account_id}
              onChange={(val: any) => setFormData({ ...formData, bank_account_id: val })}
              options={[
                { value: '', label: 'Selecione a conta...' },
                ...(bankAccounts || []).map((account) => ({
                  value: String(account.id),
                  label: String(account.descricao || account.banco),
                })),
              ]}
            />
          </div>

          <div className="tauze-field-group" style={{ justifyContent: 'flex-end' }}>
            <label
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: '8px',
                background: 'hsl(var(--brand)/0.05)',
                padding: '0 16px',
                height: '48px',
                borderRadius: '14px',
                border: '1px dashed hsl(var(--brand)/0.3)',
                cursor: 'pointer',
                transition: 'all 0.2s',
              }}
            >
              <input
                type="checkbox"
                checked={formData.generate_financial}
                onChange={(e) => setFormData({ ...formData, generate_financial: e.target.checked })}
                style={{
                  width: '18px',
                  height: '18px',
                  cursor: 'pointer',
                  accentColor: 'hsl(var(--brand))',
                  flexShrink: 0,
                }}
              />
              <span
                style={{
                  fontWeight: '700',
                  color: 'hsl(var(--brand))',
                  fontSize: '11px',
                  lineHeight: 1.2,
                }}
              >
                Gerar Financeiro
              </span>
            </label>
          </div>
        </div>

        {formData.payment_condition === 'prazo' && installmentsList.length > 0 && (
          <div className="tauze-input-grid grid-col-1" style={{ marginTop: '16px' }}>
            <div className="tauze-field-group" style={{ padding: '8px 0' }}>
              <div
                style={{
                  fontSize: '11px',
                  fontWeight: '800',
                  color: 'hsl(var(--text-muted))',
                  marginBottom: '12px',
                  textTransform: 'uppercase',
                }}
              >
                Cronograma de Pagamento
              </div>
              <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr 1fr', gap: '12px' }}>
                {installmentsList.map((inst, index) => (
                  <div
                    key={inst.id}
                    style={{
                      display: 'flex',
                      alignItems: 'center',
                      gap: '8px',
                      background: 'hsl(var(--bg-card))',
                      padding: '8px',
                      borderRadius: '8px',
                      border: '1px solid hsl(var(--border))',
                    }}
                  >
                    <span
                      style={{
                        fontSize: '11px',
                        fontWeight: '800',
                        color: 'hsl(var(--brand))',
                        width: '30px',
                      }}
                    >
                      {index + 1}ª
                    </span>
                    <DateInput
                      type="date"
                      className="tauze-input"
                      style={{ height: '32px', padding: '0 8px', fontSize: '12px', flex: 1 }}
                      value={inst.dueDate}
                      onChange={(e) => updateInstallment(inst.id, 'dueDate', e.target.value)}
                    />
                    <div style={{ position: 'relative', flex: 1 }}>
                      <span
                        style={{
                          position: 'absolute',
                          left: '8px',
                          top: '50%',
                          transform: 'translateY(-50%)',
                          fontSize: '10px',
                          fontWeight: '800',
                          color: 'hsl(var(--text-muted))',
                        }}
                      >
                        R$
                      </span>
                      <input
                        type="number"
                        className="tauze-input"
                        style={{
                          height: '32px',
                          padding: '0 8px 0 24px',
                          fontSize: '12px',
                          width: '100%',
                        }}
                        value={inst.value}
                        onChange={(e) =>
                          updateInstallment(inst.id, 'value', parseFloat(e.target.value) || 0)
                        }
                      />
                    </div>
                  </div>
                ))}
              </div>
              <div
                style={{
                  marginTop: '16px',
                  textAlign: 'right',
                  fontSize: '11px',
                  fontWeight: '700',
                  color:
                    installmentsList.reduce((acc, i) => acc + i.value, 0).toFixed(2) ===
                    totalLiquido.toFixed(2)
                      ? 'green'
                      : 'red',
                }}
              >
                Soma das Parcelas:{' '}
                {installmentsList
                  .reduce((acc, i) => acc + i.value, 0)
                  .toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}
                {installmentsList.reduce((acc, i) => acc + i.value, 0).toFixed(2) !==
                  totalLiquido.toFixed(2) && (
                  <span style={{ display: 'block', fontSize: '10px', marginTop: '4px' }}>
                    (Divergente do total do pedido)
                  </span>
                )}
              </div>
            </div>
          </div>
        )}
      </section>

      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <h4 className="tauze-section-title" style={{ fontSize: '13px' }}>
            Observações e Instruções
          </h4>
        </div>
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <MapPin size={14} /> Instruções e Local de Entrega
            </label>
            <textarea
              className="tauze-input tauze-textarea"
              placeholder="Ex: Entregar na Fazenda Santa Cruz, Barracão 3. Horário de descarga até as 16h."
              value={formData.delivery_instructions}
              onChange={(e) => setFormData({ ...formData, delivery_instructions: e.target.value })}
              style={{ minHeight: '60px' }}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <FileText size={14} /> Observações Adicionais
            </label>
            <textarea
              className="tauze-input tauze-textarea"
              placeholder="Anotações gerais..."
              value={formData.description}
              onChange={(e) => setFormData({ ...formData, description: e.target.value })}
              style={{ minHeight: '60px' }}
            />
          </div>
        </div>
      </section>
    </SidePanel>
  );
};
