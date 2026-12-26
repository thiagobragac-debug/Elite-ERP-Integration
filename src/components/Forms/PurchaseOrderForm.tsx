import { lerTudo } from '../../utils/supabasePaging';
import { quantos } from '../../lib/concordar';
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
  ClipboardList,
  TrendingDown,
} from 'lucide-react';
import { SidePanel } from '../Layout/SidePanel';
import { InsumoEntryTable } from './InsumoEntryTable';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { SearchableSelect } from './SearchableSelect';
import { DateInput } from '../../components/Form/DateInput';
import { normalizarPropostas, brl } from '../../pages/Purchasing/utils/cotacao';
import { hojeBrasilia } from '../../utils/date';
import { exigeJustificativaSemCotacao } from '../../pages/Purchasing/utils/devolucao';
import { CampoMoeda } from '../Form/CampoNumero';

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
      order_number: initialData?.order_number || '',
      supplier_id: initialData?.supplier_id || '',
      date: initialData?.date || todayLocalISO(),
      delivery_date: initialData?.delivery_date || '',
      freight_type: initialData?.freight_type || 'CIF',
      freight_value: initialData?.freight_value || '',
      discount: initialData?.discount || '',
      total_value: initialData?.total_value || '0',
      description: initialData?.description || '', // Old notes
      payment_method: initialData?.payment_method || 'Boleto',
    },
    isOpen,
    isEditMode: !!initialData,
    itensForaDoRascunho: true,
  });

  const fetchSuppliers = async () => {
    const { data } = await lerTudo<any>(
      supabase
        .from('parceiros')
        .select('id, nome')
        .eq('tenant_id', activeTenantId)
        .eq('is_supplier', true)
        .eq('status', 'ATIVO')
        .order('nome')
        .order('id')
    );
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
    // O depósito escolhido na solicitação acompanha o item até o recebimento.
    const idSolicitacao = doGrupo.find((m) => m.solicitacao_id)?.solicitacao_id;
    const { data: solicitacao } = idSolicitacao
      ? await supabase
          .from('solicitacoes_compra')
          .select('itens')
          .eq('id', idSolicitacao)
          .maybeSingle()
      : { data: null };
    const itensPedidos: any[] = Array.isArray(solicitacao?.itens) ? solicitacao.itens : [];
    const depositoDe = (m: any): string => {
      const naPosicao = itensPedidos[Number(m.solicitacao_item_idx ?? -1)];
      const item =
        naPosicao?.produto_id === m.produto_id
          ? naPosicao
          : itensPedidos.find((i) => i.produto_id === m.produto_id);
      return item?.deposito_id || '';
    };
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
          deposito_id: depositoDe(m),
          total: quantidade * prop.preco,
          match_status: 'manual',
          tipo: m.produtos?.tipo,
          is_storable: m.produtos?.is_storable,
        };
      })
    );
    if (doGrupo.length > 1) {
      toast.success(
        `${quantos(doGrupo.length, 'item', 'itens')} do grupo com este fornecedor. Os demais vencedores geram outro pedido.`
      );
    }
  };

  useEffect(() => {
    if (activeTenantId) {
      queueMicrotask(() => {
        fetchSuppliers();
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
      queueMicrotask(() => setItems([]));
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
        payment_method: initialData.forma_pagamento || 'Boleto',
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
            gridTemplateColumns: '1.4fr 0.8fr 0.9fr 1fr',
            gap: '16px',
            marginBottom: '16px',
          }}
        >
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Building2 size={14} /> Empresa (filtra os depósitos dos itens)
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
                  <CampoMoeda
                    className="tauze-input"
                    placeholder="0.00"
                    value={formData.freight_value}
                    onChange={(e) => setFormData({ ...formData, freight_value: e.target.value })}
                  />
                </div>

                <div>
                  <label className="tauze-label" style={{ fontSize: '11px' }}>
                    <TrendingDown size={12} /> Desconto Global (R$)
                  </label>
                  <CampoMoeda
                    className="tauze-input"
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
                Total do pedido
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
          <h4 className="tauze-section-title">Pagamento e Observações</h4>
        </div>
        <div className="tauze-input-grid" style={{ gridTemplateColumns: '1fr 2fr' }}>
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
            <small style={{ color: 'hsl(var(--text-muted))' }}>
              Condição e parcelas são informadas na nota de entrada, que gera a conta a pagar.
            </small>
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <FileText size={14} /> Observações e Instruções de Entrega
            </label>
            <textarea
              className="tauze-input tauze-textarea"
              placeholder="Ex: entregar no Barracão 3, descarga até as 16h."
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
