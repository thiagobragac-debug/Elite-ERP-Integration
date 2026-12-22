import React, { useState, useEffect, useCallback, useMemo, useRef } from 'react';
import { useQuery } from '@tanstack/react-query';
import {
  Truck,
  Navigation,
  FileCheck,
  User,
  Calendar,
  FileDigit,
  ShieldCheck,
  DollarSign,
  ListOrdered,
  MapPin,
  Target,
  Layers,
  Keyboard,
  Calculator,
  Upload,
  Plus,
  Trash2,
  Search,
  CheckCircle2,
  ChevronRight,
  AlertCircle,
  AlertTriangle,
  Scale,
  Banknote,
  CreditCard,
  Car,
  FlaskConical,
  Hash,
  FileText,
  Info,
  UserPlus,
} from 'lucide-react';
import { SidePanel } from '../../../../components/Layout/SidePanel';
import { FreteVinculado } from '../../../../components/Frete/FreteVinculado';
import { useTenantFarm } from '../../../../contexts/TenantContext';
import { supabase } from '../../../../lib/supabase';
import { usePersistentState } from '../../../../hooks/usePersistentState';
import toast from 'react-hot-toast';
import { showValidationAlert } from '../../../../utils/validationAlert';
import { useConfirm } from '../../../../contexts/ConfirmContext';
import { formatCpfCnpj, isValidCNPJ, isValidCPF } from '../../../../utils/validators';
import { validarCpfCnpj } from '../../../../utils/lcdprCadastro';
import {
  custoTotalAquisicao,
  descricaoStatusInicial,
  distribuirSexo,
  divergenciaPesoGrid,
  edicaoBloqueiaFinanceiro,
  gerarContaComissao,
  gerarContaFrete,
  gerarParcelasCompra,
  loteAceitaAnimais,
  validarCompra,
  validarEntradaAnimais,
  todayISO,
  KG_POR_ARROBA_VIVA,
  STATUS_INICIAL_ANIMAL_COMPRA,
  FORMA_NEGOCIACAO_LABEL,
  PRECO_NEGOCIACAO_LABEL,
  categoriaDoAnimalComprado,
  idadePadraoMeses,
  nascimentoEstimado,
  precoArrobaEquivalente,
  valorPelaNegociacao,
  ratearCustoPorAnimal,
  type FormaNegociacao,
  BASE_PESO_LABEL,
  type BasePeso,
  type MorteTransportePor,
} from '../utils/purchaseRules';
import { STATUS_REBANHO_VIVO, calculateAnimalCategory } from '../../../../utils/animalUtils';
import { useParametrosPecuaria } from '../../../../hooks/useParametrosPecuaria';
import { useConfigFiscal } from '../../../../hooks/useConfigFiscal';
import { calcularRetencaoFunrural } from '../utils/funruralCompra';
import { ComparativoCepea } from '../../../../components/Market/ComparativoCepea';
import { hojeBrasilia } from '../../../../utils/date';

// ─────────────────────────────────────────────────────────────
// Types
// ─────────────────────────────────────────────────────────────
interface GridAnimal {
  brinco: string;
  rfid: string;
  sexo: string;
  peso: string;
  castrado?: boolean;
}

type DesmMode = 'media' | 'grid' | 'excel';
type FormaPagamento = 'avista' | 'prazo' | 'entrada_parcelas' | 'troca';
type IntegracaoFinanceira = 'new' | 'existing';

const INITIAL_FORM = {
  // Etapa 1 — Negociação
  fornecedor_id: '' as string,
  fornecedor_nome: '' as string,
  data_compra: hojeBrasilia(),
  nota_fiscal: '' as string,
  nota_tipo_documento: '' as string,
  nota_serie: '' as string,
  nota_chave: '' as string,
  nota_existente_id: '' as string,
  gta_numero: '' as string,
  gta_serie: '' as string,
  gta_emissao: '' as string,
  gta_validade: '' as string,
  municipio_origem: '' as string,
  uf_origem: '' as string,
  nome_corretor: '' as string,
  comissao_corretor: '' as string,
  observacoes: '' as string,
  // Etapa 2 — Peso, Valores & Financeiro
  quantidade_cabecas: '' as string,
  peso_total_kg: '' as string,
  // Preço combinado na forma de negociação escolhida (por @ viva, por kg, por cabeça).
  // Em "valor fechado" é só o preço/@ de referência.
  preco_arroba: '' as string,
  forma_negociacao: 'ARROBA' as FormaNegociacao,
  // PCT-18 (CPA-02): de que peso o valor sai e quem arca com a morte no transporte
  base_peso: 'ORIGEM' as BasePeso,
  quebra_combinada_pct: '' as string,
  morte_por_conta: 'COMPRADOR' as MorteTransportePor,
  valor_total: '' as string,
  valor_desconto: '' as string,
  integracao_financeira: 'new' as IntegracaoFinanceira,
  forma_pagamento: 'prazo' as FormaPagamento,
  valor_entrada: '' as string,
  num_parcelas: '1' as string,
  intervalo_parcelas_dias: '30' as string,
  data_primeiro_vencimento: '' as string,
  // Etapa 3 — Destino & Logística
  fazenda_destino_id: '' as string,
  fazenda_destino_nome: '' as string,
  lote_destino_id: '' as string,
  lote_destino_nome: '' as string,
  data_chegada: '' as string,
  data_pesagem: '' as string,
  raca_predominante: '' as string,
  categoria_predominante: '' as string,
  // Idade média do lote (meses): vira data de nascimento estimada e define a categoria por animal.
  idade_media_meses: '' as string,
  finalidade: '' as string,
  transportadora: '' as string,
  // PCT-15: CPF/CNPJ opcional, usado só se a transportadora/corretor for cadastrado na hora
  transportadora_doc: '' as string,
  corretor_doc: '' as string,
  motorista: '' as string,
  placa_veiculo: '' as string,
  valor_frete: '' as string,
  frete_por_conta: 'CIF' as 'CIF' | 'FOB',
  exige_quarentena: false as boolean,
  dias_quarentena: '14' as string,
  // Etapa 4 — Desmembramento
  desm_mode: 'media' as DesmMode,
  animais_grid: [] as GridAnimal[],
  // Lote fechado: divisão por sexo (exigida; antes os animais ficavam sem sexo)
  qtd_machos: '' as string,
  qtd_femeas: '' as string,
  qtd_castrados: '' as string,
};

const ETAPAS = [
  {
    id: 'negociacao',
    label: '1. Documento & Origem',
    icon: FileDigit,
    color: '#3b82f6',
    desc: 'Fornecedor, NF-e, GTA e dados de origem do lote.',
  },
  {
    id: 'financeiro',
    label: '2. Peso & Financeiro',
    icon: Scale,
    color: '#10b981',
    desc: 'Peso balança, preço/arroba e condições de pagamento.',
  },
  {
    id: 'destino',
    label: '3. Destino & Logística',
    icon: Navigation,
    color: '#8b5cf6',
    desc: 'Fazenda, lote, categoria, transportadora e quarentena.',
  },
  {
    id: 'desmembramento',
    label: '4. Entrada dos Animais',
    icon: FileCheck,
    color: '#f59e0b',
    desc: 'Identificação individual ou lote fechado provisório.',
  },
];

const UF_LIST = [
  'AC',
  'AL',
  'AP',
  'AM',
  'BA',
  'CE',
  'DF',
  'ES',
  'GO',
  'MA',
  'MT',
  'MS',
  'MG',
  'PA',
  'PB',
  'PR',
  'PE',
  'PI',
  'RJ',
  'RN',
  'RS',
  'RO',
  'RR',
  'SC',
  'SP',
  'SE',
  'TO',
];

// Brincos em uso por animal vivo da fazenda que recebe — o índice único barraria a compra inteira.
async function brincosJaExistentes(
  tenantId: string,
  fazendaId: string | null,
  brincos: string[]
): Promise<string[]> {
  const achados: string[] = [];
  for (let i = 0; i < brincos.length; i += 150) {
    let q = supabase
      .from('animais')
      .select('brinco')
      .eq('tenant_id', tenantId)
      .in('status', [...STATUS_REBANHO_VIVO])
      .is('deleted_at', null);
    q = fazendaId ? q.eq('fazenda_id', fazendaId) : q.is('fazenda_id', null);
    const { data, error } = await q.in('brinco', brincos.slice(i, i + 150));
    if (error) {
      throw error;
    }
    (data || []).forEach((r: any) => achados.push(r.brinco));
  }
  return achados;
}

// ─────────────────────────────────────────────────────────────
// Component
// ─────────────────────────────────────────────────────────────
interface PurchaseFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
  loading?: boolean;
  initialData?: any;
}

/** Traduz erros do banco (RPC transacional) em mensagens que o usuário entende. */
const mensagemErroCompra = (err: any): string => {
  const msg = String(err?.message || err || 'erro desconhecido');
  if (/ux_animais_(brinco_rebanho_vivo|tenant_brinco)/.test(msg)) {
    return 'Já existe na fazenda de destino um animal vivo com um dos brincos informados.';
  }
  if (msg.includes('PERIOD_CLOSED')) {
    return 'O período contábil da data da compra está fechado. Reabra o período em Administração ou use uma data em período aberto.';
  }
  if (msg.includes('TITULO_COM_ADIANTAMENTO')) {
    return 'Há adiantamento compensado nas parcelas desta compra. Estorne a compensação em Financeiro > Adiantamentos antes de cancelar.';
  }
  if (/limite de \d+ animais do plano seria ultrapassado/i.test(msg)) {
    // A mensagem do servidor já diz quantas vagas restam.
    return `${msg.replace(/\.$/, '')}. Faça upgrade do plano ou reduza a quantidade.`;
  }
  if (msg.includes('enforce_tenant_animal_limit') || /limite de (\d+ )?animais/i.test(msg)) {
    return 'O limite de animais do seu plano seria ultrapassado por esta compra.';
  }
  return msg.endsWith('.') ? msg : `${msg}.`;
};

export const PurchaseForm: React.FC<PurchaseFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  loading: externalLoading,
  initialData,
}) => {
  const { activeTenantId, activeFarmId } = useTenantFarm();
  // FRO-05: frete de transportadora já lançado na Frota e ligado a esta compra (trava o campo de frete daqui)
  const { data: freteNaFrota = 0 } = useQuery({
    queryKey: ['frota_fretes', 'terceiro_da_compra', initialData?.id],
    enabled: !!initialData?.id && isOpen,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('frota_fretes')
        .select('valor_terceiro')
        .eq('compra_id', initialData.id)
        .gt('valor_terceiro', 0);
      if (error) {
        return 0;
      }
      return (data || []).reduce((s, x: any) => s + Number(x.valor_terceiro || 0), 0);
    },
  });
  // Limites de categoria das Configurações (os mesmos que o cadastro e a lista de animais usam).
  const { pesoBoiGordo, pesoVaca, idadeVaca } = useParametrosPecuaria();
  const limitesCategoria = { pesoBoiGordo, pesoVaca, idadeVaca };
  const [activeEtapa, setActiveEtapa] = useState('negociacao');
  // Entrada rápida: as quatro seções numa tela só, sem avançar etapa. O salvar é o mesmo (handleSubmit).
  const [modoRapido, setModoRapido] = useState(false);
  const mostra = (id: string) => modoRapido || activeEtapa === id;
  const [saving, setSaving] = useState(false);
  // Painel estreito (celular): o stepper passa para cima do formulário em vez de ocupar 220px ao lado.
  const [estreito, setEstreito] = useState(false);
  const observerRef = useRef<ResizeObserver | null>(null);
  const medirContainer = useCallback((el: HTMLDivElement | null) => {
    observerRef.current?.disconnect();
    observerRef.current = null;
    if (el && typeof ResizeObserver !== 'undefined') {
      // Mesmo critério do CSS global (index.css: telas até 767px viram o stepper em faixa
      // horizontal). Só medir o contêiner deixava de 560 a 767px a faixa ao lado do formulário,
      // espremendo-o a ~30px.
      const obs = new ResizeObserver(([entry]) =>
        setEstreito(entry.contentRect.width < 560 || window.innerWidth < 768)
      );
      obs.observe(el);
      observerRef.current = obs;
    }
  }, []);
  const [formData, setFormData] = useState({ ...INITIAL_FORM });

  // ── Sequence generator config — persisted per user/browser ──
  const [seqConfig, setSeqConfig] = usePersistentState('purchase_brinco_seq_config', {
    prefixo: '',
    sufixo: '',
    digitos: 3,
    numInicial: 1,
    sexoPadrao: 'M',
    pesoPadrao: '',
    // RFID Config
    gerarRfid: false,
    rfidPrefixo: '982', // Prefix comum (ex: Brasil)
    rfidNumInicial: 1,
    rfidDigitos: 12,
  });
  const setSeq = useCallback(
    <K extends keyof typeof seqConfig>(field: K, value: (typeof seqConfig)[K]) =>
      setSeqConfig((prev) => ({ ...prev, [field]: value })),
    [setSeqConfig]
  );

  // ── Sequence generation helper ──
  const generateSequence = useCallback(() => {
    const qty = parseInt(formData.quantidade_cabecas);
    if (!qty || qty < 1) {
      toast.error('Defina a quantidade de cabeças (Etapa 2) antes de gerar a sequência.');
      return;
    }
    const {
      prefixo,
      sufixo,
      digitos,
      numInicial,
      sexoPadrao,
      pesoPadrao,
      gerarRfid,
      rfidPrefixo,
      rfidNumInicial,
      rfidDigitos,
    } = seqConfig;
    const animals: GridAnimal[] = Array.from({ length: qty }, (_, i) => {
      const brinco = `${prefixo}${String(numInicial + i).padStart(digitos, '0')}${sufixo}`;
      const rfid = gerarRfid
        ? `${rfidPrefixo}${String(rfidNumInicial + i).padStart(rfidDigitos, '0')}`
        : '';
      return {
        brinco,
        rfid,
        sexo: sexoPadrao,
        peso: pesoPadrao,
      };
    });
    setFormData((prev) => ({ ...prev, animais_grid: animals }));
    toast.success(`✅ ${qty} brincos gerados automaticamente!`);
  }, [formData.quantidade_cabecas, seqConfig]);

  // ── Mass-fill helpers ──
  const massSetSexo = useCallback((sexo: string) => {
    setFormData((prev) => ({
      ...prev,
      animais_grid: prev.animais_grid.map((a) => ({ ...a, sexo })),
    }));
  }, []);

  const massSetPeso = useCallback((peso: string) => {
    setFormData((prev) => ({
      ...prev,
      animais_grid: prev.animais_grid.map((a) => ({ ...a, peso })),
    }));
  }, []);

  const [massWeightInput, setMassWeightInput] = useState('');

  // Derived preview of sequence
  const seqPreview = useMemo(() => {
    const qty = parseInt(formData.quantidade_cabecas) || 0;
    if (!qty) {
      return null;
    }
    const {
      prefixo,
      sufixo,
      digitos,
      numInicial,
      gerarRfid,
      rfidPrefixo,
      rfidNumInicial,
      rfidDigitos,
    } = seqConfig;

    const getLabel = (offset: number) => {
      const b = `${prefixo}${String(numInicial + offset).padStart(digitos, '0')}${sufixo}`;
      if (gerarRfid) {
        const r = `${rfidPrefixo}${String(rfidNumInicial + offset).padStart(rfidDigitos, '0')}`;
        return `${b} (${r})`;
      }
      return b;
    };

    const first = getLabel(0);
    const second = qty > 1 ? getLabel(1) : null;
    const last = qty > 2 ? getLabel(qty - 1) : null;
    return { first, second, last, qty };
  }, [formData.quantidade_cabecas, seqConfig]);

  // Remote data
  const [fornecedores, setFornecedores] = useState<any[]>([]);
  // COM-18 item 5: retenção de Funrural/SENAR configurável (Configuração fiscal) na compra de produtor PF
  const { config: configFiscal } = useConfigFiscal();
  const [fornFunrural, setFornFunrural] = useState<{
    produtor_rural?: boolean;
    tipo_pessoa?: string;
    funrural_retem?: boolean | null;
  } | null>(null);
  const [naoReter, setNaoReter] = useState(false);
  const [motivoNaoReter, setMotivoNaoReter] = useState('');
  const [fazendas, setFazendas] = useState<any[]>([]);
  const [lotes, setLotes] = useState<any[]>([]);
  const [fornSearch, setFornSearch] = useState('');
  const [showFornDrop, setShowFornDrop] = useState(false);
  const [loteSearch, setLoteSearch] = useState('');
  const [showLoteDrop, setShowLoteDrop] = useState(false);
  const { confirm } = useConfirm();

  // Cadastro rápido de fornecedor (sem sair da compra)
  const [novoForn, setNovoForn] = useState<{
    aberto: boolean;
    nome: string;
    documento: string;
    telefone: string;
    salvando: boolean;
    /** Produtor rural pessoa física (só vale com CPF): liga a retenção de Funrural na compra. */
    produtor?: boolean;
  }>({ aberto: false, nome: '', documento: '', telefone: '', salvando: false });

  // Edição: com animais/contas já gerados, quantidade/valores/NF/fornecedor ficam travados.
  const [vinculos, setVinculos] = useState({ animais: 0, contas: 0, carregado: true });

  const set = useCallback(
    <K extends keyof typeof INITIAL_FORM>(field: K, value: (typeof INITIAL_FORM)[K]) =>
      setFormData((prev) => ({ ...prev, [field]: value })),
    []
  );

  // ── Reset on open ── (ajuste de estado durante a renderização, sem efeito: ao abrir/trocar de compra)
  const resetKey = isOpen ? (initialData?.id ?? 'novo') : null;
  const [lastResetKey, setLastResetKey] = useState<string | null>(null);
  if (lastResetKey !== resetKey) {
    setLastResetKey(resetKey);
    if (resetKey) {
      setActiveEtapa('negociacao');
    }
    if (resetKey && initialData) {
      const d = initialData;
      setFormData({
        ...INITIAL_FORM,
        fornecedor_id: d.fornecedor_id || '',
        fornecedor_nome: d.parceiro?.nome || '',
        data_compra: d.data_compra || INITIAL_FORM.data_compra,
        nota_fiscal: d.nota_fiscal || '',
        gta_numero: d.gta_numero || '',
        gta_serie: d.gta_serie || '',
        gta_emissao: d.gta_emissao || '',
        gta_validade: d.gta_validade || '',
        municipio_origem: d.municipio_origem || '',
        uf_origem: d.uf_origem || '',
        nome_corretor: d.nome_corretor || '',
        comissao_corretor: d.comissao_corretor ? String(d.comissao_corretor) : '',
        observacoes: d.observacoes || '',
        quantidade_cabecas: d.quantidade_cabecas ? String(d.quantidade_cabecas) : '',
        peso_total_kg: d.peso_total_kg ? String(d.peso_total_kg) : '',
        preco_arroba: d.preco_arroba ? String(d.preco_arroba) : '',
        // Compra já gravada: o valor é o que está no banco (não recalcula a partir do preço).
        forma_negociacao: 'TOTAL',
        valor_total: d.valor_total ? String(d.valor_total) : '',
        valor_desconto: d.valor_desconto ? String(d.valor_desconto) : '',
        integracao_financeira: d.integracao_financeira || 'new',
        forma_pagamento: d.forma_pagamento || 'prazo',
        valor_entrada: d.valor_entrada ? String(d.valor_entrada) : '',
        num_parcelas: d.num_parcelas ? String(d.num_parcelas) : '1',
        intervalo_parcelas_dias: d.intervalo_parcelas_dias
          ? String(d.intervalo_parcelas_dias)
          : '30',
        data_primeiro_vencimento: d.data_primeiro_vencimento || '',
        fazenda_destino_id: d.fazenda_destino_id || '',
        fazenda_destino_nome: '',
        lote_destino_id: '',
        lote_destino_nome: '',
        data_chegada: d.data_chegada || '',
        data_pesagem: d.data_pesagem || '',
        raca_predominante: d.raca_predominante || '',
        categoria_predominante: d.categoria_predominante || '',
        finalidade: d.finalidade || '',
        transportadora: d.transportadora || '',
        motorista: d.motorista || '',
        placa_veiculo: d.placa_veiculo || '',
        valor_frete: d.valor_frete ? String(d.valor_frete) : '',
        frete_por_conta: d.frete_por_conta || 'CIF',
        exige_quarentena: d.exige_quarentena ?? false,
        dias_quarentena: d.dias_quarentena ? String(d.dias_quarentena) : '14',
        desm_mode: 'media',
        animais_grid: [],
        qtd_castrados: '',
      });
      setFornSearch(d.parceiro?.nome || '');
      setVinculos({ animais: 0, contas: 0, carregado: false });
      setNovoForn({ aberto: false, nome: '', documento: '', telefone: '', salvando: false });
    } else if (resetKey) {
      setFormData({ ...INITIAL_FORM });
      setFornSearch('');
      setLoteSearch('');
      setVinculos({ animais: 0, contas: 0, carregado: true });
      setNovoForn({ aberto: false, nome: '', documento: '', telefone: '', salvando: false });
    }
  }

  // CPA-08: notas de entrada do fornecedor, para vincular quando a NF já foi lançada
  const [notasCarregadas, setNotasCarregadas] = useState<{
    fornecedorId: string;
    itens: {
      id: string;
      numero_nota: string;
      data_emissao: string | null;
      valor_liquido: number | null;
    }[];
  }>({ fornecedorId: '', itens: [] });
  useEffect(() => {
    if (
      formData.integracao_financeira !== 'existing' ||
      !formData.fornecedor_id ||
      !activeTenantId
    ) {
      return;
    }
    let vivo = true;
    const fornecedorId = formData.fornecedor_id;
    supabase
      .from('notas_entrada')
      .select('id, numero_nota, data_emissao, valor_liquido')
      .eq('tenant_id', activeTenantId)
      .eq('fornecedor_id', fornecedorId)
      .order('data_emissao', { ascending: false })
      .limit(100)
      .then(({ data }) => {
        if (vivo) {
          setNotasCarregadas({
            fornecedorId,
            itens: (data as typeof notasCarregadas.itens) ?? [],
          });
        }
      });
    return () => {
      vivo = false;
    };
  }, [formData.integracao_financeira, formData.fornecedor_id, activeTenantId]);
  const notasExistentes =
    formData.integracao_financeira === 'existing' &&
    notasCarregadas.fornecedorId === formData.fornecedor_id
      ? notasCarregadas.itens
      : [];

  // ── Load remote data ──
  useEffect(() => {
    if (!isOpen || !activeTenantId) {
      return;
    }

    supabase
      .from('parceiros')
      .select('id, nome, fantasia')
      .eq('tenant_id', activeTenantId)
      .eq('is_supplier', true)
      .order('nome')
      .then(({ data, error }) => {
        if (error) {
          toast.error(`Não foi possível carregar os fornecedores: ${error.message}`, {
            id: 'compra-forn-err',
          });
        }
        setFornecedores(data || []);
      });

    supabase
      .from('fazendas')
      .select('id, nome')
      .eq('tenant_id', activeTenantId)
      .order('nome')
      .then(({ data, error }) => {
        if (error) {
          toast.error(`Não foi possível carregar as fazendas: ${error.message}`, {
            id: 'compra-faz-err',
          });
        }
        setFazendas(data || []);
      });

    // Todos os lotes do tenant (não excluídos); o filtro por fazenda de destino e por status
    // (só Ativo/Pendente recebem animais) é feito na lista exibida.
    supabase
      .from('lotes')
      .select('id, nome, fazenda_id, status')
      .eq('tenant_id', activeTenantId)
      .is('deleted_at', null)
      .order('nome')
      .then(({ data, error }) => {
        if (error) {
          toast.error(`Não foi possível carregar os lotes: ${error.message}`, {
            id: 'compra-lote-err',
          });
        }
        setLotes(data || []);
      });
  }, [isOpen, activeTenantId]);

  // Edição: conta animais e contas a pagar gerados pela compra (decide o que pode ser editado).
  const editId: string | undefined = isOpen ? initialData?.id : undefined;
  useEffect(() => {
    if (!editId || !activeTenantId) {
      return;
    }
    let cancelado = false;
    Promise.all([
      supabase
        .from('animais')
        .select('id', { count: 'exact', head: true })
        .eq('tenant_id', activeTenantId)
        .eq('lote_compra_id', editId)
        .is('deleted_at', null),
      supabase
        .from('contas_pagar')
        .select('id', { count: 'exact', head: true })
        .eq('tenant_id', activeTenantId)
        .eq('compra_id', editId),
    ]).then(([a, c]) => {
      if (cancelado) {
        return;
      }
      if (a.error || c.error) {
        // Sem conseguir contar, continua travado (mais seguro).
        setVinculos({ animais: 1, contas: 0, carregado: true });
        return;
      }
      setVinculos({ animais: a.count || 0, contas: c.count || 0, carregado: true });
    });
    return () => {
      cancelado = true;
    };
  }, [editId, activeTenantId]);

  // ── Computed / derived ──
  const filteredForn = useMemo(
    () =>
      fornecedores.filter((f) =>
        `${f.nome} ${f.fantasia || ''}`.toLowerCase().includes(fornSearch.toLowerCase())
      ),
    [fornecedores, fornSearch]
  );

  // Lote destino: só Ativo/Pendente (Finalizado/Arquivado não recebem animais) e da fazenda de
  // destino escolhida (o banco move o animal para a fazenda do lote).
  const filteredLotes = useMemo(
    () =>
      lotes.filter(
        (l) =>
          loteAceitaAnimais(l.status) &&
          (!formData.fazenda_destino_id || l.fazenda_id === formData.fazenda_destino_id) &&
          l.nome?.toLowerCase().includes(loteSearch.toLowerCase())
      ),
    [lotes, loteSearch, formData.fazenda_destino_id]
  );

  // Edição com animais/contas já gerados: quantidade, valores, NF e fornecedor não mudam.
  const lockFin = !!initialData && (!vinculos.carregado || edicaoBloqueiaFinanceiro(vinculos));
  const compraConcluida = ['CONCLUIDO', 'CANCELADO'].includes(
    String(initialData?.status || '').toUpperCase()
  );
  // Status REAL com que os animais serão gravados (e o porquê) — o resumo da etapa 4 mostra isto.
  const statusInicial = descricaoStatusInicial(formData.exige_quarentena, formData.dias_quarentena);

  // ── Cadastro rápido de fornecedor ──
  const salvarNovoFornecedor = async () => {
    if (novoForn.salvando || !activeTenantId) {
      return;
    }
    const nome = novoForn.nome.trim();
    if (nome.length < 2) {
      toast.error('Informe o nome do fornecedor.');
      return;
    }
    const digitos = novoForn.documento.replace(/\D/g, '');
    if (digitos) {
      const ok =
        digitos.length === 11
          ? isValidCPF(digitos)
          : digitos.length === 14
            ? isValidCNPJ(digitos)
            : false;
      if (!ok) {
        toast.error('CPF/CNPJ inválido. Confira os dígitos ou deixe em branco.');
        return;
      }
    }
    const documento = digitos ? formatCpfCnpj(digitos) : null;
    setNovoForn((p) => ({ ...p, salvando: true }));
    try {
      // Mesmo documento já cadastrado no tenant: reaproveita (marca como fornecedor se preciso).
      if (documento) {
        const { data: existentes, error: exErr } = await supabase
          .from('parceiros')
          .select('id, nome, fantasia, is_supplier')
          .eq('tenant_id', activeTenantId)
          .in('cnpj_cpf', [documento, digitos])
          .limit(1);
        if (exErr) {
          throw exErr;
        }
        const ex = existentes?.[0];
        if (ex) {
          if (!ex.is_supplier) {
            const { error: upErr } = await supabase
              .from('parceiros')
              .update({ is_supplier: true })
              .eq('id', ex.id)
              .eq('tenant_id', activeTenantId);
            if (upErr) {
              throw upErr;
            }
          }
          setFornecedores((prev) =>
            prev.some((f) => f.id === ex.id)
              ? prev
              : [...prev, { id: ex.id, nome: ex.nome, fantasia: ex.fantasia }]
          );
          set('fornecedor_id', ex.id);
          set('fornecedor_nome', ex.nome);
          setFornSearch(ex.nome);
          setNovoForn({ aberto: false, nome: '', documento: '', telefone: '', salvando: false });
          toast.success(
            `Esse documento já estava cadastrado: "${ex.nome}" foi selecionado como fornecedor.`
          );
          return;
        }
      }
      const { data: criado, error } = await supabase
        .from('parceiros')
        .insert({
          tenant_id: activeTenantId,
          nome,
          cnpj_cpf: documento,
          telefone: novoForn.telefone.trim() || null,
          is_supplier: true,
          status: 'ATIVO',
          // PCT-18 (VIVO-11): o documento define o tipo de pessoa; CPF + produtor rural liga o Funrural (CPA-01)
          ...(digitos
            ? {
                tipo_pessoa: digitos.length === 11 ? 'PF' : 'PJ',
                produtor_rural: digitos.length === 11 && novoForn.produtor !== false,
              }
            : {}),
        })
        .select('id, nome, fantasia')
        .single();
      if (error) {
        throw error;
      }
      setFornecedores((prev) => [...prev, criado].sort((a, b) => a.nome.localeCompare(b.nome)));
      set('fornecedor_id', criado.id);
      set('fornecedor_nome', criado.nome);
      setFornSearch(criado.nome);
      setNovoForn({ aberto: false, nome: '', documento: '', telefone: '', salvando: false });
      toast.success('Fornecedor cadastrado e selecionado.');
    } catch (err: any) {
      setNovoForn((p) => ({ ...p, salvando: false }));
      toast.error(
        `Não foi possível cadastrar o fornecedor: ${err?.message || 'erro desconhecido'}`
      );
    }
  };

  const totalArrobas = useMemo(() => {
    const kg = parseFloat(formData.peso_total_kg);
    // Peso total é PESO VIVO: a conversão para arroba viva é 30 kg/@ (1 @ de
    // carcaça = 15 kg ≈ 30 kg vivos a 50% de rendimento). Dividir o peso vivo
    // por 15 dobrava as arrobas e distorcia o preço por arroba da compra.
    return kg > 0 ? kg / KG_POR_ARROBA_VIVA : null;
  }, [formData.peso_total_kg]);

  useEffect(() => {
    if (!activeTenantId || !formData.fornecedor_id) {
      queueMicrotask(() => setFornFunrural(null));
      return;
    }
    let vivo = true;
    supabase
      .from('parceiros')
      .select('produtor_rural, tipo_pessoa, funrural_retem')
      .eq('tenant_id', activeTenantId)
      .eq('id', formData.fornecedor_id)
      .maybeSingle()
      .then(({ data, error }) => {
        // coluna nova ainda não aplicada no banco: sem retenção
        if (vivo) {
          setFornFunrural(error ? null : data);
        }
      });
    return () => {
      vivo = false;
    };
  }, [activeTenantId, formData.fornecedor_id]);

  const retencaoFunrural = useMemo(
    () =>
      calcularRetencaoFunrural({
        config: configFiscal,
        fornecedor: fornFunrural,
        valorTotal: formData.valor_total,
        valorDesconto: formData.valor_desconto,
        gerarFinanceiro: formData.integracao_financeira === 'new',
      }),
    [
      configFiscal,
      fornFunrural,
      formData.valor_total,
      formData.valor_desconto,
      formData.integracao_financeira,
    ]
  );

  // Custo real de aquisição: frete só entra quando é FOB (em CIF o vendedor já o embute no preço).
  const custoTotal = useMemo(
    () => custoTotalAquisicao(formData),
    [
      formData.valor_total,
      formData.valor_frete,
      formData.frete_por_conta,
      formData.comissao_corretor,
      formData.valor_desconto,
    ]
  );

  const custoArroba = useMemo(() => {
    if (!totalArrobas || !formData.valor_total) {
      return null;
    }
    return custoTotal / totalArrobas;
  }, [totalArrobas, formData.valor_total, custoTotal]);

  const custoCabeca = useMemo(() => {
    const cabecas = parseInt(formData.quantidade_cabecas);
    if (!cabecas || !formData.valor_total) {
      return null;
    }
    return custoTotal / cabecas;
  }, [formData.quantidade_cabecas, formData.valor_total, custoTotal]);

  // Confronto entre o valor digitado e (preço/@ × arrobas): ajuda a pegar erro de digitação.
  const divergenciaValor = useMemo(() => {
    // Nas outras formas o total é calculado do preço: não há o que confrontar.
    if (formData.forma_negociacao !== 'TOTAL') {
      return null;
    }
    const preco = parseFloat(formData.preco_arroba);
    const total = parseFloat(formData.valor_total);
    if (!preco || !total || !totalArrobas) {
      return null;
    }
    const esperado = preco * totalArrobas;
    const diffPct = Math.abs(total - esperado) / esperado;
    return diffPct > 0.05 ? { esperado, diffPct } : null;
  }, [formData.forma_negociacao, formData.preco_arroba, formData.valor_total, totalArrobas]);

  // Valor do lote calculado do preço combinado (por @, por kg ou por cabeça). Antes o preço/@
  // era só informativo e o comprador fazia a conta por fora. Ajuste de estado durante a
  // renderização (sem efeito): roda só quando o valor calculado muda.
  const valorNegociado = valorPelaNegociacao(formData.forma_negociacao, formData.preco_arroba, {
    cabecas: formData.quantidade_cabecas,
    pesoKg: formData.peso_total_kg,
  });
  const valorNegociadoTxt = valorNegociado === null ? null : String(valorNegociado);
  if (valorNegociadoTxt !== null && formData.valor_total !== valorNegociadoTxt) {
    setFormData((prev) => ({ ...prev, valor_total: valorNegociadoTxt }));
  }

  const pesoMedio = useMemo(() => {
    const kg = parseFloat(formData.peso_total_kg);
    const cab = parseInt(formData.quantidade_cabecas);
    if (!kg || !cab) {
      return null;
    }
    return kg / cab;
  }, [formData.peso_total_kg, formData.quantidade_cabecas]);

  // GTA validation
  const gtaVencida = useMemo(() => {
    if (!formData.gta_validade) {
      return false;
    }
    // A GTA precisa estar válida na chegada dos animais (ou hoje, se a chegada não foi informada).
    const referencia = formData.data_chegada || (initialData ? formData.data_compra : todayISO());
    return formData.gta_validade < referencia;
  }, [formData.gta_validade, formData.data_chegada, formData.data_compra, initialData]);

  // Completion checks
  const isNegociacaoDone = !!formData.fornecedor_id && !!formData.data_compra;
  const isFinanceiroDone = !!formData.quantidade_cabecas && !!formData.valor_total;
  const isDestinoDone = !!formData.fazenda_destino_id;

  const etapaIndex = ETAPAS.findIndex((e) => e.id === activeEtapa);
  const isLastEtapa = modoRapido || etapaIndex === ETAPAS.length - 1;

  const handleNext = () => {
    if (isLastEtapa) {
      return;
    }
    // Valida só o que já foi preenchido até a etapa atual (inclusive) — erros de etapas futuras não bloqueiam.
    const erro = validarCompra(formData);
    if (erro && ETAPAS.findIndex((e) => e.id === erro.etapa) <= etapaIndex) {
      showValidationAlert(erro.mensagem);
      setActiveEtapa(erro.etapa);
      return;
    }
    setActiveEtapa(ETAPAS[etapaIndex + 1].id);
  };

  // ── Submit ──
  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (saving) {
      return;
    } // evita duplo envio (duplo clique / Enter repetido)

    const erro = validarCompra(formData);
    if (erro) {
      showValidationAlert(erro.mensagem);
      setActiveEtapa(erro.etapa);
      return;
    }

    const qty = parseInt(formData.quantidade_cabecas) || 0;
    const isEdit = !!initialData?.id;

    // ── Pré-validações da entrada dos animais (antes de gravar QUALQUER coisa) ──
    let gridRows: GridAnimal[] = [];
    if (!isEdit) {
      const erroEntrada = validarEntradaAnimais(formData);
      if (erroEntrada) {
        showValidationAlert(erroEntrada.mensagem);
        setActiveEtapa(erroEntrada.etapa);
        return;
      }
      if (formData.desm_mode === 'grid') {
        gridRows = formData.animais_grid.filter((a) => a.brinco.trim());
        // Soma dos pesos individuais x balança: diferença grande costuma ser erro de digitação.
        const div = divergenciaPesoGrid(gridRows, formData.peso_total_kg);
        if (div && Math.abs(div.diffPct) > 10) {
          const seguir = await confirm({
            title: 'Pesos não batem com a balança',
            description: `A soma dos pesos individuais (${div.somaKg.toLocaleString('pt-BR')} kg) difere ${Math.abs(div.diffPct).toLocaleString('pt-BR')}% do peso total da balança (${(parseFloat(formData.peso_total_kg) || 0).toLocaleString('pt-BR')} kg). Registrar assim mesmo?`,
            confirmText: 'Registrar assim mesmo',
            cancelText: 'Revisar pesos',
            variant: 'warning',
          });
          if (!seguir) {
            setActiveEtapa('desmembramento');
            return;
          }
        }
      }
    }

    setSaving(true);
    try {
      const nf = formData.nota_fiscal.trim() || null;

      // NF duplicada para o mesmo fornecedor (compra ou nota de entrada).
      // Na edição com animais/contas a NF fica travada: não há o que conferir.
      if (nf && !(isEdit && lockFin)) {
        let dupQ = supabase
          .from('lotes_compra')
          .select('id')
          .eq('tenant_id', activeTenantId)
          .eq('fornecedor_id', formData.fornecedor_id)
          .eq('nota_fiscal', nf)
          .limit(1);
        if (isEdit) {
          dupQ = dupQ.neq('id', initialData.id);
        }
        const { data: dupLote, error: dupErr } = await dupQ;
        if (dupErr) {
          throw dupErr;
        }
        if (dupLote && dupLote.length > 0) {
          showValidationAlert(`Já existe uma compra com a NF ${nf} para este fornecedor.`);
          setActiveEtapa('negociacao');
          return;
        }
        if (
          !isEdit &&
          formData.integracao_financeira === 'existing' &&
          !formData.nota_existente_id
        ) {
          showValidationAlert(
            'Escolha a nota de entrada já lançada deste fornecedor (etapa Peso & Financeiro).'
          );
          setActiveEtapa('financeiro');
          return;
        }
        if (!isEdit && formData.integracao_financeira !== 'existing') {
          const { data: dupNf, error: dupNfErr } = await supabase
            .from('notas_entrada')
            .select('id')
            .eq('tenant_id', activeTenantId)
            .eq('fornecedor_id', formData.fornecedor_id)
            .eq('numero_nota', nf)
            .limit(1);
          if (dupNfErr) {
            throw dupNfErr;
          }
          if (dupNf && dupNf.length > 0) {
            showValidationAlert(
              `A NF ${nf} deste fornecedor já foi lançada em Notas de Entrada. Marque "NF já lançada — não gerar duplicata" ou corrija o número.`
            );
            setActiveEtapa('financeiro');
            return;
          }
        }
      }

      // Brincos em uso na fazenda de destino (índice único do rebanho vivo, por fazenda)
      if (!isEdit && formData.desm_mode === 'grid') {
        const existentes = await brincosJaExistentes(
          activeTenantId!,
          formData.fazenda_destino_id || activeFarmId || null,
          gridRows.map((a) => a.brinco.trim())
        );
        if (existentes.length > 0) {
          showValidationAlert(
            `Estes brincos já são de animais vivos na fazenda de destino: ${existentes.slice(0, 5).join(', ')}${existentes.length > 5 ? '…' : ''}.`
          );
          setActiveEtapa('desmembramento');
          return;
        }
      }

      const totalKg = parseFloat(formData.peso_total_kg) || null;
      const arrobas = totalKg ? totalKg / KG_POR_ARROBA_VIVA : null;

      const payload: Record<string, any> = {
        tenant_id: activeTenantId,
        fazenda_id: activeFarmId || null,
        fornecedor_id: formData.fornecedor_id || null,
        data_compra: formData.data_compra,
        data_chegada: formData.data_chegada || null,
        data_pesagem: formData.data_pesagem || null,
        nota_fiscal: nf,
        gta_numero: formData.gta_numero.trim() || null,
        gta_serie: formData.gta_serie.trim() || null,
        gta_emissao: formData.gta_emissao || null,
        gta_validade: formData.gta_validade || null,
        municipio_origem: formData.municipio_origem.trim() || null,
        uf_origem: formData.uf_origem || null,
        nome_corretor: formData.nome_corretor.trim() || null,
        comissao_corretor: parseFloat(formData.comissao_corretor) || 0,
        observacoes: formData.observacoes.trim() || null,
        quantidade_cabecas: qty,
        valor_total: parseFloat(formData.valor_total) || 0,
        valor_desconto: parseFloat(formData.valor_desconto) || 0,
        peso_total_kg: totalKg,
        peso_medio_kg: pesoMedio,
        // Gravado sempre em R$/@ viva: o preço digitado quando a negociação é por @ (ou a
        // referência do valor fechado); nas outras formas, o equivalente do valor do lote.
        preco_arroba:
          formData.forma_negociacao === 'ARROBA' || formData.forma_negociacao === 'TOTAL'
            ? parseFloat(formData.preco_arroba) ||
              precoArrobaEquivalente(formData.valor_total, totalKg)
            : precoArrobaEquivalente(formData.valor_total, totalKg),
        total_arrobas: arrobas,
        fazenda_destino_id: formData.fazenda_destino_id || null,
        raca_predominante: formData.raca_predominante || null,
        categoria_predominante: formData.categoria_predominante || null,
        finalidade: formData.finalidade || null,
        transportadora: formData.transportadora.trim() || null,
        motorista: formData.motorista.trim() || null,
        placa_veiculo: formData.placa_veiculo.trim() || null,
        valor_frete: parseFloat(formData.valor_frete) || null,
        frete_por_conta: formData.frete_por_conta,
        exige_quarentena: formData.exige_quarentena,
        dias_quarentena: formData.exige_quarentena
          ? parseInt(formData.dias_quarentena) || 14
          : null,
      };

      if (isEdit) {
        // Edição NÃO altera o status (ciclo é controlado pelas ações da linha), nem o financeiro/animais já gerados.
        // Com animais/contas já gerados só observação, transporte, GTA e previsão de chegada mudam:
        // quantidade/valores/NF/fornecedor desacoplariam animais, contas a pagar e nota de entrada.
        const payloadEdicao: Record<string, any> = lockFin
          ? {
              observacoes: payload.observacoes,
              transportadora: payload.transportadora,
              motorista: payload.motorista,
              placa_veiculo: payload.placa_veiculo,
              gta_numero: payload.gta_numero,
              gta_serie: payload.gta_serie,
              gta_emissao: payload.gta_emissao,
              gta_validade: payload.gta_validade,
              municipio_origem: payload.municipio_origem,
              uf_origem: payload.uf_origem,
              nome_corretor: payload.nome_corretor,
              exige_quarentena: payload.exige_quarentena,
              dias_quarentena: payload.dias_quarentena,
              // Compra já concluída: a data de chegada real não é mais "previsão" — não mexe.
              ...(compraConcluida ? {} : { data_chegada: payload.data_chegada }),
            }
          : payload;
        const { error } = await supabase
          .from('lotes_compra')
          .update(payloadEdicao)
          .eq('id', initialData.id)
          .eq('tenant_id', activeTenantId);
        if (error) {
          throw error;
        }
        toast.success('✅ Compra atualizada.');
        onSubmit(payloadEdicao);
        return;
      }

      // ── CRIAÇÃO: uma única chamada transacional no servidor (lote + animais + nota + contas) ──
      // Se qualquer parte falhar (brinco duplicado, período contábil fechado, perda de rede...),
      // o banco desfaz tudo: não sobra lote, animal, nota nem conta órfã.
      const gerarFinanceiro = formData.integracao_financeira === 'new';
      if (retencaoFunrural.valor > 0 && naoReter && motivoNaoReter.trim().length < 5) {
        toast.error('Informe o motivo (mínimo 5 letras) para não reter o Funrural nesta compra.');
        setSaving(false);
        return;
      }
      const loteCompraId = crypto.randomUUID(); // o id nomeia os brincos provisórios e as parcelas
      const fazendaId = formData.fazenda_destino_id || activeFarmId || null;
      const loteId = formData.lote_destino_id || null;
      const valorPorCabeca = custoCabeca ? Math.round(custoCabeca * 100) / 100 : null;
      // Animais ainda nao chegaram (compra nasce PENDENTE): QUARENTENA ate a chegada (rpc_concluir_compra_animais).
      const statusAnimal = STATUS_INICIAL_ANIMAL_COMPRA;
      // Idade média informada → nascimento estimado. Com idade, a categoria sai da mesma regra
      // do cadastro (sexo + idade + peso); sem idade, usa a predominante trocada pelo sexo
      // (antes toda fêmea de um lote "Garrote" era gravada como Garrote).
      const idadeMeses = parseInt(formData.idade_media_meses) || 0;
      const nascimento = nascimentoEstimado(formData.data_compra, idadeMeses);
      const categoriaDe = (
        sexo: string | null | undefined,
        peso: number | null,
        castrado = false
      ) => {
        const s = String(sexo || '').toUpperCase();
        if (nascimento && (s === 'M' || s === 'F')) {
          const calc = calculateAnimalCategory(s, peso || 0, idadeMeses, limitesCategoria, {
            finalidade: formData.finalidade,
            castrado,
          });
          if (calc && calc !== 'N/I') {
            return calc;
          }
        }
        return categoriaDoAnimalComprado(formData.categoria_predominante, s);
      };
      const base = {
        fazenda_id: fazendaId,
        lote_id: loteId,
        raca: formData.raca_predominante || null,
        data_nascimento: nascimento,
        data_nascimento_estimada: nascimento ? true : null,
        finalidade: formData.finalidade || null,
        valor_compra: valorPorCabeca,
        origem: 'COMPRA',
        status: statusAnimal,
      };
      const distSexo = distribuirSexo(qty, formData.qtd_machos, formData.qtd_femeas);
      const sexosLoteFechado: ('M' | 'F')[] = distSexo.ok ? distSexo.sexos : [];
      // CPA-03: por kg/@ o custo de cada animal acompanha o peso dele (no mais, igual).
      const custosGrade =
        formData.desm_mode === 'grid'
          ? ratearCustoPorAnimal(
              custoTotal,
              gridRows.map((a) => parseFloat(a.peso) || 0),
              formData.forma_negociacao
            )
          : [];
      // Lote fechado: os primeiros N machos são os castrados informados.
      const qtdCastrados = parseInt(formData.qtd_castrados) || 0;
      const animaisPayload =
        formData.desm_mode === 'grid'
          ? gridRows.map((a, i) => ({
              ...base,
              valor_compra: custosGrade[i] ?? valorPorCabeca,
              brinco: a.brinco.trim(),
              brinco_eletronico: a.rfid.trim() || null,
              sexo: a.sexo || null,
              castrado: a.sexo === 'M' && !!a.castrado,
              categoria: categoriaDe(
                a.sexo,
                parseFloat(a.peso) || pesoMedio || null,
                a.sexo === 'M' && !!a.castrado
              ),
              peso_inicial: parseFloat(a.peso) || pesoMedio || null,
              peso_atual: parseFloat(a.peso) || pesoMedio || null,
            }))
          : Array.from({ length: qty }, (_, i) => ({
              ...base,
              brinco: `COMPRA-${loteCompraId.slice(0, 8).toUpperCase()}-${String(i + 1).padStart(3, '0')}`,
              // validarEntradaAnimais já garantiu machos + fêmeas = quantidade
              sexo: sexosLoteFechado[i],
              castrado: sexosLoteFechado[i] === 'M' && i < qtdCastrados,
              categoria: categoriaDe(
                sexosLoteFechado[i],
                pesoMedio || null,
                sexosLoteFechado[i] === 'M' && i < qtdCastrados
              ),
              peso_inicial: pesoMedio || null,
              peso_atual: pesoMedio || null,
            }));

      const valorBrutoNota = parseFloat(formData.valor_total) || 0;
      const notaPayload =
        formData.integracao_financeira === 'existing' && formData.nota_existente_id
          ? { nota_existente_id: formData.nota_existente_id }
          : nf && gerarFinanceiro
            ? {
                fazenda_id: fazendaId,
                fornecedor_id: formData.fornecedor_id,
                numero_nota: nf,
                serie: formData.nota_serie.trim() || null,
                tipo_documento: formData.nota_tipo_documento || null,
                chave_acesso: formData.nota_chave.replace(/\D/g, '') || null,
                data_emissao: formData.data_compra,
                // previsão de chegada no futuro ainda não é entrada
                data_entrada:
                  formData.data_chegada && formData.data_chegada <= todayISO()
                    ? formData.data_chegada
                    : formData.data_compra,
                // o servidor recalcula o líquido (bruto − desconto); aqui vai só o bruto
                valor_total: valorBrutoNota,
                observacoes: '📦 [Origem: Pecuária / Recepção de Gado]',
              }
            : null;

      let contasPayload: Record<string, any>[] = [];
      if (gerarFinanceiro) {
        const contaFrete = gerarContaFrete(loteCompraId, nf, formData);
        const contaComissao = gerarContaComissao(loteCompraId, nf, formData);
        // CPA-09: frete FOB e comissão viram título a pagar, e o título precisa de um terceiro (para pagar e para o informe)
        if (contaFrete && !formData.transportadora.trim()) {
          showValidationAlert(
            'Informe a transportadora: o frete FOB gera um título a pagar e precisa de um terceiro. Se o frete for da frota própria, lance-o na Frota e deixe o valor do frete em branco aqui.'
          );
          setActiveEtapa('destino');
          return;
        }
        if (contaComissao && !formData.nome_corretor.trim()) {
          showValidationAlert(
            'Informe o corretor/leiloeiro: a comissão gera um título a pagar e precisa de um terceiro.'
          );
          setActiveEtapa('negociacao');
          return;
        }
        const parcelas = [
          ...gerarParcelasCompra(loteCompraId, nf, formData),
          ...(contaFrete ? [contaFrete] : []),
          ...(contaComissao ? [contaComissao] : []),
        ];
        // Frete e comissão: se a transportadora/corretor digitado já é um parceiro cadastrado
        // (mesmo nome), a conta nasce vinculada a ele. Sem cadastro, o nome fica na descrição.
        const nomesParceiros = [
          ...new Set(parcelas.map((x) => x.parceiroNome?.trim()).filter(Boolean) as string[]),
        ];
        const parceiroPorNome = new Map<string, string>();
        if (nomesParceiros.length > 0) {
          const { data: achados } = await supabase
            .from('parceiros')
            .select('id, nome')
            .eq('tenant_id', activeTenantId)
            .in('nome', nomesParceiros);
          (achados || []).forEach((x: { id: string; nome: string }) =>
            parceiroPorNome.set(x.nome.trim().toLowerCase(), x.id)
          );
        }
        // PCT-15 (VIVO-03): transportadora/corretor digitados e ainda não cadastrados viram parceiros (fornecedores),
        // para o título nascer com o terceiro (CPF/CNPJ completa-se depois no cadastro).
        for (const nome of nomesParceiros) {
          if (parceiroPorNome.has(nome.toLowerCase())) {
            continue;
          }
          const docBruto =
            nome === formData.transportadora.trim()
              ? formData.transportadora_doc
              : nome === formData.nome_corretor.trim()
                ? formData.corretor_doc
                : '';
          const docDigitos = String(docBruto || '').replace(/\D/g, '');
          const docValido = docDigitos.length > 0 && validarCpfCnpj(docDigitos) === null;
          const { data: novo } = await supabase
            .from('parceiros')
            .insert({
              tenant_id: activeTenantId,
              nome,
              is_supplier: true,
              status: 'ATIVO',
              ...(docValido ? { cnpj_cpf: formatCpfCnpj(docDigitos) } : {}),
            })
            .select('id')
            .single();
          if (novo?.id) {
            parceiroPorNome.set(nome.toLowerCase(), novo.id);
          }
        }
        const semTerceiro = parcelas.find(
          (p) =>
            p.semFornecedor && !parceiroPorNome.get((p.parceiroNome || '').trim().toLowerCase())
        );
        if (semTerceiro) {
          showValidationAlert(
            `Não foi possível cadastrar ${semTerceiro.parceiroNome || 'o terceiro'} como parceiro. Cadastre-o em Parceiros e tente de novo: o título de frete/comissão precisa de um fornecedor.`
          );
          return;
        }
        // O custo é da fazenda que recebe os animais (não da fazenda aberta na tela).
        contasPayload = parcelas.map((p) => ({
          fazenda_id: fazendaId,
          fornecedor_id: p.semFornecedor
            ? (parceiroPorNome.get((p.parceiroNome || '').trim().toLowerCase()) ?? null)
            : formData.fornecedor_id,
          descricao: p.descricao,
          valor_total: p.valor_total,
          data_vencimento: p.data_vencimento,
          parcela_num: p.parcela_num ?? null,
          parcela_total: p.parcela_total ?? null,
        }));
      }

      const { data: resultado, error: rpcErr } = await supabase.rpc(
        'rpc_registrar_compra_animais',
        {
          p_tenant_id: activeTenantId,
          p_lote: {
            ...payload,
            id: loteCompraId,
            status: 'PENDENTE',
            forma_negociacao: formData.forma_negociacao,
            preco_negociado: parseFloat(formData.preco_arroba) || null,
            base_peso:
              formData.forma_negociacao === 'ARROBA' || formData.forma_negociacao === 'KG'
                ? formData.base_peso
                : 'ORIGEM',
            quebra_combinada_pct:
              formData.base_peso === 'ORIGEM_COM_QUEBRA'
                ? parseFloat(formData.quebra_combinada_pct) || null
                : null,
            morte_por_conta: formData.morte_por_conta,
            funrural_zerar: retencaoFunrural.valor > 0 && naoReter,
            funrural_motivo: retencaoFunrural.valor > 0 && naoReter ? motivoNaoReter.trim() : null,
            integracao_financeira: formData.integracao_financeira,
            forma_pagamento: formData.forma_pagamento,
            valor_entrada: parseFloat(formData.valor_entrada) || null,
            num_parcelas: parseInt(formData.num_parcelas) || 1,
            intervalo_parcelas_dias: parseInt(formData.intervalo_parcelas_dias) || 30,
            data_primeiro_vencimento: formData.data_primeiro_vencimento || null,
          },
          p_animais: animaisPayload,
          p_nota: notaPayload,
          p_contas: contasPayload,
        }
      );
      if (rpcErr) {
        throw rpcErr;
      }

      const totalAnimais = resultado?.animais ?? animaisPayload.length;
      const totalParcelas = resultado?.contas ?? contasPayload.length;
      toast.success(
        `✅ Compra registrada: ${totalAnimais} animais${totalParcelas ? ` e ${totalParcelas} parcela(s) no Contas a Pagar` : ''}.`
      );
      onSubmit(payload);
    } catch (err: any) {
      toast.error(`❌ ${mensagemErroCompra(err)}${isEdit ? '' : ' Nada foi gravado.'}`, {
        duration: 8000,
      });
    } finally {
      setSaving(false);
    }
  };

  const loading = saving || externalLoading;

  // ── Helpers ──
  const fmt = (v: number | null) =>
    v !== null
      ? v.toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
      : '—';

  return (
    <SidePanel
      size="xlarge"
      isOpen={isOpen}
      onClose={onClose}
      onCancel={onClose}
      onSubmit={
        isLastEtapa
          ? handleSubmit
          : (e) => {
              e.preventDefault();
              handleNext();
            }
      }
      title={initialData ? 'Editar Compra de Animais' : 'Nova Compra de Animais'}
      subtitle={
        initialData
          ? `Editando lote — NF: ${initialData.nota_fiscal || 'sem NF'}`
          : 'Entrada de lote com rastreabilidade, financeiro e desmembramento.'
      }
      icon={Truck}
      loading={loading}
      submitLabel={
        isLastEtapa ? (initialData ? 'Salvar Alterações' : 'Registrar Compra') : 'Avançar →'
      }
    >
      <div
        ref={medirContainer}
        style={{ display: 'flex', gap: '24px', flexDirection: estreito ? 'column' : 'row' }}
      >
        {/* ── Stepper Lateral (no celular vira uma faixa acima do formulário) ── */}
        <div
          style={{
            width: estreito ? '100%' : '220px',
            flexShrink: 0,
            display: 'flex',
            flexDirection: estreito ? 'row' : 'column',
            flexWrap: estreito ? 'wrap' : 'nowrap',
            gap: '8px',
          }}
        >
          {!modoRapido &&
            ETAPAS.map((et) => {
              const isActive = activeEtapa === et.id;
              const isCompleted =
                et.id === 'negociacao'
                  ? isNegociacaoDone
                  : et.id === 'financeiro'
                    ? isFinanceiroDone
                    : et.id === 'destino'
                      ? isDestinoDone
                      : false;
              const Icon = et.icon;

              return (
                <button
                  key={et.id}
                  type="button"
                  onClick={() => setActiveEtapa(et.id)}
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: '12px',
                    padding: '12px',
                    borderRadius: '12px',
                    border: 'none',
                    background: isActive ? `${et.color}15` : 'transparent',
                    color: isActive ? et.color : 'hsl(var(--text-muted))',
                    cursor: 'pointer',
                    textAlign: 'left',
                    fontWeight: isActive ? 700 : 500,
                    transition: 'all 0.2s',
                    boxShadow: isActive ? `inset 3px 0 0 ${et.color}` : 'none',
                    width: estreito ? 'calc(50% - 4px)' : '100%',
                  }}
                >
                  <div
                    style={{
                      width: '32px',
                      height: '32px',
                      borderRadius: '8px',
                      flexShrink: 0,
                      background: isCompleted
                        ? et.color
                        : isActive
                          ? `${et.color}30`
                          : 'hsl(var(--bg-main))',
                      color: isCompleted ? '#fff' : isActive ? et.color : 'hsl(var(--text-muted))',
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'center',
                    }}
                  >
                    {isCompleted ? <CheckCircle2 size={16} /> : <Icon size={16} />}
                  </div>
                  <span style={{ fontSize: '13px', flex: 1, lineHeight: 1.3 }}>{et.label}</span>
                  {isActive && <ChevronRight size={14} opacity={0.5} />}
                </button>
              );
            })}

          {!initialData && (
            <button
              type="button"
              data-testid="alternar-entrada-rapida"
              onClick={() => setModoRapido((v) => !v)}
              style={{
                padding: '10px 12px',
                borderRadius: '12px',
                border: '1px dashed hsl(var(--border))',
                background: modoRapido ? 'hsl(var(--primary) / 0.1)' : 'transparent',
                color: 'hsl(var(--text-muted))',
                cursor: 'pointer',
                fontSize: '12px',
                fontWeight: 600,
                width: estreito ? '100%' : undefined,
              }}
            >
              {modoRapido ? '← Voltar ao passo a passo' : '⚡ Entrada rápida (tela única)'}
            </button>
          )}

          {/* ── Painel de métricas em tempo real ── */}
          {(custoCabeca || custoArroba) && (
            <div
              style={{
                marginTop: '12px',
                width: estreito ? '100%' : undefined,
                padding: '14px',
                borderRadius: '12px',
                background: 'hsl(var(--bg-card))',
                border: '1px solid hsl(var(--border))',
              }}
            >
              <div
                style={{
                  fontSize: '10px',
                  fontWeight: 700,
                  color: 'hsl(var(--text-muted))',
                  marginBottom: '10px',
                  textTransform: 'uppercase',
                  letterSpacing: '0.06em',
                }}
              >
                Custo Real do Lote
              </div>
              {custoCabeca && (
                <div style={{ marginBottom: '8px' }}>
                  <div style={{ fontSize: '10px', color: 'hsl(var(--text-muted))' }}>
                    Por cabeça
                  </div>
                  <div style={{ fontWeight: 800, fontSize: '16px', color: 'hsl(var(--brand))' }}>
                    R$ {fmt(custoCabeca)}
                  </div>
                </div>
              )}
              {custoArroba && (
                <div style={{ marginBottom: '8px' }}>
                  <div style={{ fontSize: '10px', color: 'hsl(var(--text-muted))' }}>
                    Por arroba (@)
                  </div>
                  <div style={{ fontWeight: 800, fontSize: '16px', color: 'hsl(131 41% 46%)' }}>
                    R$ {fmt(custoArroba)}
                  </div>
                </div>
              )}
              {pesoMedio && (
                <div>
                  <div style={{ fontSize: '10px', color: 'hsl(var(--text-muted))' }}>
                    Peso médio
                  </div>
                  <div
                    style={{ fontWeight: 700, fontSize: '14px', color: 'hsl(var(--text-main))' }}
                  >
                    {pesoMedio.toFixed(1)} kg
                  </div>
                </div>
              )}
            </div>
          )}
        </div>

        {/* ── Conteúdo Direito ── */}
        <div
          style={{
            flex: 1,
            minWidth: 0,
            background: 'hsl(var(--bg-card))',
            border: '1px solid hsl(var(--border))',
            borderRadius: '16px',
            padding: '24px',
          }}
        >
          {/* Cabeçalho da seção */}
          <div
            style={{
              marginBottom: '24px',
              paddingBottom: '16px',
              borderBottom: '1px solid hsl(var(--border))',
            }}
          >
            <h3 style={{ margin: '0 0 4px 0', fontSize: '17px', color: 'hsl(var(--text-main))' }}>
              {ETAPAS.find((e) => e.id === activeEtapa)?.label}
            </h3>
            <p style={{ margin: 0, fontSize: '13px', color: 'hsl(var(--text-muted))' }}>
              {ETAPAS.find((e) => e.id === activeEtapa)?.desc}
            </p>
          </div>

          {/* ══════════════════════════════════════════════════
              ETAPA 1 — Documento & Origem
          ══════════════════════════════════════════════════ */}
          {mostra('negociacao') && (
            <div
              className="animate-slide-up"
              style={{ display: 'flex', flexDirection: 'column', gap: '20px' }}
            >
              <div className="tauze-input-grid grid-col-2">
                {/* Fornecedor */}
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <User size={14} /> Fornecedor (Vendedor)
                  </label>
                  <div style={{ position: 'relative' }}>
                    <input
                      className="tauze-input"
                      type="text"
                      placeholder="Buscar fornecedor cadastrado..."
                      value={fornSearch}
                      onChange={(e) => {
                        setFornSearch(e.target.value);
                        set('fornecedor_id', '');
                        setShowFornDrop(true);
                      }}
                      onFocus={() => setShowFornDrop(true)}
                      onBlur={() => setTimeout(() => setShowFornDrop(false), 180)}
                      onKeyDown={(e) => {
                        if (e.key === 'Escape') {
                          setShowFornDrop(false);
                        }
                      }}
                      autoComplete="off"
                      disabled={lockFin}
                      title={
                        lockFin
                          ? 'O fornecedor não pode ser trocado: já há animais/contas gerados por esta compra. Cancele a compra e refaça.'
                          : undefined
                      }
                      style={{ paddingRight: '36px' }}
                    />
                    <Search
                      size={16}
                      style={{
                        position: 'absolute',
                        right: '12px',
                        top: '50%',
                        transform: 'translateY(-50%)',
                        color: 'hsl(var(--text-muted))',
                        pointerEvents: 'none',
                      }}
                    />
                    {showFornDrop && (
                      <div
                        style={{
                          position: 'absolute',
                          top: 'calc(100% + 4px)',
                          left: 0,
                          width: '100%',
                          maxHeight: '200px',
                          overflowY: 'auto',
                          background: 'hsl(var(--bg-card))',
                          border: '1px solid hsl(var(--border))',
                          borderRadius: '12px',
                          zIndex: 999,
                          boxShadow: '0 12px 40px rgba(0,0,0,0.2)',
                        }}
                      >
                        {filteredForn.length === 0 ? (
                          <div
                            style={{
                              padding: '14px',
                              color: 'hsl(var(--text-muted))',
                              fontSize: '13px',
                              textAlign: 'center',
                            }}
                          >
                            Nenhum fornecedor encontrado
                            {!lockFin && (
                              <button
                                type="button"
                                className="glass-btn secondary"
                                style={{ display: 'flex', margin: '8px auto 0', fontSize: '12px' }}
                                onMouseDown={(e) => e.preventDefault()}
                                onClick={() => {
                                  setNovoForn((p) => ({
                                    ...p,
                                    aberto: true,
                                    nome: p.nome || fornSearch.trim(),
                                  }));
                                  setShowFornDrop(false);
                                }}
                              >
                                <UserPlus size={13} /> Cadastrar fornecedor
                              </button>
                            )}
                          </div>
                        ) : (
                          filteredForn.map((f) => (
                            <div
                              key={f.id}
                              className="autocomplete-option"
                              onClick={() => {
                                set('fornecedor_id', f.id);
                                set('fornecedor_nome', f.nome);
                                setFornSearch(f.nome);
                                setShowFornDrop(false);
                              }}
                              style={{
                                padding: '10px 14px',
                                cursor: 'pointer',
                                fontSize: '13px',
                                fontWeight: 600,
                                color: 'hsl(var(--text-main))',
                                borderBottom: '1px solid hsl(var(--border) / 0.5)',
                              }}
                            >
                              {f.nome}
                              {f.fantasia && (
                                <span
                                  style={{
                                    fontSize: '11px',
                                    color: 'hsl(var(--text-muted))',
                                    marginLeft: '8px',
                                  }}
                                >
                                  ({f.fantasia})
                                </span>
                              )}
                            </div>
                          ))
                        )}
                      </div>
                    )}
                  </div>
                  {formData.fornecedor_id && (
                    <span
                      style={{
                        fontSize: '11px',
                        color: 'hsl(var(--brand))',
                        marginTop: '4px',
                        display: 'block',
                      }}
                    >
                      ✓ Fornecedor selecionado
                    </span>
                  )}
                  {!lockFin && !novoForn.aberto && (
                    <button
                      type="button"
                      onClick={() =>
                        setNovoForn((p) => ({
                          ...p,
                          aberto: true,
                          nome: p.nome || fornSearch.trim(),
                        }))
                      }
                      style={{
                        marginTop: '6px',
                        background: 'none',
                        border: 'none',
                        padding: 0,
                        cursor: 'pointer',
                        color: 'hsl(var(--brand))',
                        fontSize: '12px',
                        fontWeight: 700,
                        display: 'inline-flex',
                        alignItems: 'center',
                        gap: '4px',
                      }}
                    >
                      <UserPlus size={13} /> Cadastrar fornecedor
                    </button>
                  )}
                  {!lockFin && novoForn.aberto && (
                    <div
                      style={{
                        marginTop: '8px',
                        padding: '12px',
                        borderRadius: '12px',
                        background: 'hsl(var(--bg-main))',
                        border: '1px solid hsl(var(--border))',
                        display: 'flex',
                        flexDirection: 'column',
                        gap: '8px',
                      }}
                    >
                      <span style={{ fontWeight: 700, fontSize: '12px' }}>Novo fornecedor</span>
                      <input
                        type="text"
                        className="tauze-input"
                        placeholder="Nome / Razão social *"
                        value={novoForn.nome}
                        onChange={(e) => setNovoForn((p) => ({ ...p, nome: e.target.value }))}
                      />
                      <div className="tauze-input-grid grid-col-2">
                        <input
                          type="text"
                          className="tauze-input"
                          placeholder="CNPJ/CPF (opcional)"
                          value={novoForn.documento}
                          onChange={(e) =>
                            setNovoForn((p) => ({ ...p, documento: formatCpfCnpj(e.target.value) }))
                          }
                        />
                        <input
                          type="text"
                          className="tauze-input"
                          placeholder="Telefone (opcional)"
                          value={novoForn.telefone}
                          onChange={(e) => setNovoForn((p) => ({ ...p, telefone: e.target.value }))}
                        />
                      </div>
                      <span style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                        O CPF/CNPJ é necessário para o Funrural e para o LCDPR.
                      </span>
                      {novoForn.documento.replace(/\D/g, '').length === 11 && (
                        <label
                          style={{
                            display: 'flex',
                            gap: '8px',
                            alignItems: 'center',
                            fontSize: '12px',
                          }}
                        >
                          <input
                            type="checkbox"
                            checked={novoForn.produtor !== false}
                            onChange={(e) =>
                              setNovoForn((p) => ({ ...p, produtor: e.target.checked }))
                            }
                          />
                          Produtor rural pessoa física (a empresa retém o Funrural, se ligado na
                          Configuração fiscal)
                        </label>
                      )}
                      <div style={{ display: 'flex', gap: '8px', justifyContent: 'flex-end' }}>
                        <button
                          type="button"
                          className="glass-btn secondary"
                          style={{ fontSize: '12px' }}
                          disabled={novoForn.salvando}
                          onClick={() =>
                            setNovoForn({
                              aberto: false,
                              nome: '',
                              documento: '',
                              telefone: '',
                              salvando: false,
                            })
                          }
                        >
                          Cancelar
                        </button>
                        <button
                          type="button"
                          className="primary-btn"
                          style={{ fontSize: '12px' }}
                          disabled={novoForn.salvando}
                          onClick={salvarNovoFornecedor}
                        >
                          {novoForn.salvando ? 'Salvando...' : 'Salvar fornecedor'}
                        </button>
                      </div>
                    </div>
                  )}
                </div>

                {/* Data da Compra */}
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Calendar size={14} /> Data da Compra
                  </label>
                  <input
                    type="date"
                    className="tauze-input"
                    value={formData.data_compra}
                    max={todayISO()}
                    disabled={lockFin}
                    onChange={(e) => set('data_compra', e.target.value)}
                  />
                </div>

                {/* NF-e */}
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <FileDigit size={14} /> Nota Fiscal (NF-e)
                  </label>
                  <input
                    type="text"
                    className="tauze-input"
                    placeholder="Número da NF-e"
                    value={formData.nota_fiscal}
                    disabled={lockFin}
                    onChange={(e) => set('nota_fiscal', e.target.value)}
                  />
                </div>

                {/* CPA-08: documento da entrada (tipo, série e chave de acesso) */}
                {!initialData &&
                  formData.integracao_financeira === 'new' &&
                  formData.nota_fiscal.trim() && (
                    <>
                      <div className="tauze-field-group">
                        <label className="tauze-label">Tipo de documento</label>
                        <select
                          className="tauze-input"
                          value={formData.nota_tipo_documento}
                          onChange={(e) => set('nota_tipo_documento', e.target.value)}
                        >
                          <option value="">Selecione...</option>
                          <option value="NFE">NF-e</option>
                          <option value="NOTA_PRODUTOR">Nota de produtor rural</option>
                          <option value="SEM_NOTA">Sem nota</option>
                        </select>
                      </div>
                      <div className="tauze-field-group">
                        <label className="tauze-label">Série</label>
                        <input
                          type="text"
                          className="tauze-input"
                          placeholder="Ex: 1"
                          value={formData.nota_serie}
                          onChange={(e) => set('nota_serie', e.target.value)}
                        />
                      </div>
                      {formData.nota_tipo_documento === 'NFE' && (
                        <div className="tauze-field-group">
                          <label className="tauze-label">Chave de acesso (44 dígitos)</label>
                          <input
                            type="text"
                            inputMode="numeric"
                            className="tauze-input"
                            placeholder="Opcional; se informada, o dígito verificador é conferido"
                            value={formData.nota_chave}
                            maxLength={54}
                            onChange={(e) => set('nota_chave', e.target.value)}
                          />
                        </div>
                      )}
                    </>
                  )}

                {/* Previsão de chegada */}
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Calendar size={14} /> Previsão de Chegada
                  </label>
                  <input
                    type="date"
                    className="tauze-input"
                    value={formData.data_chegada}
                    disabled={compraConcluida}
                    onChange={(e) => set('data_chegada', e.target.value)}
                  />
                </div>
              </div>

              {/* ── GTA Expandida ── */}
              <div
                style={{
                  padding: '16px',
                  borderRadius: '12px',
                  background: 'hsl(var(--bg-main))',
                  border: '1px solid hsl(var(--border))',
                }}
              >
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: '8px',
                    marginBottom: '14px',
                  }}
                >
                  <ShieldCheck size={16} style={{ color: '#3b82f6' }} />
                  <span
                    style={{ fontWeight: 700, fontSize: '13px', color: 'hsl(var(--text-main))' }}
                  >
                    GTA — Guia de Trânsito Animal
                  </span>
                  {gtaVencida && (
                    <span
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        gap: '4px',
                        fontSize: '11px',
                        color: '#ef4444',
                        fontWeight: 700,
                        marginLeft: 'auto',
                      }}
                    >
                      <AlertTriangle size={12} /> GTA VENCIDA
                    </span>
                  )}
                </div>
                <div className="tauze-input-grid grid-col-3">
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Hash size={14} /> Número
                    </label>
                    <input
                      type="text"
                      className="tauze-input"
                      placeholder="Ex: 0012345"
                      value={formData.gta_numero}
                      onChange={(e) => set('gta_numero', e.target.value)}
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Hash size={14} /> Série
                    </label>
                    <input
                      type="text"
                      className="tauze-input"
                      placeholder="Ex: A"
                      value={formData.gta_serie}
                      onChange={(e) => set('gta_serie', e.target.value)}
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Calendar size={14} /> Emissão
                    </label>
                    <input
                      type="date"
                      className="tauze-input"
                      value={formData.gta_emissao}
                      onChange={(e) => set('gta_emissao', e.target.value)}
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Calendar size={14} /> Validade
                      {gtaVencida && (
                        <span style={{ color: '#ef4444', marginLeft: '4px' }}>(!)</span>
                      )}
                    </label>
                    <input
                      type="date"
                      className="tauze-input"
                      value={formData.gta_validade}
                      style={{ borderColor: gtaVencida ? '#ef4444' : undefined }}
                      onChange={(e) => set('gta_validade', e.target.value)}
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <MapPin size={14} /> Município de Origem
                    </label>
                    <input
                      type="text"
                      className="tauze-input"
                      placeholder="Ex: Araguaína"
                      value={formData.municipio_origem}
                      onChange={(e) => set('municipio_origem', e.target.value)}
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <MapPin size={14} /> UF de Origem
                    </label>
                    <select
                      className="tauze-input"
                      value={formData.uf_origem}
                      onChange={(e) => set('uf_origem', e.target.value)}
                    >
                      <option value="">Selecione...</option>
                      {UF_LIST.map((uf) => (
                        <option key={uf} value={uf}>
                          {uf}
                        </option>
                      ))}
                    </select>
                  </div>
                </div>
              </div>

              {/* Corretor */}
              <div className="tauze-input-grid grid-col-2">
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <User size={14} /> Nome do Corretor / Leiloeiro
                  </label>
                  <input
                    type="text"
                    className="tauze-input"
                    placeholder="Opcional"
                    value={formData.nome_corretor}
                    onChange={(e) => set('nome_corretor', e.target.value)}
                  />
                </div>
                <div className="tauze-field-group">
                  <label className="tauze-label">CPF/CNPJ do corretor</label>
                  <input
                    type="text"
                    className="tauze-input"
                    placeholder="Opcional (completa o cadastro)"
                    value={formData.corretor_doc}
                    onChange={(e) => set('corretor_doc', e.target.value)}
                  />
                </div>
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <DollarSign size={14} /> Comissão do Corretor (R$)
                  </label>
                  <input
                    type="number"
                    className="tauze-input"
                    placeholder="0,00"
                    min="0"
                    step="0.01"
                    value={formData.comissao_corretor}
                    disabled={lockFin}
                    onChange={(e) => set('comissao_corretor', e.target.value)}
                  />
                </div>
              </div>
            </div>
          )}

          {/* ══════════════════════════════════════════════════
              ETAPA 2 — Peso & Financeiro
          ══════════════════════════════════════════════════ */}
          {mostra('financeiro') && (
            <fieldset
              disabled={lockFin}
              className="animate-slide-up"
              style={{
                display: 'flex',
                flexDirection: 'column',
                gap: '20px',
                border: 0,
                padding: 0,
                margin: 0,
                minWidth: 0,
              }}
            >
              {lockFin && (
                <div
                  style={{
                    padding: '12px 14px',
                    borderRadius: '10px',
                    background: 'hsl(38 92% 50% / 0.1)',
                    border: '1px solid hsl(38 92% 50% / 0.3)',
                    fontSize: '12px',
                    lineHeight: 1.5,
                  }}
                >
                  <strong>Quantidade, valores, pagamento e NF estão travados.</strong> Esta compra
                  já gerou animais{vinculos.contas > 0 ? ' e contas a pagar' : ''}; alterar esses
                  dados os desvincularia. Para corrigir, cancele a compra e registre-a novamente.
                  Observações, transporte e GTA continuam editáveis.
                </div>
              )}
              {/* Peso & Quantidade */}
              <div
                style={{
                  padding: '16px',
                  borderRadius: '12px',
                  background: 'hsl(var(--bg-main))',
                  border: '1px solid hsl(var(--border))',
                }}
              >
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: '8px',
                    marginBottom: '14px',
                  }}
                >
                  <Scale size={16} style={{ color: '#10b981' }} />
                  <span
                    style={{ fontWeight: 700, fontSize: '13px', color: 'hsl(var(--text-main))' }}
                  >
                    Peso & Quantidade
                  </span>
                </div>
                <div className="tauze-input-grid grid-col-3">
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <ListOrdered size={14} /> Quantidade de Cabeças
                    </label>
                    <input
                      type="number"
                      className="tauze-input"
                      placeholder="Ex: 120"
                      min="1"
                      step="1"
                      value={formData.quantidade_cabecas}
                      disabled={!!initialData}
                      title={
                        initialData
                          ? 'A quantidade não pode ser alterada após o registro (os animais já foram cadastrados).'
                          : undefined
                      }
                      onChange={(e) => set('quantidade_cabecas', e.target.value)}
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Scale size={14} /> Peso Total Balança (kg)
                    </label>
                    <input
                      type="number"
                      className="tauze-input"
                      placeholder="Ex: 54000"
                      min="0"
                      step="0.001"
                      value={formData.peso_total_kg}
                      onChange={(e) => set('peso_total_kg', e.target.value)}
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Scale size={14} /> Peso Médio (calculado)
                    </label>
                    <div
                      style={{
                        padding: '10px 14px',
                        background: 'hsl(var(--bg-card))',
                        borderRadius: '10px',
                        border: '1px solid hsl(var(--border))',
                        fontWeight: 800,
                        fontSize: '18px',
                        color: pesoMedio ? 'hsl(var(--brand))' : 'hsl(var(--text-muted))',
                      }}
                    >
                      {pesoMedio ? `${pesoMedio.toFixed(1)} kg` : '— kg'}
                    </div>
                    {totalArrobas && (
                      <p
                        style={{
                          fontSize: '11px',
                          color: 'hsl(var(--text-muted))',
                          marginTop: '4px',
                        }}
                      >
                        ≈ {totalArrobas.toFixed(1)} @
                      </p>
                    )}
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Calendar size={14} /> Data da Pesagem
                    </label>
                    <input
                      type="date"
                      className="tauze-input"
                      value={formData.data_pesagem}
                      max={todayISO()}
                      onChange={(e) => set('data_pesagem', e.target.value)}
                    />
                  </div>
                </div>
              </div>

              {/* Valores */}
              <div
                style={{
                  padding: '16px',
                  borderRadius: '12px',
                  background: 'hsl(var(--bg-main))',
                  border: '1px solid hsl(var(--border))',
                }}
              >
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: '8px',
                    marginBottom: '14px',
                  }}
                >
                  <Banknote size={16} style={{ color: '#10b981' }} />
                  <span
                    style={{ fontWeight: 700, fontSize: '13px', color: 'hsl(var(--text-main))' }}
                  >
                    Valores do Negócio
                  </span>
                </div>
                <div
                  role="group"
                  aria-label="Forma de negociação"
                  style={{ display: 'flex', gap: '6px', flexWrap: 'wrap', marginBottom: '14px' }}
                >
                  {(Object.keys(FORMA_NEGOCIACAO_LABEL) as FormaNegociacao[]).map((f) => (
                    <button
                      key={f}
                      type="button"
                      disabled={lockFin}
                      aria-pressed={formData.forma_negociacao === f}
                      onClick={() => set('forma_negociacao', f)}
                      style={{
                        padding: '8px 12px',
                        borderRadius: '10px',
                        fontSize: '12px',
                        fontWeight: 700,
                        cursor: lockFin ? 'not-allowed' : 'pointer',
                        border: `1px solid ${formData.forma_negociacao === f ? 'hsl(var(--brand))' : 'hsl(var(--border))'}`,
                        background:
                          formData.forma_negociacao === f
                            ? 'hsl(var(--brand) / 0.12)'
                            : 'transparent',
                        color:
                          formData.forma_negociacao === f
                            ? 'hsl(var(--brand))'
                            : 'hsl(var(--text-main))',
                      }}
                    >
                      {FORMA_NEGOCIACAO_LABEL[f]}
                    </button>
                  ))}
                </div>
                <div className="tauze-input-grid grid-col-2">
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <DollarSign size={14} /> Valor Total do Lote (R$)
                    </label>
                    <input
                      type="number"
                      className="tauze-input"
                      placeholder="0,00"
                      min="0"
                      step="0.01"
                      value={formData.valor_total}
                      readOnly={formData.forma_negociacao !== 'TOTAL'}
                      onChange={(e) => set('valor_total', e.target.value)}
                    />
                    {formData.forma_negociacao !== 'TOTAL' && (
                      <p
                        style={{
                          fontSize: '11px',
                          color: 'hsl(var(--text-muted))',
                          marginTop: '4px',
                        }}
                      >
                        {valorNegociado === null
                          ? formData.forma_negociacao === 'CABECA'
                            ? 'Calculado do preço × cabeças: informe os dois.'
                            : 'Calculado do preço × peso de balança: informe os dois.'
                          : 'Calculado do preço combinado. Para digitar o valor, escolha "Valor fechado".'}
                      </p>
                    )}
                    {divergenciaValor && (
                      <p style={{ fontSize: '11px', color: '#f59e0b', marginTop: '4px' }}>
                        ⚠ Preço/@ × arrobas = R${' '}
                        {divergenciaValor.esperado.toLocaleString('pt-BR', {
                          minimumFractionDigits: 2,
                          maximumFractionDigits: 2,
                        })}{' '}
                        ({(divergenciaValor.diffPct * 100).toFixed(0)}% de diferença). Confira os
                        valores.
                      </p>
                    )}
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <DollarSign size={14} /> {PRECO_NEGOCIACAO_LABEL[formData.forma_negociacao]}
                    </label>
                    <input
                      type="number"
                      className="tauze-input"
                      placeholder="Ex: 295,00"
                      min="0"
                      step="0.01"
                      value={formData.preco_arroba}
                      onChange={(e) => set('preco_arroba', e.target.value)}
                    />
                    {(formData.forma_negociacao === 'ARROBA' ||
                      formData.forma_negociacao === 'TOTAL') && (
                      <ComparativoCepea
                        preco={Number(formData.preco_arroba)}
                        base="viva"
                        verbo="comprou"
                      />
                    )}
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <DollarSign size={14} /> Desconto Negociado (R$)
                    </label>
                    <input
                      type="number"
                      className="tauze-input"
                      placeholder="0,00"
                      min="0"
                      step="0.01"
                      value={formData.valor_desconto}
                      onChange={(e) => set('valor_desconto', e.target.value)}
                    />
                  </div>
                  {!initialData?.id && (
                    <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
                      <label className="tauze-label">Acerto do valor na chegada</label>
                      <div className="tauze-input-grid grid-col-2">
                        <select
                          className="tauze-input"
                          aria-label="Base do peso"
                          value={formData.base_peso}
                          onChange={(e) => set('base_peso', e.target.value as BasePeso)}
                        >
                          {(Object.keys(BASE_PESO_LABEL) as BasePeso[])
                            .filter(
                              (b) =>
                                b === 'ORIGEM' ||
                                formData.forma_negociacao === 'ARROBA' ||
                                formData.forma_negociacao === 'KG'
                            )
                            .map((b) => (
                              <option key={b} value={b}>
                                {BASE_PESO_LABEL[b]}
                              </option>
                            ))}
                        </select>
                        <select
                          className="tauze-input"
                          aria-label="Morte no transporte por conta de"
                          value={formData.morte_por_conta}
                          onChange={(e) =>
                            set('morte_por_conta', e.target.value as MorteTransportePor)
                          }
                        >
                          <option value="COMPRADOR">
                            Morte no transporte: por conta do comprador
                          </option>
                          <option value="VENDEDOR">
                            Morte no transporte: por conta do vendedor
                          </option>
                        </select>
                      </div>
                      {formData.base_peso === 'ORIGEM_COM_QUEBRA' && (
                        <input
                          type="number"
                          className="tauze-input"
                          style={{ marginTop: '8px' }}
                          placeholder="Quebra combinada (%) — ex.: 3"
                          min="0"
                          max="15"
                          step="0.1"
                          value={formData.quebra_combinada_pct}
                          onChange={(e) => set('quebra_combinada_pct', e.target.value)}
                        />
                      )}
                      <p
                        style={{
                          fontSize: '11px',
                          color: 'hsl(var(--text-muted))',
                          marginTop: '4px',
                        }}
                      >
                        {formData.base_peso === 'ORIGEM'
                          ? 'O valor fica como combinado. Se a morte for por conta do vendedor, o valor desce na chegada.'
                          : 'Na chegada, o valor e as parcelas ainda abertas do vendedor são recalculados pelo peso combinado.'}
                      </p>
                    </div>
                  )}
                  {retencaoFunrural.valor > 0 && (
                    <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
                      <label className="tauze-label">Funrural/SENAR retido do produtor</label>
                      <p style={{ fontSize: 12, margin: '0 0 6px' }}>
                        {naoReter
                          ? 'Sem retenção nesta compra.'
                          : `Retenção de R$ ${retencaoFunrural.valor.toFixed(2)} (INSS/RAT R$ ${retencaoFunrural.inss.toFixed(2)} + SENAR R$ ${retencaoFunrural.senar.toFixed(2)}), descontada das parcelas do produtor e lançada em 2 títulos a recolher.`}
                      </p>
                      <label
                        style={{ display: 'flex', gap: 8, alignItems: 'center', fontSize: 12 }}
                      >
                        <input
                          type="checkbox"
                          checked={naoReter}
                          onChange={(e) => setNaoReter(e.target.checked)}
                        />
                        Não reter nesta compra
                      </label>
                      {naoReter && (
                        <input
                          className="tauze-input"
                          placeholder="Motivo (mínimo 5 letras)"
                          value={motivoNaoReter}
                          onChange={(e) => setMotivoNaoReter(e.target.value)}
                        />
                      )}
                    </div>
                  )}
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Truck size={14} /> Valor do Frete (R$)
                    </label>
                    <input
                      type="number"
                      className="tauze-input"
                      placeholder="0,00"
                      min="0"
                      step="0.01"
                      value={formData.valor_frete}
                      disabled={freteNaFrota > 0}
                      title={
                        freteNaFrota > 0
                          ? 'Este frete já está lançado em Frota > Fretes e ligado a esta compra.'
                          : undefined
                      }
                      onChange={(e) => set('valor_frete', e.target.value)}
                    />
                    {freteNaFrota > 0 && (
                      <p style={{ fontSize: '11px', color: '#d97706', marginTop: '4px' }}>
                        O frete de transportadora desta compra já está na Frota (R${' '}
                        {freteNaFrota.toLocaleString('pt-BR', { minimumFractionDigits: 2 })}). Para
                        mudar, edite ou exclua o frete lá.
                      </p>
                    )}
                    <p
                      style={{
                        fontSize: '11px',
                        color: 'hsl(var(--text-muted))',
                        marginTop: '4px',
                      }}
                    >
                      {formData.frete_por_conta === 'FOB'
                        ? 'FOB: o frete entra no custo do lote e gera uma conta a pagar da transportadora. Não lance este frete de novo em Frota.'
                        : 'CIF: frete por conta do vendedor — não entra no custo (altere em Etapa 3).'}
                    </p>
                    <FreteVinculado
                      compraId={initialData?.id}
                      freteNaCompra={
                        formData.frete_por_conta === 'FOB' && Number(formData.valor_frete) > 0
                      }
                    />
                  </div>
                </div>
              </div>

              {/* Financeiro / Pagamento */}
              <div
                style={{
                  padding: '16px',
                  borderRadius: '12px',
                  background: 'hsl(var(--bg-main))',
                  border: '1px solid hsl(var(--border))',
                }}
              >
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: '8px',
                    marginBottom: '14px',
                  }}
                >
                  <CreditCard size={16} style={{ color: '#10b981' }} />
                  <span
                    style={{ fontWeight: 700, fontSize: '13px', color: 'hsl(var(--text-main))' }}
                  >
                    Integração Financeira
                  </span>
                  <span
                    style={{
                      marginLeft: 'auto',
                      fontSize: '11px',
                      color: 'hsl(var(--text-muted))',
                    }}
                  >
                    {initialData ? 'Somente leitura na edição' : 'Obrigatório'}
                  </span>
                </div>
                {initialData && (
                  <p
                    style={{
                      fontSize: '12px',
                      color: 'hsl(var(--text-muted))',
                      margin: '0 0 12px 0',
                      lineHeight: 1.5,
                    }}
                  >
                    O Contas a Pagar desta compra já foi gerado no registro e não é alterado por
                    aqui. Ajuste as parcelas em Financeiro → Contas a Pagar.
                  </p>
                )}

                {/* Integração */}
                <div
                  style={{
                    display: 'grid',
                    gridTemplateColumns: '1fr 1fr',
                    gap: '10px',
                    marginBottom: '16px',
                  }}
                >
                  {(
                    [
                      { value: 'new', label: 'Gerar nova fatura no Contas a Pagar' },
                      { value: 'existing', label: 'NF já lançada — não gerar duplicata' },
                    ] as { value: IntegracaoFinanceira; label: string }[]
                  ).map((opt) => {
                    const selected = formData.integracao_financeira === opt.value;
                    return (
                      <label
                        key={opt.value}
                        style={{
                          display: 'flex',
                          gap: '10px',
                          cursor: 'pointer',
                          fontSize: '13px',
                          alignItems: 'center',
                          padding: '12px 14px',
                          borderRadius: '12px',
                          border: `1.5px solid ${selected ? '#10b981' : 'hsl(var(--border))'}`,
                          background: selected ? 'hsl(141 71% 48% / 0.06)' : 'hsl(var(--bg-card))',
                          transition: 'all 0.2s',
                          fontWeight: selected ? 600 : 400,
                        }}
                      >
                        <input
                          type="radio"
                          name="fin_int"
                          value={opt.value}
                          checked={selected}
                          disabled={!!initialData}
                          onChange={() => set('integracao_financeira', opt.value)}
                          style={{
                            accentColor: '#10b981',
                            width: '15px',
                            height: '15px',
                            flexShrink: 0,
                          }}
                        />
                        <span style={{ lineHeight: 1.4 }}>{opt.label}</span>
                      </label>
                    );
                  })}
                </div>

                {!initialData && formData.integracao_financeira === 'existing' && (
                  <div className="tauze-field-group" style={{ marginBottom: '16px' }}>
                    <label className="tauze-label">Nota de entrada já lançada (obrigatória)</label>
                    <select
                      className="tauze-input"
                      value={formData.nota_existente_id}
                      onChange={(e) => set('nota_existente_id', e.target.value)}
                    >
                      <option value="">
                        {formData.fornecedor_id
                          ? notasExistentes.length
                            ? 'Selecione a nota...'
                            : 'Nenhuma nota de entrada deste fornecedor'
                          : 'Escolha o fornecedor na etapa 1'}
                      </option>
                      {notasExistentes.map((n) => (
                        <option key={n.id} value={n.id}>
                          NF {n.numero_nota}
                          {n.data_emissao
                            ? ` · ${n.data_emissao.split('-').reverse().join('/')}`
                            : ''}
                          {n.valor_liquido != null
                            ? ` · R$ ${Number(n.valor_liquido).toLocaleString('pt-BR', { minimumFractionDigits: 2 })}`
                            : ''}
                        </option>
                      ))}
                    </select>
                  </div>
                )}

                {/* Forma de pagamento — condicional */}
                {!initialData && formData.integracao_financeira === 'new' && (
                  <div className="tauze-input-grid grid-col-2">
                    <div className="tauze-field-group">
                      <label className="tauze-label">
                        <CreditCard size={14} /> Forma de Pagamento
                      </label>
                      <select
                        className="tauze-input"
                        value={formData.forma_pagamento}
                        onChange={(e) => set('forma_pagamento', e.target.value as FormaPagamento)}
                      >
                        <option value="avista">À Vista</option>
                        <option value="prazo">A Prazo (parcela única)</option>
                        <option value="entrada_parcelas">Entrada + Parcelas</option>
                        <option value="troca">Troca de Gado</option>
                      </select>
                    </div>

                    {(formData.forma_pagamento === 'entrada_parcelas' ||
                      formData.forma_pagamento === 'prazo') && (
                      <>
                        <div className="tauze-field-group">
                          <label className="tauze-label">
                            <Calendar size={14} /> 1º Vencimento
                          </label>
                          <input
                            type="date"
                            className="tauze-input"
                            value={formData.data_primeiro_vencimento}
                            onChange={(e) => set('data_primeiro_vencimento', e.target.value)}
                          />
                        </div>
                        {formData.forma_pagamento === 'entrada_parcelas' && (
                          <>
                            <div className="tauze-field-group">
                              <label className="tauze-label">
                                <DollarSign size={14} /> Valor da Entrada (R$)
                              </label>
                              <input
                                type="number"
                                className="tauze-input"
                                placeholder="0,00"
                                value={formData.valor_entrada}
                                onChange={(e) => set('valor_entrada', e.target.value)}
                              />
                            </div>
                            <div className="tauze-field-group">
                              <label className="tauze-label">
                                <Hash size={14} /> Nº de Parcelas
                              </label>
                              <input
                                type="number"
                                className="tauze-input"
                                min="1"
                                max="120"
                                value={formData.num_parcelas}
                                onChange={(e) => set('num_parcelas', e.target.value)}
                              />
                            </div>
                            <div className="tauze-field-group">
                              <label className="tauze-label">
                                <Calendar size={14} /> Intervalo (dias)
                              </label>
                              <select
                                className="tauze-input"
                                value={formData.intervalo_parcelas_dias}
                                onChange={(e) => set('intervalo_parcelas_dias', e.target.value)}
                              >
                                <option value="30">30 dias</option>
                                <option value="60">60 dias</option>
                                <option value="90">90 dias</option>
                                <option value="180">180 dias</option>
                              </select>
                            </div>
                          </>
                        )}
                      </>
                    )}
                  </div>
                )}
              </div>
            </fieldset>
          )}

          {/* ══════════════════════════════════════════════════
              ETAPA 3 — Destino & Logística
          ══════════════════════════════════════════════════ */}
          {mostra('destino') && (
            <div
              className="animate-slide-up"
              style={{ display: 'flex', flexDirection: 'column', gap: '20px' }}
            >
              {/* Destino */}
              <div
                style={{
                  padding: '16px',
                  borderRadius: '12px',
                  background: 'hsl(var(--bg-main))',
                  border: '1px solid hsl(var(--border))',
                }}
              >
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: '8px',
                    marginBottom: '14px',
                  }}
                >
                  <MapPin size={16} style={{ color: '#8b5cf6' }} />
                  <span
                    style={{ fontWeight: 700, fontSize: '13px', color: 'hsl(var(--text-main))' }}
                  >
                    Destino dos Animais
                  </span>
                </div>
                <fieldset
                  disabled={lockFin}
                  className="tauze-input-grid grid-col-2"
                  style={{ border: 0, padding: 0, margin: 0, minWidth: 0 }}
                >
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <MapPin size={14} /> Fazenda de Destino
                    </label>
                    <select
                      className="tauze-input"
                      value={formData.fazenda_destino_id}
                      onChange={(e) => {
                        const f = fazendas.find((x) => x.id === e.target.value);
                        set('fazenda_destino_id', e.target.value);
                        set('fazenda_destino_nome', f?.nome || '');
                        // Lote de outra fazenda deixa de valer (o banco moveria os animais para a fazenda do lote).
                        const loteAtual = lotes.find((l) => l.id === formData.lote_destino_id);
                        if (
                          loteAtual &&
                          e.target.value &&
                          loteAtual.fazenda_id !== e.target.value
                        ) {
                          set('lote_destino_id', '');
                          set('lote_destino_nome', '');
                          setLoteSearch('');
                        }
                      }}
                    >
                      <option value="">Selecione a fazenda...</option>
                      {fazendas.map((f) => (
                        <option key={f.id} value={f.id}>
                          {f.nome}
                        </option>
                      ))}
                    </select>
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Layers size={14} /> Lote / Pasto de Destino
                    </label>
                    <div style={{ position: 'relative' }}>
                      <input
                        className="tauze-input"
                        type="text"
                        placeholder="Buscar lote cadastrado..."
                        value={loteSearch}
                        onChange={(e) => {
                          setLoteSearch(e.target.value);
                          set('lote_destino_id', '');
                          setShowLoteDrop(true);
                        }}
                        onFocus={() => setShowLoteDrop(true)}
                        onBlur={() => setTimeout(() => setShowLoteDrop(false), 180)}
                        onKeyDown={(e) => {
                          if (e.key === 'Escape') {
                            setShowLoteDrop(false);
                          }
                        }}
                        autoComplete="off"
                        style={{ paddingRight: '36px' }}
                      />
                      <Search
                        size={16}
                        style={{
                          position: 'absolute',
                          right: '12px',
                          top: '50%',
                          transform: 'translateY(-50%)',
                          color: 'hsl(var(--text-muted))',
                          pointerEvents: 'none',
                        }}
                      />
                      {showLoteDrop && (
                        <div
                          style={{
                            position: 'absolute',
                            top: 'calc(100% + 4px)',
                            left: 0,
                            width: '100%',
                            maxHeight: '160px',
                            overflowY: 'auto',
                            background: 'hsl(var(--bg-card))',
                            border: '1px solid hsl(var(--border))',
                            borderRadius: '12px',
                            zIndex: 999,
                            boxShadow: '0 12px 40px rgba(0,0,0,0.2)',
                          }}
                        >
                          {filteredLotes.length === 0 ? (
                            <div
                              style={{
                                padding: '12px',
                                color: 'hsl(var(--text-muted))',
                                fontSize: '13px',
                                textAlign: 'center',
                              }}
                            >
                              Nenhum lote encontrado
                            </div>
                          ) : (
                            filteredLotes.map((l) => (
                              <div
                                key={l.id}
                                className="autocomplete-option"
                                onClick={() => {
                                  set('lote_destino_id', l.id);
                                  set('lote_destino_nome', l.nome);
                                  setLoteSearch(l.nome);
                                  setShowLoteDrop(false);
                                }}
                                style={{
                                  padding: '10px 14px',
                                  cursor: 'pointer',
                                  fontSize: '13px',
                                  fontWeight: 600,
                                  color: 'hsl(var(--text-main))',
                                  borderBottom: '1px solid hsl(var(--border) / 0.5)',
                                }}
                              >
                                {l.nome}
                              </div>
                            ))
                          )}
                        </div>
                      )}
                    </div>
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Target size={14} /> Categoria Predominante
                    </label>
                    <select
                      className="tauze-input"
                      value={formData.categoria_predominante}
                      onChange={(e) => {
                        const cat = e.target.value;
                        // Sugere a idade típica da categoria enquanto o usuário não digitou a dele.
                        setFormData((prev) => {
                          const sugeridaAntes = idadePadraoMeses(prev.categoria_predominante);
                          const livre =
                            prev.idade_media_meses === '' ||
                            prev.idade_media_meses === String(sugeridaAntes ?? '');
                          const nova = idadePadraoMeses(cat);
                          return {
                            ...prev,
                            categoria_predominante: cat,
                            idade_media_meses: livre
                              ? nova === null
                                ? ''
                                : String(nova)
                              : prev.idade_media_meses,
                          };
                        });
                      }}
                    >
                      <option value="">Selecione...</option>
                      <option value="Bezerro">Bezerro (0–12m)</option>
                      <option value="Novilha">Novilha (13–24m)</option>
                      <option value="Garrote">Garrote (13–24m)</option>
                      <option value="Boi">Boi (25–36m)</option>
                      <option value="Vaca">Vaca (&gt; 36m)</option>
                      <option value="Touro">Touro (&gt; 36m)</option>
                      <option value="Misto">Misto</option>
                    </select>
                  </div>
                  {!initialData && (
                    <div className="tauze-field-group">
                      <label className="tauze-label" htmlFor="compra-idade-media">
                        <Calendar size={14} /> Idade média (meses)
                      </label>
                      <input
                        id="compra-idade-media"
                        type="number"
                        className="tauze-input"
                        placeholder="Ex: 18"
                        min="1"
                        max="360"
                        step="1"
                        value={formData.idade_media_meses}
                        onChange={(e) => set('idade_media_meses', e.target.value)}
                      />
                      <p
                        style={{
                          fontSize: '11px',
                          color: 'hsl(var(--text-muted))',
                          marginTop: '4px',
                        }}
                      >
                        Vira a data de nascimento estimada de cada animal e define a categoria por
                        sexo (ex.: fêmea de 18 meses entra como Novilha). Em branco, a idade fica
                        desconhecida.
                      </p>
                    </div>
                  )}
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Layers size={14} /> Raça Predominante
                    </label>
                    <select
                      className="tauze-input"
                      value={formData.raca_predominante}
                      onChange={(e) => set('raca_predominante', e.target.value)}
                    >
                      <option value="">Selecione...</option>
                      <option value="Nelore">Nelore</option>
                      <option value="Angus">Angus</option>
                      <option value="Brahman">Brahman</option>
                      <option value="Gir">Gir</option>
                      <option value="Girolando">Girolando</option>
                      <option value="Cruzamento Industrial">Cruzamento Industrial</option>
                      <option value="Misto">Misto</option>
                    </select>
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Target size={14} /> Finalidade / Aptidão
                    </label>
                    <select
                      className="tauze-input"
                      value={formData.finalidade}
                      onChange={(e) => set('finalidade', e.target.value)}
                    >
                      <option value="">Selecione...</option>
                      <option value="Corte (Engorda)">Corte — Engorda</option>
                      <option value="Corte (Cria)">Corte — Cria</option>
                      <option value="Leite">Leite</option>
                      <option value="Genética">Genética / Melhoramento</option>
                      <option value="Reprodução">Reprodução</option>
                    </select>
                  </div>
                </fieldset>
              </div>

              {/* Logística / Transporte */}
              <div
                style={{
                  padding: '16px',
                  borderRadius: '12px',
                  background: 'hsl(var(--bg-main))',
                  border: '1px solid hsl(var(--border))',
                }}
              >
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: '8px',
                    marginBottom: '14px',
                  }}
                >
                  <Car size={16} style={{ color: '#8b5cf6' }} />
                  <span
                    style={{ fontWeight: 700, fontSize: '13px', color: 'hsl(var(--text-main))' }}
                  >
                    Logística & Transporte
                  </span>
                </div>
                <div className="tauze-input-grid grid-col-2">
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Truck size={14} /> Transportadora
                    </label>
                    <input
                      type="text"
                      className="tauze-input"
                      placeholder="Nome / CNPJ"
                      value={formData.transportadora}
                      onChange={(e) => set('transportadora', e.target.value)}
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">CPF/CNPJ da transportadora</label>
                    <input
                      type="text"
                      className="tauze-input"
                      placeholder="Opcional (completa o cadastro)"
                      value={formData.transportadora_doc}
                      onChange={(e) => set('transportadora_doc', e.target.value)}
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <User size={14} /> Motorista
                    </label>
                    <input
                      type="text"
                      className="tauze-input"
                      placeholder="Nome do motorista"
                      value={formData.motorista}
                      onChange={(e) => set('motorista', e.target.value)}
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Car size={14} /> Placa do Veículo
                    </label>
                    <input
                      type="text"
                      className="tauze-input"
                      placeholder="Ex: ABC-1234"
                      value={formData.placa_veiculo}
                      onChange={(e) => set('placa_veiculo', e.target.value.toUpperCase())}
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <ShieldCheck size={14} /> Frete por Conta
                    </label>
                    <select
                      className="tauze-input"
                      value={formData.frete_por_conta}
                      disabled={lockFin}
                      onChange={(e) => set('frete_por_conta', e.target.value as 'CIF' | 'FOB')}
                    >
                      <option value="CIF">CIF — Vendedor arca com o frete</option>
                      <option value="FOB">FOB — Comprador arca com o frete</option>
                    </select>
                  </div>
                </div>
              </div>

              {/* Sanidade / Quarentena */}
              <div
                style={{
                  padding: '16px',
                  borderRadius: '12px',
                  background: 'hsl(var(--bg-main))',
                  border: `1px solid ${formData.exige_quarentena ? 'hsl(38 92% 50% / 0.4)' : 'hsl(var(--border))'}`,
                }}
              >
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: '8px',
                    marginBottom: '14px',
                  }}
                >
                  <FlaskConical size={16} style={{ color: '#f59e0b' }} />
                  <span
                    style={{ fontWeight: 700, fontSize: '13px', color: 'hsl(var(--text-main))' }}
                  >
                    Protocolo Sanitário de Entrada
                  </span>
                </div>
                <label
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: '10px',
                    cursor: 'pointer',
                    fontSize: '13px',
                    fontWeight: 600,
                    marginBottom: '12px',
                  }}
                >
                  <input
                    type="checkbox"
                    checked={formData.exige_quarentena}
                    // Depois da chegada a quarentena já está correndo (ou já foi dispensada):
                    // desmarcar aqui deixava os animais presos em QUARENTENA para sempre.
                    disabled={compraConcluida}
                    onChange={(e) => set('exige_quarentena', e.target.checked)}
                    style={{ accentColor: '#f59e0b', width: '16px', height: '16px' }}
                  />
                  Este lote deve entrar em quarentena sanitária
                </label>
                {formData.exige_quarentena && (
                  <div className="tauze-input-grid grid-col-2">
                    <div className="tauze-field-group">
                      <label className="tauze-label">
                        <Calendar size={14} /> Dias de Quarentena
                      </label>
                      <select
                        className="tauze-input"
                        value={formData.dias_quarentena}
                        onChange={(e) => set('dias_quarentena', e.target.value)}
                      >
                        <option value="7">7 dias</option>
                        <option value="14">14 dias (padrão)</option>
                        <option value="21">21 dias</option>
                        <option value="30">30 dias</option>
                      </select>
                    </div>
                    <div
                      style={{
                        padding: '12px 14px',
                        background: 'hsl(38 92% 50% / 0.08)',
                        border: '1px solid hsl(38 92% 50% / 0.25)',
                        borderRadius: '10px',
                        fontSize: '12px',
                        color: 'hsl(38 92% 30%)',
                        lineHeight: 1.5,
                      }}
                    >
                      <strong>Os animais ficam em QUARENTENA</strong> pelo prazo escolhido, contado
                      da chegada, e não entram em embarque nem em lote nesse período. No fim do
                      prazo o sistema libera sozinho (ATIVO).
                    </div>
                  </div>
                )}
              </div>

              {/* Observações */}
              <div className="tauze-field-group">
                <label className="tauze-label">
                  <FileText size={14} /> Observações Gerais
                </label>
                <textarea
                  className="tauze-input tauze-textarea"
                  placeholder="Notas adicionais sobre a compra, condições especiais, etc."
                  value={formData.observacoes}
                  onChange={(e) => set('observacoes', e.target.value)}
                  rows={2}
                />
              </div>
            </div>
          )}

          {/* ══════════════════════════════════════════════════
              ETAPA 4 — Entrada dos Animais (Desmembramento)
          ══════════════════════════════════════════════════ */}
          {mostra('desmembramento') && (
            <div
              className="animate-slide-up"
              style={{ display: 'flex', flexDirection: 'column', gap: '20px' }}
            >
              {/* Sub-tabs */}
              <div className="tauze-tab-group">
                {(
                  [
                    { id: 'media', label: 'Lote Fechado (Média)', icon: Calculator },
                    { id: 'grid', label: 'Digitação Rápida', icon: Keyboard },
                  ] as { id: DesmMode; label: string; icon: React.FC<any> }[]
                ).map(({ id, label, icon: Icon }) => (
                  <button
                    key={id}
                    type="button"
                    className={`tauze-tab-item ${formData.desm_mode === id ? 'active' : ''}`}
                    disabled={id === 'excel' || !!initialData}
                    title={
                      id === 'excel'
                        ? 'Importação por planilha ainda não disponível'
                        : initialData
                          ? 'Os animais já foram cadastrados no registro da compra'
                          : undefined
                    }
                    style={
                      id === 'excel' || initialData
                        ? { opacity: 0.5, cursor: 'not-allowed' }
                        : undefined
                    }
                    onClick={() => set('desm_mode', id)}
                  >
                    <Icon size={14} style={{ marginRight: '4px' }} />
                    {label}
                    {id === 'excel' ? ' (em breve)' : ''}
                  </button>
                ))}
              </div>

              {/* ─── Modo: Lote Fechado ─── */}
              {formData.desm_mode === 'media' && (
                <div>
                  <p
                    style={{
                      color: 'hsl(var(--text-muted))',
                      fontSize: '13px',
                      marginBottom: '16px',
                    }}
                  >
                    {initialData
                      ? 'Compra já registrada: os animais foram cadastrados no momento do registro e não são alterados pela edição.'
                      : 'Fichas provisórias serão criadas automaticamente com brincos sequenciais. Ao passarem pelo tronco pela primeira vez, o brinco visual e peso individuais são atualizados.'}
                  </p>
                  <div
                    style={{
                      padding: '16px',
                      background: 'hsl(var(--brand) / 0.08)',
                      border: '1.5px solid hsl(var(--brand) / 0.3)',
                      borderRadius: '12px',
                    }}
                  >
                    <div
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        gap: '8px',
                        marginBottom: '10px',
                      }}
                    >
                      <Info size={16} style={{ color: 'hsl(var(--brand))' }} />
                      <span
                        style={{ fontWeight: 700, fontSize: '13px', color: 'hsl(var(--brand))' }}
                      >
                        Resumo do Lote que será criado
                      </span>
                    </div>
                    <div
                      style={{
                        display: 'grid',
                        gridTemplateColumns: 'repeat(3, 1fr)',
                        gap: '12px',
                      }}
                    >
                      {[
                        { label: 'Animais', value: formData.quantidade_cabecas || '—' },
                        {
                          label: 'Peso médio',
                          value: pesoMedio ? `${pesoMedio.toFixed(1)} kg` : '—',
                        },
                        {
                          label: 'Status ao registrar',
                          value: statusInicial.valor,
                        },
                      ].map((item) => (
                        <div key={item.label} style={{ textAlign: 'center' }}>
                          <div
                            style={{
                              fontSize: '11px',
                              color: 'hsl(var(--text-muted))',
                              marginBottom: '2px',
                            }}
                          >
                            {item.label}
                          </div>
                          <div
                            style={{
                              fontWeight: 800,
                              fontSize: '16px',
                              color: 'hsl(var(--text-main))',
                            }}
                          >
                            {item.value}
                          </div>
                        </div>
                      ))}
                    </div>
                    <p
                      style={{
                        margin: '10px 0 0',
                        fontSize: '12px',
                        color: 'hsl(var(--text-muted))',
                        lineHeight: 1.5,
                      }}
                    >
                      {statusInicial.explicacao}
                    </p>
                  </div>

                  {!initialData && (
                    <div
                      style={{
                        marginTop: '16px',
                        padding: '16px',
                        background: 'hsl(var(--bg-main))',
                        border: '1px solid hsl(var(--border))',
                        borderRadius: '12px',
                      }}
                    >
                      <div style={{ fontWeight: 700, fontSize: '13px', marginBottom: '4px' }}>
                        Divisão por sexo *
                      </div>
                      <p
                        style={{
                          margin: '0 0 12px',
                          fontSize: '12px',
                          color: 'hsl(var(--text-muted))',
                        }}
                      >
                        As fichas provisórias nascem com o sexo informado aqui (a soma precisa
                        fechar com as {formData.quantidade_cabecas || '—'} cabeças).
                      </p>
                      <div className="tauze-input-grid grid-col-2">
                        <div className="tauze-field-group">
                          <label className="tauze-label">♂ Machos</label>
                          <input
                            type="number"
                            className="tauze-input"
                            min="0"
                            step="1"
                            placeholder="0"
                            value={formData.qtd_machos}
                            onChange={(e) => {
                              const qtd = parseInt(formData.quantidade_cabecas) || 0;
                              const m = Math.max(0, parseInt(e.target.value) || 0);
                              set('qtd_machos', e.target.value);
                              if (qtd > 0 && e.target.value !== '') {
                                set('qtd_femeas', String(Math.max(0, qtd - m)));
                              }
                            }}
                          />
                        </div>
                        <div className="tauze-field-group">
                          <label className="tauze-label">♀ Fêmeas</label>
                          <input
                            type="number"
                            className="tauze-input"
                            min="0"
                            step="1"
                            placeholder="0"
                            value={formData.qtd_femeas}
                            onChange={(e) => {
                              const qtd = parseInt(formData.quantidade_cabecas) || 0;
                              const f = Math.max(0, parseInt(e.target.value) || 0);
                              set('qtd_femeas', e.target.value);
                              if (qtd > 0 && e.target.value !== '') {
                                set('qtd_machos', String(Math.max(0, qtd - f)));
                              }
                            }}
                          />
                        </div>
                      </div>
                      {(parseInt(formData.qtd_machos) || 0) > 0 && (
                        <div className="tauze-field-group" style={{ marginTop: '12px' }}>
                          <label className="tauze-label">Dos machos, quantos são castrados?</label>
                          <input
                            type="number"
                            className="tauze-input"
                            min="0"
                            max={formData.qtd_machos}
                            step="1"
                            placeholder="0"
                            value={formData.qtd_castrados}
                            onChange={(e) => set('qtd_castrados', e.target.value)}
                          />
                        </div>
                      )}
                      {(() => {
                        const qtd = parseInt(formData.quantidade_cabecas) || 0;
                        const soma =
                          (parseInt(formData.qtd_machos) || 0) +
                          (parseInt(formData.qtd_femeas) || 0);
                        return qtd > 0 && soma !== qtd ? (
                          <span
                            style={{
                              display: 'block',
                              marginTop: '8px',
                              fontSize: '12px',
                              color: '#f59e0b',
                              fontWeight: 600,
                            }}
                          >
                            Soma atual: {soma} de {qtd} cabeças.
                          </span>
                        ) : null;
                      })()}
                    </div>
                  )}
                </div>
              )}

              {/* ─── Modo: Digitação Rápida + Gerador de Sequência ─── */}
              {formData.desm_mode === 'grid' && (
                <div style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
                  {/* ── Gerador de Sequência ── */}
                  <div
                    style={{
                      padding: '16px',
                      borderRadius: '14px',
                      background: 'linear-gradient(135deg, hsl(220 60% 12%), hsl(220 50% 10%))',
                      border: '1px solid hsl(220 50% 22%)',
                    }}
                  >
                    <div
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        gap: '8px',
                        marginBottom: '14px',
                      }}
                    >
                      <div
                        style={{
                          width: '28px',
                          height: '28px',
                          background: 'hsl(var(--brand))',
                          borderRadius: '8px',
                          display: 'flex',
                          alignItems: 'center',
                          justifyContent: 'center',
                        }}
                      >
                        <Hash size={15} color="white" />
                      </div>
                      <div>
                        <span style={{ fontWeight: 700, fontSize: '13px', color: '#fff' }}>
                          Gerador Automático de Brincos
                        </span>
                        <span
                          style={{ fontSize: '11px', color: 'hsl(220 30% 65%)', marginLeft: '8px' }}
                        >
                          Preferências salvas por fazenda
                        </span>
                      </div>
                    </div>

                    {/* Campos do gerador */}
                    <div
                      style={{
                        display: 'grid',
                        gridTemplateColumns: '1fr 1fr 80px 1fr',
                        gap: '10px',
                        marginBottom: '12px',
                      }}
                    >
                      <div className="tauze-field-group">
                        <label
                          style={{
                            fontSize: '11px',
                            fontWeight: 600,
                            color: 'hsl(220 30% 65%)',
                            textTransform: 'uppercase',
                            letterSpacing: '0.06em',
                            marginBottom: '5px',
                            display: 'block',
                          }}
                        >
                          Prefixo
                        </label>
                        <input
                          type="text"
                          className="tauze-input"
                          placeholder="Ex: FAZ- ou GTA-"
                          style={{ fontSize: '13px' }}
                          value={seqConfig.prefixo}
                          onChange={(e) => setSeq('prefixo', e.target.value)}
                          maxLength={10}
                        />
                      </div>
                      <div className="tauze-field-group">
                        <label
                          style={{
                            fontSize: '11px',
                            fontWeight: 600,
                            color: 'hsl(220 30% 65%)',
                            textTransform: 'uppercase',
                            letterSpacing: '0.06em',
                            marginBottom: '5px',
                            display: 'block',
                          }}
                        >
                          Número Inicial
                        </label>
                        <input
                          type="number"
                          className="tauze-input"
                          placeholder="1"
                          min="0"
                          style={{ fontSize: '13px' }}
                          value={seqConfig.numInicial}
                          onChange={(e) => setSeq('numInicial', parseInt(e.target.value) || 1)}
                        />
                      </div>
                      <div className="tauze-field-group">
                        <label
                          style={{
                            fontSize: '11px',
                            fontWeight: 600,
                            color: 'hsl(220 30% 65%)',
                            textTransform: 'uppercase',
                            letterSpacing: '0.06em',
                            marginBottom: '5px',
                            display: 'block',
                          }}
                        >
                          Dígitos
                        </label>
                        <select
                          className="tauze-input"
                          style={{ fontSize: '13px' }}
                          value={seqConfig.digitos}
                          onChange={(e) => setSeq('digitos', parseInt(e.target.value))}
                        >
                          <option value={2}>2</option>
                          <option value={3}>3</option>
                          <option value={4}>4</option>
                          <option value={5}>5</option>
                        </select>
                      </div>
                      <div className="tauze-field-group">
                        <label
                          style={{
                            fontSize: '11px',
                            fontWeight: 600,
                            color: 'hsl(220 30% 65%)',
                            textTransform: 'uppercase',
                            letterSpacing: '0.06em',
                            marginBottom: '5px',
                            display: 'block',
                          }}
                        >
                          Sufixo
                        </label>
                        <input
                          type="text"
                          className="tauze-input"
                          placeholder="Ex: -A ou /26"
                          style={{ fontSize: '13px' }}
                          value={seqConfig.sufixo}
                          onChange={(e) => setSeq('sufixo', e.target.value)}
                          maxLength={10}
                        />
                      </div>
                    </div>

                    {/* Configuração RFID Opcional */}
                    <div
                      style={{
                        marginTop: '10px',
                        marginBottom: '14px',
                        padding: '10px 14px',
                        background: 'hsl(0 0% 0% / 0.15)',
                        borderRadius: '8px',
                        border: '1px solid hsl(220 50% 18%)',
                      }}
                    >
                      <label
                        style={{
                          display: 'flex',
                          alignItems: 'center',
                          gap: '8px',
                          cursor: 'pointer',
                          fontSize: '12px',
                          fontWeight: 600,
                          color: '#fff',
                          marginBottom: seqConfig.gerarRfid ? '12px' : '0',
                        }}
                      >
                        <input
                          type="checkbox"
                          checked={seqConfig.gerarRfid}
                          onChange={(e) => setSeq('gerarRfid', e.target.checked)}
                          style={{
                            accentColor: 'hsl(var(--brand))',
                            width: '14px',
                            height: '14px',
                          }}
                        />
                        Gerar sequência de RFID (SISBOV)
                      </label>
                      {seqConfig.gerarRfid && (
                        <div
                          style={{
                            display: 'grid',
                            gridTemplateColumns: '120px 1fr 80px',
                            gap: '10px',
                          }}
                        >
                          <div className="tauze-field-group">
                            <label
                              style={{
                                fontSize: '10px',
                                fontWeight: 600,
                                color: 'hsl(220 30% 65%)',
                                textTransform: 'uppercase',
                                marginBottom: '4px',
                                display: 'block',
                              }}
                            >
                              Prefixo (Ex: 982)
                            </label>
                            <input
                              type="text"
                              className="tauze-input"
                              style={{ fontSize: '12px', padding: '6px 8px' }}
                              value={seqConfig.rfidPrefixo}
                              onChange={(e) => setSeq('rfidPrefixo', e.target.value)}
                            />
                          </div>
                          <div className="tauze-field-group">
                            <label
                              style={{
                                fontSize: '10px',
                                fontWeight: 600,
                                color: 'hsl(220 30% 65%)',
                                textTransform: 'uppercase',
                                marginBottom: '4px',
                                display: 'block',
                              }}
                            >
                              Nº Inicial Sequência
                            </label>
                            <input
                              type="number"
                              className="tauze-input"
                              style={{ fontSize: '12px', padding: '6px 8px' }}
                              value={seqConfig.rfidNumInicial}
                              onChange={(e) =>
                                setSeq('rfidNumInicial', parseInt(e.target.value) || 1)
                              }
                            />
                          </div>
                          <div className="tauze-field-group">
                            <label
                              style={{
                                fontSize: '10px',
                                fontWeight: 600,
                                color: 'hsl(220 30% 65%)',
                                textTransform: 'uppercase',
                                marginBottom: '4px',
                                display: 'block',
                              }}
                            >
                              Zeros
                            </label>
                            <select
                              className="tauze-input"
                              style={{ fontSize: '12px', padding: '6px 8px' }}
                              value={seqConfig.rfidDigitos}
                              onChange={(e) => setSeq('rfidDigitos', parseInt(e.target.value))}
                            >
                              <option value={8}>8</option>
                              <option value={10}>10</option>
                              <option value={12}>12</option>
                              <option value={14}>14</option>
                            </select>
                          </div>
                        </div>
                      )}
                    </div>

                    {/* Preview da sequência */}
                    {seqPreview && (
                      <div
                        style={{
                          padding: '10px 14px',
                          background: 'hsl(220 50% 8%)',
                          borderRadius: '10px',
                          border: '1px solid hsl(220 50% 20%)',
                          marginBottom: '12px',
                          display: 'flex',
                          alignItems: 'center',
                          gap: '8px',
                          flexWrap: 'wrap',
                        }}
                      >
                        <span
                          style={{ fontSize: '11px', color: 'hsl(220 30% 55%)', fontWeight: 600 }}
                        >
                          PRÉVIA:
                        </span>
                        {[
                          seqPreview.first,
                          seqPreview.second,
                          seqPreview.qty > 3 ? '...' : null,
                          seqPreview.last,
                        ]
                          .filter(Boolean)
                          .map((v, i) => (
                            <span
                              key={i}
                              style={{
                                fontFamily: 'monospace',
                                fontWeight: 700,
                                fontSize: '13px',
                                color: v === '...' ? 'hsl(220 30% 55%)' : 'hsl(var(--brand))',
                                background:
                                  v === '...' ? 'transparent' : 'hsl(var(--brand) / 0.12)',
                                padding: v === '...' ? '0' : '3px 8px',
                                borderRadius: '6px',
                              }}
                            >
                              {v}
                            </span>
                          ))}
                        <span
                          style={{
                            fontSize: '11px',
                            color: 'hsl(220 30% 55%)',
                            marginLeft: 'auto',
                          }}
                        >
                          {seqPreview.qty} brincos
                        </span>
                      </div>
                    )}

                    {/* Defaults de sexo e peso */}
                    <div
                      style={{
                        display: 'grid',
                        gridTemplateColumns: '1fr 1fr',
                        gap: '10px',
                        marginBottom: '14px',
                      }}
                    >
                      <div className="tauze-field-group">
                        <label
                          style={{
                            fontSize: '11px',
                            fontWeight: 600,
                            color: 'hsl(220 30% 65%)',
                            textTransform: 'uppercase',
                            letterSpacing: '0.06em',
                            marginBottom: '5px',
                            display: 'block',
                          }}
                        >
                          Sexo Padrão
                        </label>
                        <div style={{ display: 'flex', gap: '8px' }}>
                          {[
                            { v: 'M', l: '♂ Macho' },
                            { v: 'F', l: '♀ Fêmea' },
                          ].map(({ v, l }) => (
                            <button
                              key={v}
                              type="button"
                              onClick={() => setSeq('sexoPadrao', v)}
                              style={{
                                flex: 1,
                                padding: '8px',
                                borderRadius: '8px',
                                border: '1.5px solid',
                                borderColor:
                                  seqConfig.sexoPadrao === v
                                    ? 'hsl(var(--brand))'
                                    : 'hsl(220 40% 22%)',
                                background:
                                  seqConfig.sexoPadrao === v
                                    ? 'hsl(var(--brand) / 0.15)'
                                    : 'transparent',
                                color:
                                  seqConfig.sexoPadrao === v
                                    ? 'hsl(var(--brand))'
                                    : 'hsl(220 30% 60%)',
                                fontWeight: 700,
                                fontSize: '12px',
                                cursor: 'pointer',
                                transition: 'all 0.15s',
                              }}
                            >
                              {l}
                            </button>
                          ))}
                        </div>
                      </div>
                      <div className="tauze-field-group">
                        <label
                          style={{
                            fontSize: '11px',
                            fontWeight: 600,
                            color: 'hsl(220 30% 65%)',
                            textTransform: 'uppercase',
                            letterSpacing: '0.06em',
                            marginBottom: '5px',
                            display: 'block',
                          }}
                        >
                          Peso Padrão (kg)
                        </label>
                        <input
                          type="number"
                          className="tauze-input"
                          placeholder={
                            pesoMedio ? `${pesoMedio.toFixed(1)} (médio calculado)` : 'Ex: 350'
                          }
                          style={{ fontSize: '13px' }}
                          value={seqConfig.pesoPadrao}
                          onChange={(e) => setSeq('pesoPadrao', e.target.value)}
                        />
                      </div>
                    </div>

                    {/* Botão gerar */}
                    <button
                      type="button"
                      className="primary-btn"
                      style={{
                        width: '100%',
                        fontSize: '13px',
                        fontWeight: 800,
                        letterSpacing: '0.04em',
                      }}
                      onClick={generateSequence}
                    >
                      <Hash size={16} />
                      GERAR {formData.quantidade_cabecas || '?'} BRINCOS AUTOMATICAMENTE
                    </button>
                  </div>

                  {/* ── Controles em massa ── */}
                  {formData.animais_grid.length > 0 && (
                    <div
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        gap: '10px',
                        flexWrap: 'wrap',
                        padding: '10px 14px',
                        borderRadius: '10px',
                        background: 'hsl(var(--bg-main))',
                        border: '1px solid hsl(var(--border))',
                      }}
                    >
                      <span
                        style={{
                          fontSize: '12px',
                          fontWeight: 700,
                          color: 'hsl(var(--text-muted))',
                        }}
                      >
                        Preencher todos:
                      </span>
                      <button
                        type="button"
                        className="glass-btn secondary"
                        style={{ fontSize: '12px', padding: '5px 12px' }}
                        onClick={() => massSetSexo('M')}
                      >
                        ♂ Todos Machos
                      </button>
                      <button
                        type="button"
                        className="glass-btn secondary"
                        style={{ fontSize: '12px', padding: '5px 12px' }}
                        onClick={() => massSetSexo('F')}
                      >
                        ♀ Todas Fêmeas
                      </button>
                      <div
                        style={{
                          display: 'flex',
                          gap: '6px',
                          marginLeft: 'auto',
                          alignItems: 'center',
                        }}
                      >
                        <input
                          type="number"
                          className="tauze-input"
                          placeholder="Peso único (kg)"
                          min="0"
                          style={{ fontSize: '12px', width: '150px' }}
                          value={massWeightInput}
                          onChange={(e) => setMassWeightInput(e.target.value)}
                        />
                        <button
                          type="button"
                          className="glass-btn secondary"
                          style={{ fontSize: '12px', padding: '5px 12px', whiteSpace: 'nowrap' }}
                          onClick={() => {
                            if (massWeightInput) {
                              massSetPeso(massWeightInput);
                            }
                          }}
                        >
                          Aplicar Peso
                        </button>
                      </div>
                    </div>
                  )}

                  {/* ── Cabeçalho da grid ── */}
                  <div
                    style={{
                      display: 'flex',
                      justifyContent: 'space-between',
                      alignItems: 'center',
                    }}
                  >
                    <div style={{ display: 'flex', alignItems: 'center', gap: '10px' }}>
                      <span
                        style={{
                          fontSize: '13px',
                          fontWeight: 600,
                          color: 'hsl(var(--text-main))',
                        }}
                      >
                        Animais na grid
                      </span>
                      {formData.quantidade_cabecas && (
                        <span
                          style={{
                            fontWeight: 700,
                            fontSize: '12px',
                            padding: '3px 10px',
                            borderRadius: '20px',
                            background:
                              formData.animais_grid.filter((a) => a.brinco).length >=
                              parseInt(formData.quantidade_cabecas)
                                ? 'hsl(141 71% 48% / 0.15)'
                                : 'hsl(38 92% 50% / 0.12)',
                            color:
                              formData.animais_grid.filter((a) => a.brinco).length >=
                              parseInt(formData.quantidade_cabecas)
                                ? 'hsl(141 71% 38%)'
                                : 'hsl(38 92% 40%)',
                          }}
                        >
                          {formData.animais_grid.filter((a) => a.brinco).length} /{' '}
                          {formData.quantidade_cabecas} identificados
                        </span>
                      )}
                    </div>
                    <div style={{ display: 'flex', gap: '8px', alignItems: 'center' }}>
                      {(() => {
                        const div = divergenciaPesoGrid(
                          formData.animais_grid.filter((a) => a.brinco.trim()),
                          formData.peso_total_kg
                        );
                        if (!div) {
                          return null;
                        }
                        const alto = Math.abs(div.diffPct) > 10;
                        return (
                          <span
                            title="Soma dos pesos individuais comparada ao peso total da balança (Etapa 2)"
                            style={{
                              fontSize: '11px',
                              fontWeight: 700,
                              color: alto ? '#ef4444' : 'hsl(var(--text-muted))',
                            }}
                          >
                            Σ {div.somaKg.toLocaleString('pt-BR')} kg ({div.diffPct > 0 ? '+' : ''}
                            {div.diffPct.toLocaleString('pt-BR')}% da balança)
                          </span>
                        );
                      })()}
                      <button
                        type="button"
                        className="glass-btn secondary"
                        style={{ fontSize: '12px' }}
                        onClick={() =>
                          setFormData((prev) => ({
                            ...prev,
                            animais_grid: [
                              ...prev.animais_grid,
                              ...Array(5)
                                .fill(null)
                                .map(() => ({
                                  brinco: '',
                                  rfid: '',
                                  sexo: seqConfig.sexoPadrao,
                                  peso: seqConfig.pesoPadrao,
                                })),
                            ],
                          }))
                        }
                      >
                        <Plus size={13} /> +5 Linhas
                      </button>
                      {formData.animais_grid.length > 0 && (
                        <button
                          type="button"
                          className="glass-btn secondary"
                          style={{ fontSize: '12px', color: '#ef4444' }}
                          onClick={async () => {
                            const ok = await confirm({
                              title: 'Limpar a grid',
                              description: 'Remove todas as linhas digitadas. Deseja continuar?',
                              confirmText: 'Limpar',
                              cancelText: 'Manter',
                              variant: 'danger',
                            });
                            if (ok) {
                              setFormData((prev) => ({ ...prev, animais_grid: [] }));
                            }
                          }}
                        >
                          <Trash2 size={13} /> Limpar
                        </button>
                      )}
                    </div>
                  </div>

                  {/* ── Grid ── */}
                  {formData.animais_grid.length === 0 ? (
                    <div
                      style={{
                        textAlign: 'center',
                        padding: '32px',
                        color: 'hsl(var(--text-muted))',
                        fontSize: '13px',
                        background: 'hsl(var(--bg-main))',
                        borderRadius: '12px',
                        border: '1px dashed hsl(var(--border))',
                      }}
                    >
                      Use o Gerador acima para criar os brincos automaticamente,
                      <br />
                      ou clique em <strong>+5 Linhas</strong> para digitar manualmente.
                    </div>
                  ) : (
                    <div
                      style={{
                        overflowX: 'auto',
                        maxHeight: '380px',
                        overflowY: 'auto',
                        borderRadius: '12px',
                        border: '1px solid hsl(var(--border))',
                      }}
                    >
                      <table
                        style={{ width: '100%', borderCollapse: 'collapse', fontSize: '12px' }}
                      >
                        <thead
                          style={{
                            position: 'sticky',
                            top: 0,
                            background: 'hsl(var(--bg-card))',
                            zIndex: 2,
                          }}
                        >
                          <tr style={{ borderBottom: '2px solid hsl(var(--border))' }}>
                            {[
                              '#',
                              'Brinco Visual *',
                              'RFID (Eletrônico)',
                              'Sexo',
                              'Castrado',
                              'Peso (kg)',
                              '',
                            ].map((h) => (
                              <th
                                key={h}
                                style={{
                                  padding: '10px 8px',
                                  textAlign: 'left',
                                  fontWeight: 700,
                                  color: 'hsl(var(--text-muted))',
                                  fontSize: '10px',
                                  textTransform: 'uppercase',
                                  letterSpacing: '0.05em',
                                }}
                              >
                                {h}
                              </th>
                            ))}
                          </tr>
                        </thead>
                        <tbody>
                          {formData.animais_grid.map((row, idx) => (
                            <tr
                              key={idx}
                              style={{
                                borderBottom: '1px solid hsl(var(--border) / 0.4)',
                                background:
                                  idx % 2 === 0 ? 'transparent' : 'hsl(var(--bg-main) / 0.5)',
                              }}
                            >
                              <td
                                style={{
                                  padding: '5px 8px',
                                  color: 'hsl(var(--text-muted))',
                                  fontSize: '11px',
                                  width: '30px',
                                  textAlign: 'center',
                                  fontWeight: 600,
                                }}
                              >
                                {idx + 1}
                              </td>
                              <td style={{ padding: '4px 4px' }}>
                                <input
                                  type="text"
                                  className="tauze-input"
                                  placeholder="Ex: FAZ-001"
                                  style={{
                                    fontSize: '12px',
                                    fontFamily: 'monospace',
                                    fontWeight: 700,
                                    letterSpacing: '0.02em',
                                  }}
                                  value={row.brinco}
                                  onChange={(e) => {
                                    const g = [...formData.animais_grid];
                                    g[idx] = { ...g[idx], brinco: e.target.value };
                                    set('animais_grid', g);
                                  }}
                                />
                              </td>
                              <td style={{ padding: '4px 4px' }}>
                                <input
                                  type="text"
                                  className="tauze-input"
                                  placeholder="982000..."
                                  style={{ fontSize: '12px', fontFamily: 'monospace' }}
                                  value={row.rfid}
                                  onChange={(e) => {
                                    const g = [...formData.animais_grid];
                                    g[idx] = { ...g[idx], rfid: e.target.value };
                                    set('animais_grid', g);
                                  }}
                                />
                              </td>
                              <td style={{ padding: '4px', width: '90px' }}>
                                <select
                                  className="tauze-input"
                                  style={{ fontSize: '12px' }}
                                  value={row.sexo}
                                  onChange={(e) => {
                                    const g = [...formData.animais_grid];
                                    g[idx] = { ...g[idx], sexo: e.target.value };
                                    set('animais_grid', g);
                                  }}
                                >
                                  <option value="M">♂ M</option>
                                  <option value="F">♀ F</option>
                                </select>
                              </td>
                              <td style={{ padding: '4px', textAlign: 'center' }}>
                                <input
                                  type="checkbox"
                                  aria-label={`Castrado, linha ${idx + 1}`}
                                  checked={row.sexo === 'M' && !!row.castrado}
                                  disabled={row.sexo !== 'M'}
                                  onChange={(e) => {
                                    const g = [...formData.animais_grid];
                                    g[idx] = { ...g[idx], castrado: e.target.checked };
                                    set('animais_grid', g);
                                  }}
                                />
                              </td>
                              <td style={{ padding: '4px', width: '90px' }}>
                                <input
                                  type="number"
                                  className="tauze-input"
                                  placeholder="0.0"
                                  style={{ fontSize: '12px' }}
                                  value={row.peso}
                                  onChange={(e) => {
                                    const g = [...formData.animais_grid];
                                    g[idx] = { ...g[idx], peso: e.target.value };
                                    set('animais_grid', g);
                                  }}
                                />
                              </td>
                              <td style={{ padding: '4px', textAlign: 'center', width: '36px' }}>
                                <button
                                  type="button"
                                  className="action-dot delete"
                                  style={{ width: '26px', height: '26px' }}
                                  onClick={() => {
                                    const g = formData.animais_grid.filter((_, i) => i !== idx);
                                    set('animais_grid', g);
                                  }}
                                >
                                  <Trash2 size={11} />
                                </button>
                              </td>
                            </tr>
                          ))}
                        </tbody>
                      </table>
                    </div>
                  )}
                </div>
              )}

              {/* ─── Modo: Importar Planilha ─── */}
              {formData.desm_mode === 'excel' && (
                <div>
                  <p
                    style={{
                      color: 'hsl(var(--text-muted))',
                      fontSize: '13px',
                      marginBottom: '16px',
                    }}
                  >
                    Colunas obrigatórias: <strong>Brinco, Sexo, Peso</strong>. Opcionais: RFID, Data
                    Nascimento.
                  </p>
                  <div
                    style={{
                      border: '2px dashed hsl(var(--border))',
                      borderRadius: '12px',
                      padding: '48px 24px',
                      textAlign: 'center',
                      cursor: 'pointer',
                      background: 'hsl(var(--bg-main))',
                    }}
                  >
                    <Upload
                      size={32}
                      style={{ color: 'hsl(var(--text-muted))', margin: '0 auto 12px' }}
                    />
                    <p
                      style={{
                        fontWeight: 600,
                        marginBottom: '8px',
                        color: 'hsl(var(--text-main))',
                      }}
                    >
                      Clique para selecionar ou arraste o arquivo aqui
                    </p>
                    <p style={{ fontSize: '13px', color: 'hsl(var(--text-muted))' }}>
                      .xlsx · .xls · .csv
                    </p>
                  </div>
                  <div style={{ marginTop: '12px', display: 'flex', justifyContent: 'flex-end' }}>
                    <button
                      type="button"
                      className="glass-btn secondary"
                      style={{ fontSize: '13px' }}
                    >
                      Baixar Planilha Modelo
                    </button>
                  </div>
                </div>
              )}
            </div>
          )}
        </div>
      </div>
    </SidePanel>
  );
};
