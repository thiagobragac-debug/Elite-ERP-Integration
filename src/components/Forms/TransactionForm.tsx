import { lerTudo } from '../../utils/supabasePaging';
import { concordar } from '../../lib/concordar';
import React, { useState, useEffect } from 'react';
import { useFormDraft } from '../../hooks/useFormDraft';
import toast from 'react-hot-toast';

import {
  DollarSign,
  Calendar,
  Building2,
  FileText,
  CreditCard,
  Target,
  Activity,
  CheckCircle2,
  Receipt,
  MapPin,
  Landmark,
} from 'lucide-react';
import { CampoMoeda, CampoNumero } from '../../components/Form/CampoNumero';
import { SidePanel } from '../Layout/SidePanel';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { getTodayStr } from '../../utils/date';
import { showValidationAlert } from '../../utils/validationAlert';
import {
  FORMAS_PAGAMENTO_TITULO,
  validarTitulo,
  traduzirErroFinanceiro,
  origemDoTitulo,
  temOrigem,
  type TituloFormData,
} from '../../pages/Finance/titulos';

import { SearchableSelect } from './SearchableSelect';
import { useCentrosCusto } from '../../pages/Finance/centrosCusto';
import { gerarPixCopiaECola, lerLinhaDigitavel } from '../../lib/boletoPix';
import { DateInput } from '../../components/Form/DateInput';

interface TransactionFormProps {
  isOpen: boolean;
  onClose: () => void;
  type: 'payable' | 'receivable';
  onSubmit: (data: TituloFormData) => void | Promise<void>;
  initialData?: any;
  actionId?: number;
}

const INITIAL_TRANSACTION_FORM = {
  description: '',
  value: '',
  dueDate: '',
  issueDate: '',
  documentNumber: '',
  category: '', // id da categoria
  costCenter: '',
  entityId: '',
  paymentMethod: 'Boleto',
  jaBaixado: false,
  contaBancariaId: '',
  dataBaixa: '',
  loteId: '',
  parcelas: 1,
  modoParcelas: 'DIVIDIR' as 'DIVIDIR' | 'REPETIR',
  condicaoDias: '',
  linhaDigitavel: '',
};

export const TransactionForm: React.FC<TransactionFormProps> = ({
  isOpen,
  onClose,
  type,
  onSubmit,
  initialData,
  actionId,
}) => {
  const { activeTenantId } = useTenant();

  const {
    formData: rascunho,
    setFormData,
    clearDraft,
  } = useFormDraft({
    // uma chave por tipo: rascunho de receita não pode abrir como despesa
    key: `transaction_form_${type}_${activeTenantId}`,
    initialState: INITIAL_TRANSACTION_FORM,
    isOpen,
    isEditMode: !!initialData,
  });
  // rascunhos antigos não têm os campos novos
  const formData = { ...INITIAL_TRANSACTION_FORM, ...rascunho };

  // Título que veio de outro módulo: valor, parceiro e lote só se mudam pela origem (o servidor também recusa).
  const travado = !!initialData && temOrigem(initialData);
  const [entities, setEntities] = useState<{ id: string; nome: string }[]>([]);
  const [categories, setCategories] = useState<
    { id: string; nome: string; tipo_financeiro?: 'RECEITA' | 'DESPESA' | null }[]
  >([]);
  const [contas, setContas] = useState<
    { id: string; banco: string; descricao: string | null; saldo_atual: number }[]
  >([]);
  const [lotes, setLotes] = useState<{ id: string; nome: string }[]>([]);
  const [loading, setLoading] = useState(false);
  const { opcoes: opcoesCentro, criar: criarCentro } = useCentrosCusto();
  const [criandoCentro, setCriandoCentro] = useState(false);

  /** FIN-18: colar a linha digitável preenche valor, vencimento e o documento (só despesa). */
  const aplicarLinhaDigitavel = (texto: string) => {
    setFormData((f) => ({ ...f, linhaDigitavel: texto }));
    const digitos = texto.replace(/\D/g, '');
    if (digitos.length < 47) {
      return;
    }
    const b = lerLinhaDigitavel(texto);
    if (!b) {
      // 47 dígitos de um boleto de 48 ainda incompleto: espera o último
      if (digitos[0] !== '8' || digitos.length >= 48) {
        toast.error('Linha digitável inválida: confira os números.');
      }
      return;
    }
    if (travado || initialData) {
      return; // na edição só grava o código; não sobrescreve valor e vencimento
    }
    setFormData((f) => ({
      ...f,
      value: b.valor !== null ? String(b.valor) : f.value,
      dueDate: b.vencimento || f.dueDate,
      documentNumber:
        f.documentNumber ||
        (digitos.length === 47 ? `Boleto ${b.codigoBarras.slice(-14, -10)}` : ''),
      paymentMethod: 'Boleto',
    }));
    toast.success(
      b.valor !== null
        ? 'Boleto lido: valor e vencimento preenchidos. Confira antes de salvar.'
        : 'Boleto lido: sem valor impresso, informe o valor.'
    );
  };

  /** FIN-18: PIX "copia e cola" do fornecedor selecionado, com o valor do lançamento. */
  const copiarPix = async () => {
    try {
      if (!formData.entityId) {
        return toast.error('Selecione o fornecedor primeiro.');
      }
      const { data: p, error } = await supabase
        .from('parceiros')
        .select('nome, chave_pix')
        .eq('id', formData.entityId)
        .maybeSingle();
      if (error) {
        throw error;
      }
      const codigo = gerarPixCopiaECola({
        chave: String(p?.chave_pix || ''),
        nome: String(p?.nome || ''),
        valor: Number(formData.value) || null,
      });
      await navigator.clipboard.writeText(codigo);
      toast.success('PIX copia e cola copiado.');
    } catch (err) {
      toast.error(err instanceof Error ? err.message : traduzirErroFinanceiro(err));
    }
  };
  const [novoCentro, setNovoCentro] = useState('');

  const isPayable = type === 'payable';

  const fetchLotes = async () => {
    if (!activeTenantId) {
      return;
    }
    const { data } = await supabase
      .from('lotes')
      .select('id, nome')
      .eq('tenant_id', activeTenantId)
      .is('deleted_at', null)
      .order('nome');
    if (data) {
      setLotes(data as any);
    }
  };

  const fetchEntities = async () => {
    let query = supabase
      .from('parceiros')
      .select('id, nome')
      .eq('tenant_id', activeTenantId)
      .order('nome');
    query = isPayable ? query.eq('is_supplier', true) : query.eq('is_customer', true);
    const { data } = await lerTudo<any>(query.order('id'));
    if (data) {
      setEntities(data as any);
    }
  };

  const fetchCategories = async () => {
    if (!activeTenantId) {
      return;
    }
    const { data } = await supabase
      .from('categorias_sistema')
      .select('id, nome, tipo_financeiro')
      .eq('tenant_id', activeTenantId)
      .eq('modulo', 'financeiro')
      .eq('is_active', true)
      .order('nome');
    if (data) {
      setCategories(data as any);
    }
  };

  /** Cria as categorias do plano de contas rural padrão (e classifica as que já existem). */
  const carregarPlanoPadrao = async () => {
    const { data, error } = await supabase.rpc('financeiro_plano_contas_padrao');
    if (error) {
      toast.error(traduzirErroFinanceiro(error));
      return;
    }
    const r = data as { criadas: number };
    toast.success(
      concordar(`Plano de contas padrão carregado (${r.criadas} categoria(s) nova(s)).`)
    );
    fetchCategories();
  };

  // despesa só vê categorias de despesa; receita, as de receita; as sem classificação aparecem nas duas
  const categoriasDoTipo = categories.filter(
    (c) => !c.tipo_financeiro || c.tipo_financeiro === (isPayable ? 'DESPESA' : 'RECEITA')
  );

  const fetchContas = async () => {
    if (!activeTenantId) {
      return;
    }
    const { data } = await supabase
      .from('contas_bancarias')
      .select('id, banco, descricao, saldo_atual')
      .eq('tenant_id', activeTenantId)
      .neq('ativa', false)
      .order('banco');
    if (data) {
      setContas(data as any);
    }
  };

  useEffect(() => {
    if (!actionId) {
      return;
    } // ignora a montagem inicial / refresh
    if (isOpen && activeTenantId) {
      queueMicrotask(() => {
        fetchEntities();
        fetchCategories();
        fetchContas();
        fetchLotes();
      });
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen, activeTenantId]);

  /** Escolheu uma categoria existente (id) ou digitou uma nova (texto): a nova é criada/reaproveitada no servidor. */
  const handleCategoriaChange = async (val: string) => {
    if (!val) {
      setFormData({ ...formData, category: '' });
      return;
    }
    if (categories.some((c) => c.id === val)) {
      setFormData({ ...formData, category: val });
      return;
    }
    try {
      const { data, error } = await supabase.rpc('fn_categoria_financeira', {
        p_tenant: activeTenantId,
        p_nome: val,
        p_cor: '#64748b',
      });
      if (error) {
        throw error;
      }
      await fetchCategories();
      setFormData({ ...formData, category: data as string });
      toast.success('Categoria criada.');
    } catch (err) {
      console.error('[TransactionForm] Erro ao criar categoria:', err);
      toast.error('Não foi possível criar a categoria.');
    }
  };

  useEffect(() => {
    if (!isOpen || !initialData) {
      return;
    }
    setFormData({
      ...INITIAL_TRANSACTION_FORM,
      description: initialData.descricao || '',
      value: initialData.valor_total?.toString() || '',
      dueDate: initialData.data_vencimento || '',
      issueDate: initialData.data_emissao || '',
      documentNumber: initialData.documento || '',
      category: initialData.categoria_id || '',
      costCenter: initialData.centro_custo || '',
      entityId: (isPayable ? initialData.fornecedor_id : initialData.cliente_id) || '',
      paymentMethod: initialData.metodo_pagamento || initialData.metodo_recebimento || 'Boleto',
      loteId: initialData.lote_id || '',
      linhaDigitavel: initialData.linha_digitavel || '',
    });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [initialData, isOpen, actionId]);

  const title = initialData
    ? isPayable
      ? 'Editar Conta a Pagar'
      : 'Editar Conta a Receber'
    : isPayable
      ? 'Nova Conta a Pagar'
      : 'Nova Conta a Receber';

  const subtitle = isPayable
    ? 'Registre uma saída de caixa para fornecedores.'
    : 'Registre uma entrada de caixa de parceiros.';
  const entityLabel = isPayable ? 'Fornecedor' : 'Cliente';

  const handleSubmit = async (e?: React.FormEvent) => {
    e?.preventDefault?.();
    const dados: TituloFormData = { ...formData };
    if (initialData?.linha_digitavel && !dados.linhaDigitavel?.trim()) {
      dados.linhaDigitavel = null;
    }
    const erros = validarTitulo(dados, type, !!initialData);
    if (erros.length > 0) {
      showValidationAlert(erros);
      return;
    }
    setLoading(true);
    try {
      await onSubmit(dados);
      clearDraft();
    } catch (err) {
      toast.error(traduzirErroFinanceiro(err));
    } finally {
      setLoading(false);
    }
  };

  const handleCriarCentro = async () => {
    try {
      const codigo = await criarCentro(novoCentro.trim());
      setFormData((f) => ({ ...f, costCenter: codigo }));
      setNovoCentro('');
      setCriandoCentro(false);
      toast.success('Centro de custo criado.');
    } catch (err) {
      toast.error(traduzirErroFinanceiro(err));
    }
  };

  const optsCentro = [{ value: '', label: 'Não informado' }, ...opcoesCentro];
  // centro de custo vindo de documentos (ex.: "Frota: Trator X") não está na lista: mostra como está
  if (formData.costCenter && !optsCentro.some((o) => o.value === formData.costCenter)) {
    optsCentro.push({ value: formData.costCenter, label: formData.costCenter });
  }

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
      title={title}
      subtitle={subtitle}
      icon={DollarSign}
      loading={loading}
      submitLabel={
        initialData ? 'Salvar Alterações' : `Registrar ${isPayable ? 'Despesa' : 'Receita'}`
      }
    >
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 01</div>
          <h4 className="tauze-section-title">Identificação do Lançamento</h4>
        </div>
        <div className="tauze-input-grid grid-col-1">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <FileText size={14} /> Descrição *
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder={
                isPayable ? 'Ex: Compra de farelo de soja' : 'Ex: Venda de 30 bois gordos'
              }
              value={formData.description}
              onChange={(e) => setFormData({ ...formData, description: e.target.value })}
              maxLength={200}
            />
          </div>
        </div>
        <div className="tauze-input-grid grid-col-3" style={{ marginTop: '16px' }}>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <DollarSign size={14} /> Valor (R$) *
            </label>
            <CampoMoeda
              className="tauze-input"
              placeholder="0,00"
              value={formData.value}
              disabled={travado}
              title={
                travado
                  ? `Título de ${origemDoTitulo(initialData)}: altere o valor pela origem`
                  : undefined
              }
              onChange={(e) => setFormData({ ...formData, value: e.target.value })}
            />
            {travado && (
              <span style={{ fontSize: 11, color: 'hsl(var(--text-muted))' }}>
                Título de {origemDoTitulo(initialData)}: o valor, o{' '}
                {isPayable ? 'fornecedor' : 'cliente'} e o lote mudam pela origem.
              </span>
            )}
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Calendar size={14} /> Data do documento
            </label>
            <DateInput
              className="tauze-input"
              type="date"
              value={formData.issueDate}
              onChange={(e) => setFormData({ ...formData, issueDate: e.target.value })}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Calendar size={14} /> Vencimento *
            </label>
            <DateInput
              className="tauze-input"
              type="date"
              value={formData.dueDate}
              onChange={(e) => setFormData({ ...formData, dueDate: e.target.value })}
            />
          </div>
        </div>

        {isPayable && (
          <div className="tauze-input-grid grid-col-1" style={{ marginTop: '16px' }}>
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Receipt size={14} /> Linha digitável do boleto (opcional
                {initialData ? '' : ': cole para preencher'})
              </label>
              <input
                className="tauze-input"
                type="text"
                inputMode="numeric"
                placeholder="00000.00000 00000.000000 00000.000000 0 00000000000000"
                value={formData.linhaDigitavel || ''}
                onChange={(e) => aplicarLinhaDigitavel(e.target.value)}
                maxLength={70}
              />
            </div>
          </div>
        )}

        <div className="tauze-input-grid grid-col-1" style={{ marginTop: '16px' }}>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Receipt size={14} /> Nº do documento (NF-e, contrato, CPR, boleto)
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Ex: NF 123456"
              value={formData.documentNumber}
              onChange={(e) => setFormData({ ...formData, documentNumber: e.target.value })}
              maxLength={120}
            />
          </div>
        </div>
      </section>

      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 02</div>
          <h4 className="tauze-section-title">Classificação e Origem</h4>
        </div>
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Building2 size={14} /> {entityLabel}
            </label>
            <SearchableSelect
              value={formData.entityId}
              disabled={travado}
              onChange={(val: any) => setFormData({ ...formData, entityId: val })}
              options={[
                { value: '', label: `Selecionar ${entityLabel.toLowerCase()}...` },
                ...entities.map((e) => ({ value: String(e.id), label: String(e.nome) })),
              ]}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Target size={14} /> Categoria (plano de contas)
            </label>
            <SearchableSelect
              value={formData.category}
              onChange={handleCategoriaChange}
              options={[
                { value: '', label: 'Selecionar...' },
                ...categoriasDoTipo.map((cat) => ({
                  value: String(cat.id),
                  label: String(cat.nome),
                })),
              ]}
              creatable={true}
            />
            {(categories.filter((c) => c.tipo_financeiro).length < 10 ||
              !categories.some((c) => /tarifa/i.test(String(c.nome || ''))) ||
              !categories.some((c) => /rendimento/i.test(String(c.nome || '')))) && (
              <button
                type="button"
                className="glass-btn secondary"
                style={{ marginTop: 6, fontSize: 11 }}
                onClick={carregarPlanoPadrao}
              >
                Carregar plano de contas rural padrão
              </button>
            )}
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <MapPin size={14} /> Centro de custo (destino do gasto)
            </label>
            <SearchableSelect
              value={formData.costCenter}
              onChange={(val: any) => setFormData({ ...formData, costCenter: val })}
              options={optsCentro}
            />
            {criandoCentro ? (
              <div style={{ display: 'flex', gap: 8, marginTop: 8 }}>
                <input
                  className="tauze-input"
                  style={{ flex: 1 }}
                  placeholder="Nome do novo centro (ex.: Fazenda Santa Clara > Cria)"
                  value={novoCentro}
                  onChange={(e) => setNovoCentro(e.target.value)}
                />
                <button type="button" className="glass-btn secondary" onClick={handleCriarCentro}>
                  Criar
                </button>
              </div>
            ) : (
              <button
                type="button"
                className="glass-btn secondary"
                style={{ marginTop: 8 }}
                onClick={() => setCriandoCentro(true)}
              >
                + CRIAR CENTRO DE CUSTO
              </button>
            )}
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <CreditCard size={14} /> Forma de {isPayable ? 'pagamento' : 'recebimento'}
            </label>
            <SearchableSelect
              value={formData.paymentMethod}
              onChange={(val: any) => setFormData({ ...formData, paymentMethod: val })}
              options={FORMAS_PAGAMENTO_TITULO.map((f) => ({ value: f, label: f }))}
            />
            {isPayable && formData.paymentMethod === 'PIX' && (
              <button
                type="button"
                className="glass-btn secondary"
                style={{ marginTop: 8 }}
                onClick={copiarPix}
              >
                Copiar PIX do fornecedor
              </button>
            )}
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <MapPin size={14} /> Lote (opcional — custo e resultado por lote)
            </label>
            <SearchableSelect
              value={formData.loteId}
              disabled={travado}
              onChange={(val: any) => setFormData({ ...formData, loteId: val })}
              options={[
                { value: '', label: 'Sem lote (despesa geral)' },
                ...lotes.map((l) => ({ value: l.id, label: l.nome })),
              ]}
            />
          </div>

          {!initialData && (
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Calendar size={14} /> Parcelas
              </label>
              <div style={{ display: 'flex', gap: 8 }}>
                <CampoNumero
                  casas={0}
                  className="tauze-input"
                  min={1}
                  max={120}
                  style={{ width: 90 }}
                  value={formData.parcelas}
                  onChange={(e) =>
                    setFormData({ ...formData, parcelas: Math.max(1, Number(e.target.value) || 1) })
                  }
                />
                {Number(formData.parcelas) > 1 && (
                  <div style={{ flex: 1 }}>
                    <SearchableSelect
                      value={formData.modoParcelas}
                      onChange={(val: any) => setFormData({ ...formData, modoParcelas: val })}
                      options={[
                        { value: 'DIVIDIR', label: 'Dividir o valor total' },
                        { value: 'REPETIR', label: 'Repetir o valor todo mês' },
                      ]}
                    />
                  </div>
                )}
              </div>
              <input
                className="tauze-input"
                aria-label="Condição em dias"
                placeholder="Ou em dias: 0/30/60 (0 = entrada)"
                value={formData.condicaoDias || ''}
                onChange={(e) => setFormData({ ...formData, condicaoDias: e.target.value })}
              />
              {Number(formData.parcelas) > 1 && !formData.condicaoDias && (
                <span style={{ fontSize: 11, color: 'hsl(var(--text-muted))' }}>
                  {formData.modoParcelas === 'DIVIDIR'
                    ? 'Uma parcela por mês a partir do vencimento informado; os centavos que sobram vão na última.'
                    : 'Ex.: arrendamento ou salário — o mesmo valor, todo mês, a partir do vencimento informado.'}
                </span>
              )}
            </div>
          )}
        </div>
      </section>

      {!initialData && (
        <section className="tauze-form-section">
          <div className="tauze-section-header">
            <div className="tauze-section-badge">PASSO 03</div>
            <h4 className="tauze-section-title">Situação</h4>
          </div>
          <div className="tauze-input-grid grid-col-1">
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Activity size={14} /> Este lançamento já foi {isPayable ? 'pago' : 'recebido'}?
              </label>
              <div className="tauze-form-radio-group">
                <div
                  className={`tauze-form-radio-item ${!formData.jaBaixado ? 'active' : ''}`}
                  onClick={() => setFormData({ ...formData, jaBaixado: false })}
                >
                  <Calendar size={16} />
                  <span>{isPayable ? 'A pagar' : 'A receber'}</span>
                </div>
                <div
                  className={`tauze-form-radio-item ${formData.jaBaixado ? 'active' : ''}`}
                  onClick={() =>
                    setFormData({
                      ...formData,
                      jaBaixado: true,
                      dataBaixa: formData.dataBaixa || getTodayStr(),
                    })
                  }
                >
                  <CheckCircle2 size={16} />
                  <span>{isPayable ? 'Já foi pago' : 'Já foi recebido'}</span>
                </div>
              </div>
            </div>
          </div>
          {formData.jaBaixado && (
            <div className="tauze-input-grid grid-col-2" style={{ marginTop: '16px' }}>
              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Landmark size={14} /> Conta bancária / caixa *
                </label>
                <SearchableSelect
                  value={formData.contaBancariaId}
                  onChange={(val: any) => setFormData({ ...formData, contaBancariaId: val })}
                  options={[
                    {
                      value: '',
                      label: contas.length
                        ? 'Selecionar conta...'
                        : 'Cadastre uma conta em Contas Bancárias',
                    },
                    ...contas.map((c) => ({
                      value: c.id,
                      label: `${c.descricao || c.banco} — ${Number(c.saldo_atual || 0).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}`,
                    })),
                  ]}
                />
              </div>
              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Calendar size={14} /> Data em que foi {isPayable ? 'pago' : 'recebido'} *
                </label>
                <DateInput
                  className="tauze-input"
                  type="date"
                  value={formData.dataBaixa}
                  onChange={(e) => setFormData({ ...formData, dataBaixa: e.target.value })}
                />
              </div>
            </div>
          )}
        </section>
      )}
    </SidePanel>
  );
};
