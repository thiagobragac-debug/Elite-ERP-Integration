import { lerTudo } from '../../utils/supabasePaging';
import { showValidationAlert } from '../../utils/validationAlert';
import React, { useState, useEffect } from 'react';
import { useFormDraft } from '../../hooks/useFormDraft';

import {
  ArrowRightLeft,
  Package,
  Calendar,
  Building2,
  Users,
  ArrowDownLeft,
  ArrowUpRight,
  Hash,
  DollarSign,
  AlertTriangle,
  FileText,
  Tractor,
  Map,
} from 'lucide-react';
import { SidePanel } from '../Layout/SidePanel';
import { SearchableSelect } from './SearchableSelect';
import { LeitorCodigoBarras } from './LeitorCodigoBarras';
import { acharPorCodigo } from '../../lib/leitorCodigo';
import { AsyncSearchableSelect } from './AsyncSearchableSelect';
import { supabase } from '../../lib/supabase';
import { remessaTerceirosFaltando, sugestaoRemessaTerceiros } from '../../lib/estoqueConsultas';
import { DateInput } from '../../components/Form/DateInput';
import { ConsumptionCart } from './ConsumptionCart';
import {
  ContaPagarCampos,
  contaPagarInicial,
  faltaNaContaPagar,
  type DadosContaPagar,
} from './ContaPagarCampos';
import { usePermissions } from '../../hooks/usePermissions';
import { entradaGeraConta } from '../../lib/movimentacaoEstoque';
import { useTenant } from '../../contexts/TenantContext';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import toast from 'react-hot-toast';
import {
  MOTIVOS_POR_TIPO,
  motivoExigeJustificativa,
  motivoPadraoDoTipo,
} from '../../lib/estoqueDeposito';
import { hojeBrasilia, dataBrasilia } from '../../utils/date';
import { CampoNumero } from '../Form/CampoNumero';
import { limparTermo } from '../Navigation/buscaGlobal';

interface MovementFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
  defaultType?: 'in' | 'out' | 'transfer';
  initialData?: any;
  actionId?: number;
}

// Data local (YYYY-MM-DD) calculada fora do render para manter a pureza
const todayLocalISO = () => hojeBrasilia();

export const MovementForm: React.FC<MovementFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  defaultType = 'in',
  initialData,
  actionId,
}) => {
  const { activeFarm, activeTenantId } = useTenant();
  const { applyFarmFilter, applyTenantFilter } = useFarmFilter();

  // Base Transaction Data
  const { formData, setFormData, clearDraft } = useFormDraft({
    key: `movement_form_${activeTenantId}`,
    initialState: {
      destino_deposito_id: '',
      tipo: defaultType as 'in' | 'out' | 'transfer' | 'adjust',
      data_movimentacao: todayLocalISO(),
      origem_destino: '', // Text for In/Transfer
      motivo: motivoPadraoDoTipo(defaultType),
      observacao: '',
      centro_custo: '', // Select for Out
      responsavel: '',
      deposito_origem_id: '', // Used only for transfers now
      receituario_agronomico: '', // For agrochemicals
      numero_nfe: '',
      chave_nfe: '',
      despesas_acessorias: '',
      sub_centro_custo: '',
      maquina_id: '',
      pasto_id: '',
      apropriar_custo: false,
      apropriar_tipo: 'animal' as 'animal' | 'lote',
      animal_id: '',
      lote_pecuario_id: '',
    },
    isOpen,
    isEditMode: !!initialData,
    itensForaDoRascunho: true,
  });

  // Cart of Items
  const [items, setItems] = useState<any[]>([]);

  const [products, setProducts] = useState<any[]>([]);
  const [warehouses, setWarehouses] = useState<any[]>([]);
  // EST-29: depósitos de terceiros (dono por id) para exigir a remessa e sugerir o texto.
  const [terceiros, setTerceiros] = useState<Record<string, string>>({});
  const [animais, setAnimais] = useState<any[]>([]);
  const [lotes, setLotes] = useState<any[]>([]);
  const [maquinas, setMaquinas] = useState<any[]>([]);
  const [pastos, setPastos] = useState<any[]>([]);
  const [loading, setLoading] = useState(false);
  // EST-06: a compra sem nota já nasce com a conta a pagar ligada (quem não lança no Financeiro não vê).
  const { can } = usePermissions();
  const podeGerarConta = !initialData && entradaGeraConta(formData) && can('financeiro', 'write');
  const [gerarConta, setGerarConta] = useState(false);
  const [conta, setConta] = useState<DadosContaPagar>(() => contaPagarInicial());

  useEffect(() => {
    if (!isOpen) {
      return;
    }

    if (initialData) {
      setFormData((prev) => ({
        ...prev,
        destino_deposito_id: initialData.destino_deposito_id || '',
        tipo: initialData.tipo || defaultType,
        data_movimentacao: initialData.data_movimentacao
          ? dataBrasilia(new Date(initialData.data_movimentacao))
          : todayLocalISO(),
        origem_destino: initialData.origem_destino || '',
        responsavel: initialData.responsavel || '',
        deposito_origem_id: initialData.deposito_id || '',
      }));

      queueMicrotask(() =>
        setItems([
          {
            id: initialData.id, // Keep ID for update
            produto_id: initialData.produto_id || '',
            quantidade: initialData.quantidade?.toString() || '',
            valor_unitario: initialData.valor_unitario?.toString() || '',
            lote: initialData.lote || '',
            data_validade: initialData.data_validade || '',
            deposito_id: initialData.deposito_id || '',
          },
        ])
      );
    } else {
      // EST-16: o motivo nasce de acordo com o tipo (saída = consumo interno, entrada = compra sem NF,
      // transferência = remanejamento); trocar o tipo redefine o motivo.
      setFormData((prev) => {
        const tipo = prev.tipo === defaultType ? prev.tipo : defaultType;
        const valido = MOTIVOS_POR_TIPO[tipo]?.includes(prev.motivo);
        return tipo === prev.tipo && valido
          ? prev
          : { ...prev, tipo, motivo: motivoPadraoDoTipo(tipo) };
      });
      queueMicrotask(() => {
        setItems([]);
        setGerarConta(false);
        setConta(contaPagarInicial());
      });
    }
  }, [initialData, isOpen, defaultType, actionId]);

  const fetchProducts = async () => {
    let query = supabase.from('produtos').select(`
        id, nome, unidade, ean, codigo, custo_medio, categoria_id, ncm, controla_lote,
        categorias_sistema!produtos_categoria_id_fkey (
          nome
        )
      `);
    query = applyTenantFilter(query).is('deleted_at', null);
    const { data, error } = await lerTudo<any>(query.order('nome').order('id'));

    if (error) {
      console.error('fetchProducts ERROR:', error);
    }
    if (data) {
      const mapped = data.map((p: any) => ({
        ...p,
        categoria: p.categorias_sistema?.nome || 'Geral',
      }));
      setProducts(mapped);
    }
  };

  // EST-17: o destino da transferência pode ser de outra fazenda do usuário (segue em trânsito).
  const [depositosDestino, setDepositosDestino] = useState<
    { id: string; nome: string; fazenda_id: string; fazenda: string }[]
  >([]);
  const fetchDepositosDestino = async () => {
    const { data } = await supabase
      .from('depositos')
      .select('id, nome, fazenda_id, de_terceiros, proprietario_nome, fazendas(nome)')
      .eq('tenant_id', activeTenantId)
      .is('deleted_at', null)
      .neq('status', 'inativo');
    setTerceiros((prev) => ({
      ...prev,
      ...Object.fromEntries(
        (data || [])
          .filter((d: any) => d.de_terceiros)
          .map((d: any) => [d.id, d.proprietario_nome || ''])
      ),
    }));
    setDepositosDestino(
      (data || []).map((d: any) => ({
        id: d.id,
        nome: d.nome,
        fazenda_id: d.fazenda_id,
        fazenda: d.fazendas?.nome || '',
      }))
    );
  };

  const fetchWarehouses = async () => {
    let query = supabase
      .from('depositos')
      .select('id, nome, de_terceiros, proprietario_nome')
      .eq('tenant_id', activeTenantId)
      .is('deleted_at', null)
      .neq('status', 'inativo');
    query = applyFarmFilter(query);
    const { data, error } = await query;

    if (error) {
      console.error('fetchWarehouses ERROR:', error);
    }
    if (data) {
      setWarehouses(data);
      setTerceiros((prev) => ({
        ...prev,
        ...Object.fromEntries(
          data.filter((d: any) => d.de_terceiros).map((d: any) => [d.id, d.proprietario_nome || ''])
        ),
      }));
    }
  };

  // Máquinas e pastos da fazenda: destino do consumo (EST-07).
  const fetchDestinos = async () => {
    let qm = supabase
      .from('maquinas')
      .select('id, nome, placa')
      .eq('tenant_id', activeTenantId)
      .order('nome');
    qm = applyFarmFilter(qm);
    let qp = supabase
      .from('pastos')
      .select('id, nome')
      .eq('tenant_id', activeTenantId)
      .is('deleted_at', null)
      .order('nome');
    qp = applyFarmFilter(qp);
    const [m, p] = await Promise.all([qm, qp]);
    if (m.data) {
      setMaquinas(m.data);
    }
    if (p.data) {
      setPastos(p.data);
    }
  };

  useEffect(() => {
    if (isOpen && activeFarm) {
      queueMicrotask(() => {
        fetchProducts();
        fetchWarehouses();
        fetchDepositosDestino();
        fetchDestinos();
      });
    }
  }, [isOpen, activeFarm]);

  // Animais e Lotes agora usarão busca assíncrona (debounce), removendo limite de 500 no carregamento inicial
  const loadAnimaisELotesOptions = async (inputValue: string) => {
    const term = limparTermo(inputValue);
    if (term.length < 2) {
      return [];
    }

    const isNumeric = /^\d+$/.test(term);

    // Fetch Lotes
    let queryLotes = supabase
      .from('lotes')
      .select('id, nome')
      .eq('tenant_id', activeTenantId)
      .eq('status', 'ATIVO')
      .is('deleted_at', null)
      .ilike('nome', `%${term}%`);
    queryLotes = applyFarmFilter(queryLotes);

    // Fetch Animais
    let queryAnimais = supabase
      .from('animais')
      .select('id, brinco, nome, raca')
      .eq('tenant_id', activeTenantId)
      // o banco grava em maiúsculas: com 'vendido'/'morto' o filtro não tirava ninguém
      .in('status', ['ATIVO', 'QUARENTENA'])
      .is('deleted_at', null);
    queryAnimais = applyFarmFilter(queryAnimais);

    if (isNumeric) {
      queryAnimais = queryAnimais.ilike('brinco', `%${term}%`);
    } else {
      queryAnimais = queryAnimais.or(
        `brinco.ilike.%${term}%,nome.ilike.%${term}%,raca.ilike.%${term}%`
      );
    }

    const [resLotes, resAnimais] = await Promise.all([
      queryLotes.limit(10),
      queryAnimais.limit(20),
    ]);
    if (resLotes.error || resAnimais.error) {
      toast.error('Não foi possível buscar animais e lotes. Confira a internet e tente de novo.');
    }

    const opts: any[] = [];
    if (resLotes.data) {
      opts.push(
        ...resLotes.data.map((l: any) => ({
          value: `LOTE_${l.id}`,
          label: `Lote: ${l.nome}`,
        }))
      );
    }
    if (resAnimais.data) {
      opts.push(
        ...resAnimais.data.map((a: any) => ({
          value: `ANIMAL_${a.id}`,
          label: `Animal: ${a.brinco} - ${a.nome || a.raca || 'Sem Nome'}`,
        }))
      );
    }
    return opts;
  };

  const isMedicament = (prodId: string) => {
    const prod = products.find((p) => p.id === prodId);
    if (!prod || !prod.ncm) {
      return false;
    }
    const ncm = String(prod.ncm).trim();
    // NCM Capítulo 30 (Produtos farmacêuticos)
    return ncm.startsWith('30');
  };

  const isAgroDefensive = (prodId: string) => {
    const prod = products.find((p) => p.id === prodId);
    if (!prod || !prod.ncm) {
      return false;
    }
    const ncm = String(prod.ncm).trim();
    // NCM 3808 (Inseticidas, rodenticidas, fungicidas, herbicidas, etc)
    return ncm.startsWith('3808');
  };
  // Receituário só vale para SAÍDA de defensivo (aplicação). Na entrada (compra) e na
  // transferência ele bloqueava o lançamento sem fazer sentido.
  const requiresReceipt =
    formData.tipo === 'out' && items.some((item) => isAgroDefensive(item.produto_id));

  const totalItemsValue = items.reduce(
    (sum, item) =>
      sum + parseFloat(item.quantidade || '0') * parseFloat(item.valor_unitario || '0'),
    0
  );
  const totalMovementValue =
    totalItemsValue +
    (formData.tipo === 'in' ? parseFloat(formData.despesas_acessorias || '0') : 0);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (items.length === 0) {
      showValidationAlert('Adicione pelo menos um insumo à lista.');
      return;
    }
    if (
      formData.tipo === 'transfer' &&
      (!formData.deposito_origem_id || !formData.destino_deposito_id)
    ) {
      showValidationAlert('Para transferência, informe a origem e destino.');
      return;
    }
    if (requiresReceipt && !formData.receituario_agronomico) {
      showValidationAlert('O Receituário Agronômico é obrigatório para defensivos.');
      return;
    }
    if (formData.tipo === 'in') {
      const semLote = items.find((item) => {
        const prod = products.find((p) => p.id === item.produto_id);
        return prod?.controla_lote && (!String(item.lote || '').trim() || !item.data_validade);
      });
      if (semLote) {
        const prod = products.find((p) => p.id === semLote.produto_id);
        showValidationAlert(
          `"${prod?.nome || 'Item'}" controla lote: informe o lote e a validade da entrada.`
        );
        return;
      }
    }
    if (formData.tipo === 'out') {
      if (!String(formData.responsavel || '').trim()) {
        showValidationAlert('Informe quem retirou o material.');
        return;
      }
      if (formData.motivo === 'Consumo Interno' && !formData.centro_custo) {
        showValidationAlert('Consumo interno precisa de centro de custo: informe para onde vai.');
        return;
      }
      if (
        motivoExigeJustificativa(formData.motivo) &&
        String(formData.observacao || '').trim().length < 10
      ) {
        showValidationAlert(
          'Perda e vencimento precisam de justificativa: descreva o que aconteceu (mínimo de 10 caracteres) nas observações.'
        );
        return;
      }
      // EST-22: sem lote/animal o custo não chega a ninguém; só passa como despesa geral explicada.
      if (
        formData.centro_custo === 'bovinocultura' &&
        !formData.apropriar_custo &&
        String(formData.observacao || '').trim().length < 10
      ) {
        showValidationAlert(
          'Escolha o lote ou o animal que recebeu o material. Se for despesa geral da fazenda, explique nas observações (mínimo de 10 caracteres).'
        );
        return;
      }
      if (formData.centro_custo === 'frota' && !formData.maquina_id) {
        showValidationAlert('Escolha a máquina que consumiu o material.');
        return;
      }
      if (formData.centro_custo === 'pasto' && !formData.pasto_id) {
        showValidationAlert('Escolha o pasto que recebeu o material.');
        return;
      }
    }

    const comConta = podeGerarConta && gerarConta;
    const faltaConta = comConta ? faltaNaContaPagar(conta) : null;
    if (faltaConta) {
      showValidationAlert(faltaConta);
      return;
    }

    // Depósito de cada linha: transferência sai SEMPRE da origem do cabeçalho; nos demais tipos
    // vale o da linha e, se estiver vazio, o padrão do cabeçalho. Não altera o estado do formulário
    // (editar os itens no lugar mantinha a origem antiga depois de uma falha no envio).
    const itensEnvio = items.map((item) => ({
      ...item,
      deposito_id:
        formData.tipo === 'transfer'
          ? formData.deposito_origem_id
          : item.deposito_id ||
            (formData.tipo === 'in' ? formData.destino_deposito_id : formData.deposito_origem_id) ||
            '',
    }));

    // EST-29: depósito de terceiros exige a remessa (nota ou guia) nas observações.
    if (formData.tipo === 'in' || formData.tipo === 'out') {
      const idTerceiros = itensEnvio.map((i) => i.deposito_id).find((id) => id && id in terceiros);
      if (idTerceiros !== undefined && remessaTerceirosFaltando(true, formData.observacao)) {
        showValidationAlert(
          `Depósito de terceiros: informe a remessa nas observações (ex.: "${sugestaoRemessaTerceiros(terceiros[idTerceiros])}123)").`
        );
        return;
      }
    }

    // Validate Depots
    if (formData.tipo !== 'transfer') {
      const missingDepot = itensEnvio.some((item) => !item.deposito_id);
      if (missingDepot) {
        showValidationAlert('Selecione o Depósito para todos os itens.');
        return;
      }
    }

    // Validate stock for out/transfer
    if (formData.tipo === 'out' || formData.tipo === 'transfer') {
      // Validation should ideally be done against real backend stock balance,
      // avoiding race conditions. This will be handled by the backend RPC.
      // But we can add a basic front-end check if we had current_stock fetched.
      // Removed the 150 mock validation.
    }

    const finalOrigemDestino =
      formData.tipo === 'in' || formData.tipo === 'out' || formData.tipo === 'transfer'
        ? `${formData.motivo || ''} ${formData.observacao ? `| ${formData.observacao}` : ''}${
            formData.tipo === 'out' && formData.receituario_agronomico
              ? ` | Receituário: ${formData.receituario_agronomico}`
              : ''
          }`.trim()
        : formData.origem_destino;

    setLoading(true);
    try {
      await onSubmit({
        ...formData,
        origem_destino: finalOrigemDestino,
        items: itensEnvio,
        conta_pagar: comConta
          ? {
              fornecedor_id: conta.fornecedorId,
              vencimento: conta.aVista ? formData.data_movimentacao : conta.vencimento,
              metodo: conta.metodo,
              documento: conta.documento || null,
              conta_bancaria_id: conta.aVista ? conta.contaBancariaId || null : null,
            }
          : null,
      });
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
      size="large"
      title={
        initialData
          ? 'Editar Movimentação'
          : formData.tipo === 'in'
            ? 'Lançar Entrada'
            : formData.tipo === 'transfer'
              ? 'Transferência de Estoque'
              : 'Lançar Saída'
      }
      subtitle={
        formData.tipo === 'transfer'
          ? 'Mova insumos entre depósitos. Para outra fazenda, o destino confere e recebe.'
          : 'Registre a movimentação física (Multi-itens).'
      }
      icon={
        formData.tipo === 'in'
          ? ArrowDownLeft
          : formData.tipo === 'transfer'
            ? ArrowRightLeft
            : ArrowUpRight
      }
      loading={loading}
      submitLabel={
        initialData
          ? 'Salvar Alterações'
          : formData.tipo === 'transfer'
            ? 'Confirmar Transferência'
            : 'Confirmar Movimentação'
      }
    >
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">Informações gerais</div>
          <h4 className="tauze-section-title">Dados da Movimentação</h4>
        </div>

        <div className="tauze-input-grid grid-col-2">
          {/* Origin Depot is used for Out and Transfer */}
          {(formData.tipo === 'transfer' || formData.tipo === 'out') && (
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Building2 size={14} /> Depósito de Origem (Padrão)
              </label>
              <SearchableSelect
                value={formData.deposito_origem_id}
                onChange={(val) => setFormData({ ...formData, deposito_origem_id: val })}
                options={warehouses.map((w) => ({ value: w.id, label: w.nome }))}
                placeholder="Selecione o local de saída..."
              />
            </div>
          )}

          {/* Motivo for Transfer and Out */}
          {(formData.tipo === 'transfer' || formData.tipo === 'out') && (
            <div className="tauze-field-group">
              <label className="tauze-label">
                <FileText size={14} /> Motivo da{' '}
                {formData.tipo === 'transfer' ? 'Transferência' : 'Saída'}
              </label>
              <SearchableSelect
                value={formData.motivo || ''}
                onChange={(val) => setFormData({ ...formData, motivo: val })}
                options={
                  formData.tipo === 'transfer'
                    ? [{ value: 'Remanejamento', label: 'Remanejamento' }]
                    : [
                        { value: 'Consumo Interno', label: 'Consumo Interno' },
                        { value: 'Perda / Quebra', label: 'Perda / Quebra' },
                        { value: 'Ajuste de Estoque', label: 'Ajuste de Estoque' },
                        { value: 'Doação', label: 'Doação' },
                        { value: 'Vencimento', label: 'Vencimento' },
                      ]
                }
                placeholder="Selecione o motivo..."
              />
            </div>
          )}

          {/* Destination Depot only for Transfer */}
          {formData.tipo === 'transfer' && (
            <div className="tauze-field-group">
              <label className="tauze-label">
                <ArrowRightLeft size={14} /> Depósito de Destino
              </label>
              <SearchableSelect
                value={formData.destino_deposito_id}
                onChange={(val) => setFormData({ ...formData, destino_deposito_id: val })}
                options={depositosDestino
                  .filter((w) => w.id !== formData.deposito_origem_id)
                  .map((w) => ({
                    value: w.id,
                    label:
                      w.fazenda_id === activeFarm?.id
                        ? w.nome
                        : `${w.fazenda} — ${w.nome} (em trânsito)`,
                  }))}
                placeholder="Selecione o local de destino..."
              />
            </div>
          )}

          {/* Observacoes applied to Out and Transfer */}
          {(formData.tipo === 'transfer' || formData.tipo === 'out') && (
            <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
              <label className="tauze-label">
                <FileText size={14} /> Observações
              </label>
              <textarea
                className="tauze-input"
                style={{ minHeight: '80px', resize: 'vertical' }}
                placeholder="Detalhes adicionais..."
                value={formData.observacao || ''}
                onChange={(e) => setFormData({ ...formData, observacao: e.target.value })}
              />
            </div>
          )}

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Calendar size={14} /> Data do Lançamento
            </label>
            <input
              type="date"
              value={formData.data_movimentacao}
              max={todayLocalISO()}
              onChange={(e) => setFormData({ ...formData, data_movimentacao: e.target.value })}
              required
              className="tauze-input"
            />
            {formData.tipo === 'in' && formData.data_movimentacao < todayLocalISO() && (
              <small style={{ color: '#b45309', fontWeight: 600 }}>
                Entrada com data anterior a hoje: as saídas já lançadas depois desta data mantêm o
                custo que tinham. Lançamentos muito antigos precisam de um aprovador.
              </small>
            )}
          </div>

          {formData.tipo === 'in' && (
            <>
              <div className="tauze-field-group">
                <label className="tauze-label">
                  <FileText size={14} /> Motivo da Entrada
                </label>
                <SearchableSelect
                  value={formData.motivo || 'Ajuste de Estoque'}
                  onChange={(val) => setFormData({ ...formData, motivo: val })}
                  options={[
                    { value: 'Compra sem NF', label: 'Compra sem NF' },
                    { value: 'Ajuste de Estoque', label: 'Ajuste de Estoque' },
                    { value: 'Doação', label: 'Doação' },
                    { value: 'Devolução', label: 'Devolução' },
                  ]}
                  placeholder="Selecione o motivo..."
                />
              </div>
              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Building2 size={14} /> Depósito de Destino (Padrão)
                </label>
                <SearchableSelect
                  value={formData.destino_deposito_id}
                  onChange={(val) => setFormData({ ...formData, destino_deposito_id: val })}
                  options={warehouses.map((w) => ({ value: w.id, label: w.nome }))}
                  placeholder="Local principal de armazenagem..."
                />
              </div>
              <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                <label className="tauze-label">
                  <FileText size={14} /> Observações
                </label>
                <textarea
                  className="tauze-input"
                  style={{ minHeight: '80px', resize: 'vertical' }}
                  placeholder={
                    Object.keys(terceiros).length > 0
                      ? `Detalhes adicionais. Em depósito de terceiros, informe a remessa: ${sugestaoRemessaTerceiros('dono')}123)`
                      : 'Detalhes adicionais sobre a entrada...'
                  }
                  value={formData.observacao || ''}
                  onChange={(e) => setFormData({ ...formData, observacao: e.target.value })}
                />
              </div>
            </>
          )}

          {formData.tipo === 'out' && (
            <>
              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Building2 size={14} /> Centro de Custo (Destinação)
                </label>
                <SearchableSelect
                  value={formData.centro_custo}
                  onChange={(val) =>
                    setFormData({
                      ...formData,
                      centro_custo: val,
                      sub_centro_custo: '',
                      maquina_id: '',
                      pasto_id: '',
                    })
                  }
                  options={[
                    { value: 'frota', label: 'Frota (Tratores / Máquinas)' },
                    { value: 'pasto', label: 'Pasto (sal, arame, adubo...)' },
                    { value: 'lavoura', label: 'Lavoura (Talhões / Glebas)' },
                    { value: 'bovinocultura', label: 'Rebanho (Lotes / Animais)' },
                    { value: 'infra', label: 'Infraestrutura / Manutenção Geral' },
                  ]}
                  placeholder="Para onde vai essa despesa?"
                />
              </div>

              {formData.centro_custo === 'frota' && (
                <div
                  className="tauze-field-group"
                  style={{
                    background: '#f8fafc',
                    padding: '12px',
                    borderRadius: '8px',
                    border: '1px dashed #cbd5e1',
                  }}
                >
                  <label className="tauze-label" style={{ color: '#0f172a' }}>
                    <Tractor size={14} /> Máquina
                  </label>
                  <SearchableSelect
                    value={formData.maquina_id}
                    onChange={(val) => {
                      const m = maquinas.find((x) => x.id === val);
                      setFormData({
                        ...formData,
                        maquina_id: val,
                        sub_centro_custo: m ? `${m.nome}${m.placa ? ` (${m.placa})` : ''}` : '',
                      });
                    }}
                    options={maquinas.map((m) => ({
                      value: m.id,
                      label: `${m.nome}${m.placa ? ` (${m.placa})` : ''}`,
                    }))}
                    placeholder={
                      maquinas.length === 0
                        ? 'Nenhuma máquina cadastrada nesta fazenda'
                        : 'Selecione a máquina...'
                    }
                  />
                </div>
              )}

              {formData.centro_custo === 'pasto' && (
                <div
                  className="tauze-field-group"
                  style={{
                    background: '#f0fdf4',
                    padding: '12px',
                    borderRadius: '8px',
                    border: '1px dashed #bbf7d0',
                  }}
                >
                  <label className="tauze-label" style={{ color: '#166534' }}>
                    <Map size={14} /> Pasto
                  </label>
                  <SearchableSelect
                    value={formData.pasto_id}
                    onChange={(val) => {
                      const p = pastos.find((x) => x.id === val);
                      setFormData({ ...formData, pasto_id: val, sub_centro_custo: p?.nome || '' });
                    }}
                    options={pastos.map((p) => ({ value: p.id, label: p.nome }))}
                    placeholder={
                      pastos.length === 0
                        ? 'Nenhum pasto cadastrado nesta fazenda'
                        : 'Selecione o pasto...'
                    }
                  />
                </div>
              )}

              {formData.centro_custo === 'lavoura' && (
                <div
                  className="tauze-field-group"
                  style={{
                    background: '#f0fdf4',
                    padding: '12px',
                    borderRadius: '8px',
                    border: '1px dashed #bbf7d0',
                  }}
                >
                  <label className="tauze-label" style={{ color: '#166534' }}>
                    <Map size={14} /> Talhão / Gleba / Safra
                  </label>
                  <input
                    type="text"
                    className="tauze-input"
                    placeholder="Ex: Talhão 04 - Soja 2026..."
                    value={formData.sub_centro_custo}
                    onChange={(e) => setFormData({ ...formData, sub_centro_custo: e.target.value })}
                    required
                  />
                </div>
              )}

              {formData.centro_custo === 'bovinocultura' && (
                <div
                  className="tauze-field-group"
                  style={{
                    background: 'hsl(var(--bg-warning) / 0.3)',
                    padding: '16px',
                    borderRadius: '8px',
                    border: '1px dashed hsl(var(--border))',
                    gridColumn: 'span 2',
                  }}
                >
                  <label
                    className="tauze-label"
                    style={{ color: 'hsl(var(--text-warning))', marginBottom: '8px' }}
                  >
                    <Hash size={14} /> Destinação no Rebanho (Busca Inteligente)
                  </label>
                  <AsyncSearchableSelect
                    value={
                      formData.apropriar_custo
                        ? formData.apropriar_tipo === 'lote'
                          ? `LOTE_${formData.lote_pecuario_id}`
                          : `ANIMAL_${formData.animal_id}`
                        : formData.sub_centro_custo
                    }
                    onChange={(val, label) => {
                      if (val.startsWith('LOTE_')) {
                        const id = val.replace('LOTE_', '');
                        setFormData({
                          ...formData,
                          apropriar_custo: true,
                          apropriar_tipo: 'lote',
                          lote_pecuario_id: id,
                          animal_id: '',
                          sub_centro_custo: label,
                        });
                      } else if (val.startsWith('ANIMAL_')) {
                        const id = val.replace('ANIMAL_', '');
                        setFormData({
                          ...formData,
                          apropriar_custo: true,
                          apropriar_tipo: 'animal',
                          animal_id: id,
                          lote_pecuario_id: '',
                          sub_centro_custo: label,
                        });
                      } else {
                        setFormData({
                          ...formData,
                          apropriar_custo: false,
                          animal_id: '',
                          lote_pecuario_id: '',
                          sub_centro_custo: label,
                        });
                      }
                    }}
                    loadOptions={loadAnimaisELotesOptions}
                    placeholder="Digite o brinco, lote ou texto livre..."
                    creatable={true}
                  />
                  <div
                    style={{
                      marginTop: '8px',
                      fontSize: '12px',
                      color: formData.apropriar_custo ? '#10b981' : '#64748b',
                      display: 'flex',
                      alignItems: 'center',
                      gap: '6px',
                    }}
                  >
                    <div
                      style={{
                        width: '8px',
                        height: '8px',
                        borderRadius: '50%',
                        background: formData.apropriar_custo ? '#10b981' : '#cbd5e1',
                      }}
                    />
                    {formData.apropriar_custo
                      ? `Apropriação automática ativada para ${formData.apropriar_tipo === 'lote' ? 'Lote (Rateio)' : 'Animal (Direto)'}.`
                      : 'Texto livre. Custo não será rateado automaticamente.'}
                  </div>
                </div>
              )}
            </>
          )}

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Users size={14} />{' '}
              {formData.tipo === 'out' ? 'Retirado por (obrigatório)' : 'Responsável'}
            </label>
            <input
              type="text"
              className="tauze-input"
              placeholder={
                formData.tipo === 'out' ? 'Nome de quem retirou o material' : 'Nome do responsável'
              }
              value={formData.responsavel || ''}
              onChange={(e) => setFormData({ ...formData, responsavel: e.target.value })}
            />
            <span style={{ fontSize: 11, color: '#64748b' }}>
              O usuário que fez o lançamento é gravado automaticamente.
            </span>
          </div>
        </div>

        {podeGerarConta && (
          <div style={{ marginTop: 16 }}>
            <label style={{ display: 'flex', gap: 8, alignItems: 'center', fontWeight: 600 }}>
              <input
                type="checkbox"
                style={{ width: 'auto', flex: 'none' }}
                checked={gerarConta}
                onChange={(e) => setGerarConta(e.target.checked)}
              />
              Gerar conta a pagar desta compra
            </label>
            <p style={{ fontSize: 12, color: 'hsl(var(--text-muted))', margin: '6px 0 12px' }}>
              O valor é o total dos itens. Não lance esta compra de novo em Contas a Pagar: ela
              contaria duas vezes no resultado.
            </p>
            {gerarConta && <ContaPagarCampos valor={conta} onChange={setConta} comDocumento />}
          </div>
        )}
      </section>

      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">Itens da movimentação</div>
          <h4 className="tauze-section-title">{initialData ? 'Detalhes do Insumo' : 'Insumos'}</h4>
        </div>

        {!initialData ? (
          <ConsumptionCart
            items={items}
            onChange={setItems}
            mode="movement"
            isEntry={formData.tipo === 'in'}
            hideDeposit={formData.tipo === 'transfer'}
            depositoPadraoId={
              formData.tipo === 'in' ? formData.destino_deposito_id : formData.deposito_origem_id
            }
            title={
              formData.tipo === 'in'
                ? 'Insumos de Entrada'
                : formData.tipo === 'transfer'
                  ? 'Insumos para Transferência'
                  : 'Insumos de Saída'
            }
            subtitle={
              formData.tipo === 'in'
                ? 'Lance os itens da NFe'
                : 'Selecione os produtos para movimentar'
            }
          />
        ) : (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '16px', marginTop: '16px' }}>
            <div className="tauze-input-grid grid-col-2">
              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Package size={14} /> Produto
                </label>
                <SearchableSelect
                  value={items[0]?.produto_id}
                  onChange={(val) => {
                    const newItems = [...items];
                    newItems[0].produto_id = val;
                    setItems(newItems);
                  }}
                  options={products.map((p) => ({
                    value: p.id,
                    label: `${p.nome} (${p.unidade})`,
                  }))}
                  placeholder={
                    products.length === 0
                      ? loading
                        ? 'Carregando...'
                        : 'Nenhum produto...'
                      : 'Selecione um item...'
                  }
                />
                <div style={{ marginTop: '6px' }}>
                  <LeitorCodigoBarras
                    onCodigo={(codigo) => {
                      const produto = acharPorCodigo(products, codigo);
                      if (!produto) {
                        toast.error(`Código ${codigo} não está cadastrado.`);
                        return;
                      }
                      const newItems = [...items];
                      newItems[0].produto_id = produto.id;
                      setItems(newItems);
                      toast.success(produto.nome);
                    }}
                  />
                </div>
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Building2 size={14} /> Depósito
                </label>
                <SearchableSelect
                  value={items[0]?.deposito_id}
                  onChange={(val) => {
                    const newItems = [...items];
                    newItems[0].deposito_id = val;
                    setItems(newItems);
                  }}
                  options={warehouses.map((w) => ({ value: w.id, label: w.nome }))}
                  placeholder={
                    warehouses.length === 0
                      ? loading
                        ? 'Carregando...'
                        : 'Nenhum depósito...'
                      : 'Selecione um depósito...'
                  }
                />
              </div>
            </div>

            <div className="tauze-input-grid grid-col-2">
              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Hash size={14} /> Quantidade
                </label>
                <CampoNumero
                  casas={4}
                  milharComPonto
                  className="tauze-input"
                  value={items[0]?.quantidade}
                  onChange={(e) => {
                    const newItems = [...items];
                    newItems[0].quantidade = parseFloat(e.target.value) || 0;
                    setItems(newItems);
                  }}
                  required
                />
              </div>
              {formData.tipo !== 'transfer' && (
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <DollarSign size={14} />{' '}
                    {formData.tipo === 'out' ? 'Custo Estimado (Referência)' : 'Valor Unitário'}
                  </label>
                  <CampoNumero
                    casas={4}
                    casasMinimas={2}
                    milharComPonto
                    className="tauze-input"
                    value={items[0]?.valor_unitario}
                    onChange={(e) => {
                      const newItems = [...items];
                      newItems[0].valor_unitario = parseFloat(e.target.value) || 0;
                      setItems(newItems);
                    }}
                    disabled={formData.tipo === 'out'}
                    style={{
                      background: formData.tipo === 'out' ? 'hsl(var(--bg-muted))' : 'white',
                      cursor: formData.tipo === 'out' ? 'not-allowed' : 'text',
                    }}
                    required
                  />
                </div>
              )}
            </div>

            {isMedicament(items[0]?.produto_id) && formData.tipo === 'in' && (
              <div
                className="tauze-input-grid grid-col-2"
                style={{
                  background: 'hsl(38 92% 50% / 0.1)',
                  padding: '16px',
                  borderRadius: '12px',
                  border: '1px solid hsl(38 92% 50% / 0.3)',
                }}
              >
                <div className="tauze-field-group">
                  <label className="tauze-label" style={{ color: 'hsl(38 92% 40%)' }}>
                    <Hash size={14} /> Lote
                  </label>
                  <input
                    type="text"
                    className="tauze-input"
                    style={{ borderColor: 'hsl(38 92% 50% / 0.4)' }}
                    value={items[0]?.lote}
                    onChange={(e) => {
                      const newItems = [...items];
                      newItems[0].lote = e.target.value;
                      setItems(newItems);
                    }}
                  />
                </div>
                <div className="tauze-field-group">
                  <label className="tauze-label" style={{ color: 'hsl(38 92% 40%)' }}>
                    <Calendar size={14} /> Data de Validade
                  </label>
                  <DateInput
                    type="date"
                    className="tauze-input"
                    style={{ borderColor: 'hsl(38 92% 50% / 0.4)' }}
                    value={items[0]?.data_validade}
                    onChange={(e) => {
                      const newItems = [...items];
                      newItems[0].data_validade = e.target.value;
                      setItems(newItems);
                    }}
                  />
                </div>
              </div>
            )}

            <div className="tauze-input-grid grid-col-2">
              <div className="tauze-field-group">
                <label className="tauze-label">Lote (Opcional)</label>
                <input
                  type="text"
                  className="tauze-input"
                  value={items[0]?.lote || ''}
                  onChange={(e) => {
                    const newItems = [...items];
                    newItems[0].lote = e.target.value.toUpperCase();
                    setItems(newItems);
                  }}
                  placeholder="Ex: LOTE001"
                />
              </div>
              <div className="tauze-field-group">
                <label className="tauze-label">Validade (Opcional)</label>
                <input
                  type="date"
                  className="tauze-input"
                  value={items[0]?.data_validade || ''}
                  onChange={(e) => {
                    const newItems = [...items];
                    newItems[0].data_validade = e.target.value;
                    setItems(newItems);
                  }}
                />
              </div>
            </div>
          </div>
        )}

        {/* Value and Compliance Footer */}
        <div style={{ marginTop: '16px', display: 'flex', flexDirection: 'column', gap: '16px' }}>
          {requiresReceipt && formData.tipo === 'out' && (
            <div
              style={{
                padding: '16px',
                background: '#fef2f2',
                border: '1px solid #fecaca',
                borderRadius: '12px',
                display: 'flex',
                flexDirection: 'column',
                gap: '12px',
              }}
            >
              <div
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: '8px',
                  color: '#991b1b',
                  fontWeight: 800,
                  fontSize: '12px',
                }}
              >
                <AlertTriangle size={16} /> Compliance Ambiental (Defensivos)
              </div>
              <div className="tauze-field-group">
                <label className="tauze-label" style={{ color: '#991b1b' }}>
                  <FileText size={14} /> Nº Receituário Agronômico
                </label>
                <input
                  type="text"
                  className="tauze-input"
                  placeholder="Digite o número da receita..."
                  value={formData.receituario_agronomico}
                  onChange={(e) =>
                    setFormData({ ...formData, receituario_agronomico: e.target.value })
                  }
                  style={{ borderColor: '#fca5a5' }}
                />
              </div>
            </div>
          )}

          {/* Na saída e na transferência o custo já aparece no carrinho (custo médio); aqui o preço não é digitado e daria zero. */}
          {formData.tipo !== 'out' && formData.tipo !== 'transfer' && (
            <div
              style={{
                background: 'hsl(var(--bg-main))',
                padding: '16px',
                borderRadius: '12px',
                display: 'flex',
                justifyContent: 'space-between',
                alignItems: 'center',
                border: '1px solid hsl(var(--border))',
              }}
            >
              <span style={{ fontSize: '14px', fontWeight: 800, color: 'hsl(var(--text-muted))' }}>
                Valor Total da Movimentação:
              </span>
              <span
                style={{
                  fontSize: '24px',
                  fontWeight: 900,
                  color: '#10b981',
                }}
              >
                {totalMovementValue.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}
              </span>
            </div>
          )}
        </div>
      </section>
    </SidePanel>
  );
};
