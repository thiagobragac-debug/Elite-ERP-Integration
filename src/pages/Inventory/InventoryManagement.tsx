import React, { useState, useEffect } from 'react';
import { usePersistentState } from '../../hooks/usePersistentState';

import { createPortal } from 'react-dom';
import { useNavigate } from 'react-router-dom';
import {
  Package,
  Plus,
  Search,
  Filter,
  AlertTriangle,
  ChevronRight,
  FlaskConical,
  Wheat,
  Layers,
  ArrowRightLeft,
  DollarSign,
  Trash2,
  Edit3,
  Boxes,
  Zap,
  Layout,
  Gauge,
  FileText,
  LayoutGrid,
  List as ListIcon,
  CheckCircle2,
  X,
  ShoppingCart,
} from 'lucide-react';
import { motion, AnimatePresence } from 'framer-motion';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { supabase } from '../../lib/supabase';
import { traduzErroEstoque } from '../../lib/estoqueErros';
import { getTodayStr, formatDateBR } from '../../utils/date';
import { montarPayloadsMovimentacao, registrarMovimentacoes } from '../../lib/movimentacaoEstoque';
import { useTenant } from '../../contexts/TenantContext';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { pontoPedidoSugerido } from '../../lib/pontoSugerido';
import { ProductForm } from '../../components/Forms/ProductForm';
import { CATEGORIAS_SEMEN } from '../../constants/livestock';
import { MovementForm } from '../../components/Forms/MovementForm';
import { HistoryModal } from '../../components/Modals/HistoryModal';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useDebounce } from '../../hooks/useDebounce';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { InventoryFilterModal } from './components/InventoryFilterModal';
import { formatNumber } from '../../utils/format';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { useViewMode } from '../../hooks/useViewMode';
import toast from 'react-hot-toast';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useConfirm } from '../../contexts/ConfirmContext';
import { hasDraftForKey } from '../../hooks/useFormDraft';
import { usePermissions } from '../../hooks/usePermissions';
import { exigirLinhaAtualizada } from '../../utils/travaOtimista';

export const InventoryManagement: React.FC = () => {
  const { confirm } = useConfirm();
  // A matriz de perfis chama o módulo de "Estoque & Armazéns" de `logistica`:
  // cadastrar/editar/movimentar/solicitar compra exige `write`; excluir exige `delete`.
  const { can } = usePermissions();
  const podeEscrever = can('logistica', 'write');
  const podeExcluir = can('logistica', 'delete');
  const {
    activeFarm,
    isGlobalMode,
    activeFarmId,
    activeTenantId,
    applyFarmFilter,
    applyTenantFilter,
    canCreate,
    insertPayload,
  } = useFarmFilter();
  const navigate = useNavigate();
  const [searchTerm, setSearchTerm] = useState('');
  const queryClient = useQueryClient();
  const [isModalOpen, setIsModalOpen] = usePersistentState(
    'InventoryManagement_isModalOpen',
    false
  );
  const [isMovementModalOpen, setIsMovementModalOpen] = usePersistentState(
    'InventoryManagement_isMovementModalOpen',
    false
  );
  const [selectedProduct, setSelectedProduct] = usePersistentState<any>(
    'InventoryManagement_selectedProduct',
    null
  );
  const [isHistoryModalOpen, setIsHistoryModalOpen] = usePersistentState(
    'InventoryManagement_isHistoryModalOpen',
    false
  );
  const [historyItems, setHistoryItems] = useState<any[]>([]);
  const [historyLoading, setHistoryLoading] = useState(false);
  const [viewMode, setViewMode] = useViewMode('inventory-management', 'grid');
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'InventoryManagement_showAdvancedFilters',
    false
  );
  // Aba: todos / só produtos / só serviços (EST-08). Os filtros avançados valem no servidor.
  const [tipoAba, setTipoAba] = useState<'all' | 'produto' | 'servico'>('all');
  const [filterValues, setFilterValues] = useState({
    categorias: [] as string[],
    status: 'all',
    minStock: 0,
    maxStock: 5000,
    minPrice: 0,
    maxPrice: 1000000,
  });
  const filtrosAtivos =
    filterValues.categorias.length > 0 ||
    filterValues.status !== 'all' ||
    filterValues.minStock > 0 ||
    filterValues.maxStock < 5000 ||
    filterValues.minPrice > 0 ||
    filterValues.maxPrice < 1000000;
  const semFiltros = !searchTerm && tipoAba === 'all' && !filtrosAtivos;
  // Parâmetros da listagem (a mesma RPC alimenta a tela e a exportação).
  const parametrosLista = () => ({
    p_tenant_id: activeTenantId,
    p_fazenda_id: isGlobalMode ? null : activeFarmId,
    p_busca: debouncedSearch || null,
    p_tipo: tipoAba,
    p_categorias: filterValues.categorias.length > 0 ? filterValues.categorias : null,
    p_status: filterValues.status,
    p_saldo_min: filterValues.minStock > 0 ? filterValues.minStock : null,
    p_saldo_max: filterValues.maxStock < 5000 ? filterValues.maxStock : null,
    p_custo_min: filterValues.minPrice > 0 ? filterValues.minPrice : null,
    p_custo_max: filterValues.maxPrice < 1000000 ? filterValues.maxPrice : null,
  });

  // Server-side pagination
  const [page, setPage] = useState(1);
  const [pageSize] = useState(12);

  // Auto-reabrir: restaura formulário se existe rascunho (usuário navegou sem cancelar)
  useEffect(() => {
    if (!activeTenantId || isModalOpen || !podeEscrever) {
      return;
    }
    if (hasDraftForKey(`product_form_${activeTenantId}`)) {
      setIsModalOpen(true);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId, podeEscrever]);

  const debouncedSearch = useDebounce(searchTerm, 500);

  const isReady = isGlobalMode ? !!activeTenantId : !!activeFarmId;

  // React Query fetch
  const { data: queryData = { products: [] as any[], totalCount: 0 }, isLoading: loading } =
    useQuery({
      queryKey: [
        'inventory_products',
        activeFarmId,
        activeTenantId,
        isGlobalMode,
        page,
        debouncedSearch,
        tipoAba,
        filterValues,
      ],
      queryFn: async () => {
        // Com uma fazenda selecionada o saldo é o dos depósitos DELA; os filtros (aba, categoria,
        // situação, faixa de saldo e de custo) são aplicados no servidor junto com a paginação.
        const { data, error } = await supabase.rpc('listar_insumos', {
          ...parametrosLista(),
          p_limite: pageSize,
          p_deslocamento: (page - 1) * pageSize,
        });
        if (error) {
          throw error;
        }
        const res: any = data || {};
        const mapped = (res.rows || []).map((p: any) => ({
          ...p,
          categoria: p.categoria || 'Geral',
        }));
        return { products: mapped, totalCount: Number(res.total || 0) };
      },
      enabled: isReady,
    });

  // Situação de reposição vem do banco (saldo da fazenda, já pedido e ainda não recebido):
  // o botão "solicitar compra" volta sozinho quando a compra chega e o estoque cai de novo.
  const { data: reposicao = {} } = useQuery({
    queryKey: [
      'reposicao_status',
      activeTenantId,
      activeFarmId,
      (queryData.products || []).map((p: any) => p.id).join(','),
    ],
    queryFn: async () => {
      const ids = (queryData.products || [])
        .filter((p: any) => p.tipo !== 'servico')
        .map((p: any) => p.id);
      if (!ids.length) {
        return {};
      }
      const { data, error } = await supabase.rpc('reposicao_status', {
        p_tenant_id: activeTenantId,
        p_fazenda_id: activeFarmId,
        p_produto_ids: ids,
      });
      if (error) {
        console.error('[Inventory] Erro ao ler a situação de reposição:', error);
        return {};
      }
      const mapa: Record<string, any> = {};
      (data || []).forEach((r: any) => (mapa[r.produto_id] = r));
      return mapa;
    },
    enabled: isReady && !isGlobalMode && !!activeFarmId && (queryData.products || []).length > 0,
  });
  const requestedProducts: Record<string, boolean> = Object.fromEntries(
    Object.entries(reposicao as Record<string, any>).map(([id, r]) => [
      id,
      Number(r.em_aberto) > 0 && Number(r.falta) <= 0,
    ])
  );

  // EST-19: consumo dos últimos 30 dias, para a cobertura e o ponto de pedido sugerido.
  const { data: cobertura = {} } = useQuery({
    queryKey: ['inventory_coverage', activeTenantId, activeFarmId, isGlobalMode],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('get_stock_coverage', {
        p_tenant_id: activeTenantId,
        p_fazenda_id: isGlobalMode ? null : activeFarmId,
      });
      if (error) {
        return {};
      }
      return Object.fromEntries(
        (Array.isArray(data) ? data : []).map((r: any) => [r.produto_id, r])
      ) as Record<string, { days: number; dailyConsumption: number }>;
    },
    enabled: isReady,
  });

  const { data: dashboardData } = useQuery({
    queryKey: ['inventory_dashboard_stats', activeTenantId, activeFarmId, isGlobalMode],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('get_inventory_dashboard_stats', {
        p_tenant_id: activeTenantId,
        p_fazenda_id: isGlobalMode ? null : activeFarmId,
      });
      if (error) {
        throw error;
      }
      return data;
    },
    enabled: isReady,
  });

  const { data: depositosForm = [] } = useQuery({
    queryKey: ['inventory_form_depositos', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      let query = supabase
        .from('depositos')
        .select('id, nome')
        .eq('tenant_id', activeTenantId)
        .is('deleted_at', null);
      query = applyFarmFilter(query);
      const { data, error } = await query;
      if (error) {
        throw error;
      }
      return data || [];
    },
    enabled: isReady,
  });

  const { products } = queryData;
  const { totalCount } = queryData;

  const handleOpenCreate = () => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para cadastrar itens de estoque.');
      return;
    }
    setSelectedProduct(null);
    setIsModalOpen(true);
  };

  const handleOpenEdit = async (product: any) => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para editar itens de estoque.');
      return;
    }
    // A linha da lista só traz as colunas da tabela. Abrir a edição com ela fazia o formulário
    // preencher carência, custo padrão, CEST, origem e status com o valor padrão e o salvar
    // gravava esses padrões por cima (carência de abate 35 → 0 ao mudar só o estoque mínimo).
    // Por isso a edição sempre parte do cadastro completo, lido agora do banco.
    const [cadastro, historico, embalagens, limitesFazenda] = await Promise.all([
      supabase
        .from('produtos')
        .select('*')
        .eq('id', product.id)
        .eq('tenant_id', activeTenantId)
        .maybeSingle(),
      supabase
        .from('movimentacoes_estoque')
        .select('*', { count: 'estimated', head: true })
        .eq('tenant_id', activeTenantId)
        .eq('produto_id', product.id),
      supabase
        .from('produto_embalagens')
        .select('*')
        .eq('tenant_id', activeTenantId)
        .eq('produto_id', product.id),
      // Limites próprios desta fazenda (quando houver; só com uma fazenda selecionada).
      !isGlobalMode && activeFarmId
        ? supabase
            .from('produto_parametros_fazenda')
            .select('estoque_minimo, ponto_pedido, estoque_maximo')
            .eq('tenant_id', activeTenantId)
            .eq('fazenda_id', activeFarmId)
            .eq('produto_id', product.id)
            .maybeSingle()
        : Promise.resolve({ data: null }),
    ]);
    if (cadastro.error || !cadastro.data) {
      console.error('[Inventory] Erro ao carregar o item para edição:', cadastro.error);
      toast.error('Não foi possível carregar o cadastro completo do item. Tente novamente.');
      return;
    }
    setSelectedProduct({
      ...cadastro.data,
      categoria: product.categoria,
      hasHistory: historico.count ? historico.count > 0 : false,
      embalagens: embalagens.data || [],
      limites_fazenda: (limitesFazenda as any)?.data || null,
      cadastroCompleto: true,
    });
    setIsModalOpen(true);
  };

  // Mutations
  const saveProductMutation = useMutation({
    mutationFn: async (data: any) => {
      const editando = !!selectedProduct;
      const custoPadrao = Number(data.custo_padrao) || 0;
      const campos: any = {
        nome: String(data.nome || '').trim(),
        categoria_id: data.categoria_id || null,
        unidade: data.unidade,
        peso_unitario_kg:
          data.tipo === 'servico' || ['kg', 'ton', 'g'].includes(String(data.unidade).toLowerCase())
            ? null
            : Number(data.peso_unitario_kg) > 0
              ? Number(data.peso_unitario_kg)
              : null,
        ms_pct: data.tipo !== 'servico' && Number(data.ms_pct) > 0 ? Number(data.ms_pct) : null,
        pb_pct_ms:
          data.tipo !== 'servico' && String(data.pb_pct_ms ?? '') !== ''
            ? Number(data.pb_pct_ms)
            : null,
        ndt_pct_ms:
          data.tipo !== 'servico' && String(data.ndt_pct_ms ?? '') !== ''
            ? Number(data.ndt_pct_ms)
            : null,
        fdn_pct_ms:
          data.tipo !== 'servico' && String(data.fdn_pct_ms ?? '') !== ''
            ? Number(data.fdn_pct_ms)
            : null,
        volumoso: data.tipo !== 'servico' && data.volumoso === true,
        estoque_minimo: data.tipo === 'servico' ? 0 : Number(data.estoque_minimo) || 0,
        estoque_maximo:
          data.tipo === 'servico' || String(data.estoque_maximo ?? '') === ''
            ? null
            : Number(data.estoque_maximo),
        ponto_pedido:
          data.tipo === 'servico' || String(data.ponto_pedido ?? '') === ''
            ? null
            : Number(data.ponto_pedido),
        lote_compra:
          data.tipo === 'servico' || !(Number(data.lote_compra) > 0)
            ? null
            : Number(data.lote_compra),
        prazo_reposicao_dias:
          data.tipo === 'servico' || String(data.prazo_reposicao_dias ?? '') === ''
            ? null
            : parseInt(data.prazo_reposicao_dias),
        controla_lote: data.tipo === 'servico' ? false : !!data.controla_lote,
        custo_padrao: custoPadrao,
        is_purchasable: data.is_purchasable,
        is_sellable: data.is_sellable,
        is_storable: data.tipo === 'servico' ? false : data.is_storable,
        descricao: data.descricao,
        marca: data.tipo === 'servico' ? null : data.marca,
        localizacao: data.tipo === 'servico' ? null : data.localizacao,
        ean: data.tipo === 'servico' ? null : data.ean,
        ncm: data.tipo === 'servico' ? null : data.ncm,
        cest: data.tipo === 'servico' ? null : data.cest,
        origem_mercadoria: data.tipo === 'servico' ? null : data.origem_mercadoria,
        cst_icms: data.tipo === 'servico' ? null : data.cst_icms || null,
        cst_ibs_cbs: data.tipo === 'servico' ? null : data.cst_ibs_cbs || null,
        c_class_trib: data.tipo === 'servico' ? null : data.c_class_trib || null,
        reforma_enquadramento: data.tipo === 'servico' ? null : data.reforma_enquadramento || null,
        is_active: data.is_active,
        tipo: data.tipo || 'produto',
        codigo_servico_lc116: data.tipo === 'servico' ? data.codigo_servico_lc116 : null,
        codigo_tributacao_nacional:
          data.tipo === 'servico' ? data.codigo_tributacao_nacional : null,
        cnae_associado: data.tipo === 'servico' ? data.cnae_associado : null,
        carencia_abate_dias:
          data.tipo === 'servico' ? null : parseInt(data.carencia_abate_dias) || 0,
        carencia_leite_dias:
          data.tipo === 'servico' ? null : parseInt(data.carencia_leite_dias) || 0,
        // SAN-12 / SAN-19: exigências do manejo sanitário e apresentação do fármaco.
        exige_veterinario: data.tipo === 'servico' ? false : !!data.exige_veterinario,
        // BOV-B-13: faixa de aplicação (sexo, idade, vedação em prenhes).
        faixa_sexo: data.tipo === 'servico' ? null : data.faixa_sexo || null,
        faixa_idade_min_meses:
          data.tipo === 'servico' || data.faixa_idade_min_meses === ''
            ? null
            : parseInt(data.faixa_idade_min_meses),
        faixa_idade_max_meses:
          data.tipo === 'servico' || data.faixa_idade_max_meses === ''
            ? null
            : parseInt(data.faixa_idade_max_meses),
        nao_aplicar_prenhe: data.tipo === 'servico' ? false : !!data.nao_aplicar_prenhe,
        exige_receituario: data.tipo === 'servico' ? false : !!data.exige_receituario,
        conteudo_embalagem:
          data.tipo === 'servico' ? null : parseFloat(String(data.conteudo_embalagem)) || null,
        unidade_conteudo:
          data.tipo === 'servico' ? null : String(data.unidade_conteudo || '').trim() || null,
        concentracao:
          data.tipo === 'servico' ? null : parseFloat(String(data.concentracao)) || null,
        unidade_concentracao:
          data.tipo === 'servico' ? null : String(data.unidade_concentracao || '').trim() || null,
        // EST-14: subcategoria e campos de farmácia veterinária.
        subcategoria_id: data.subcategoria_id || null,
        codigo: String(data.codigo || '').trim() || null,
        principio_ativo:
          data.tipo === 'servico' ? null : String(data.principio_ativo || '').trim() || null,
        // REP-12(c): raça do touro doador, só em produto da categoria Sêmen.
        raca_semen:
          data.tipo === 'servico' || !CATEGORIAS_SEMEN.test(String(data.categoria || ''))
            ? null
            : String(data.raca_semen || '').trim() || null,
        classe_terapeutica:
          data.tipo === 'servico' ? null : String(data.classe_terapeutica || '').trim() || null,
        via_aplicacao: data.tipo === 'servico' ? null : data.via_aplicacao || null,
        dose_padrao:
          data.tipo === 'servico' || !(Number(data.dose_padrao) > 0)
            ? null
            : Number(data.dose_padrao),
        dose_unidade:
          data.tipo === 'servico' ? null : String(data.dose_unidade || '').trim() || null,
        registro_mapa:
          data.tipo === 'servico' ? null : String(data.registro_mapa || '').trim() || null,
        fabricante: data.tipo === 'servico' ? null : String(data.fabricante || '').trim() || null,
        armazenagem: data.tipo === 'servico' ? null : data.armazenagem || null,
        exige_receita: data.tipo === 'servico' ? false : !!data.exige_receita,
        proibido_lactacao: data.tipo === 'servico' ? false : !!data.proibido_lactacao,
        // só as vias preenchidas: { "SC": { "abate": 35 } }
        carencias_via:
          data.tipo === 'servico'
            ? {}
            : Object.fromEntries(
                Object.entries((data.carencias_via ?? {}) as Record<string, { abate?: unknown }>)
                  .filter(([, v]) => Number(v?.abate) > 0)
                  .map(([via, v]) => [via, { abate: Math.trunc(Number(v.abate)) }])
              ),
        tipo_combustivel: data.tipo === 'servico' ? null : data.tipo_combustivel || null,
      };

      if (!campos.nome) {
        throw new Error('Informe o nome do item.');
      }
      if (
        (campos.ms_pct != null && campos.ms_pct > 100) ||
        [campos.pb_pct_ms, campos.ndt_pct_ms, campos.fdn_pct_ms].some(
          (v) => v != null && (v < 0 || v > 100)
        )
      ) {
        throw new Error('MS, PB e NDT devem ficar entre 0 e 100%.');
      }
      if (String(data.peso_unitario_kg ?? '') !== '' && Number(data.peso_unitario_kg) <= 0) {
        throw new Error('O peso por unidade deve ser maior que zero (ou deixe em branco).');
      }
      if (campos.estoque_minimo < 0 || campos.custo_padrao < 0) {
        throw new Error('Estoque mínimo e custo padrão não podem ser negativos.');
      }
      if ((campos.carencia_abate_dias ?? 0) < 0 || (campos.carencia_leite_dias ?? 0) < 0) {
        throw new Error('A carência não pode ser negativa.');
      }

      // Edição reaberta de uma sessão anterior (o item fica guardado no navegador) não tem o
      // cadastro completo: nesse caso não toca nos campos que a lista não traz.
      if (editando && !selectedProduct.cadastroCompleto) {
        for (const campo of [
          'custo_padrao',
          'cest',
          'origem_mercadoria',
          'cst_icms',
          'cst_ibs_cbs',
          'c_class_trib',
          'reforma_enquadramento',
          'is_active',
          'carencia_abate_dias',
          'carencia_leite_dias',
          'exige_veterinario',
          'faixa_sexo',
          'faixa_idade_min_meses',
          'faixa_idade_max_meses',
          'nao_aplicar_prenhe',
          'exige_receituario',
          'conteudo_embalagem',
          'unidade_conteudo',
          'concentracao',
          'unidade_concentracao',
          'controla_lote',
          'estoque_maximo',
          'ponto_pedido',
          'lote_compra',
          'prazo_reposicao_dias',
          'subcategoria_id',
          'codigo',
          'principio_ativo',
          'raca_semen',
          'classe_terapeutica',
          'via_aplicacao',
          'dose_padrao',
          'dose_unidade',
          'registro_mapa',
          'fabricante',
          'armazenagem',
          'exige_receita',
          'proibido_lactacao',
          'carencias_via',
          'tipo_combustivel',
        ]) {
          delete campos[campo];
        }
      }

      // Estoque inicial NÃO é gravado em produtos: o saldo vem do razão (kardex) e um número solto
      // era apagado no primeiro movimento. Entra como ENTRADA "Estoque inicial" no depósito.
      const estoqueInicial =
        !editando && data.tipo !== 'servico' && data.is_storable
          ? Number(data.estoque_atual || 0)
          : 0;
      if (estoqueInicial < 0) {
        throw new Error('O estoque inicial não pode ser negativo.');
      }
      if (estoqueInicial > 0 && !data.deposito_inicial_id) {
        throw new Error('Informe o depósito do estoque inicial.');
      }
      // O estoque inicial entrava a custo zero e puxava o custo médio para baixo (5.000 kg a
      // R$ 0 + 3.000 kg a R$ 1,10 = R$ 0,41/kg). Ele entra pelo custo padrão informado.
      if (estoqueInicial > 0 && !(custoPadrao > 0)) {
        throw new Error(
          'Informe o custo padrão do item: o estoque inicial entra por esse valor unitário.'
        );
      }
      if (estoqueInicial > 0 && data.validade_inicial && data.validade_inicial < getTodayStr()) {
        throw new Error('A validade informada para o estoque inicial já passou.');
      }

      // tenant_id e fazenda_id só entram na criação: na edição o cadastro não muda de fazenda.
      const payload: any = editando
        ? campos
        : { ...campos, ...insertPayload, estoque_atual: 0, custo_medio: 0 };

      let productId = selectedProduct?.id;

      if (selectedProduct) {
        const lidoEm = (selectedProduct as { updated_at?: string }).updated_at;
        let consulta = supabase
          .from('produtos')
          .update(payload)
          .eq('id', selectedProduct.id)
          .eq('tenant_id', activeTenantId);
        if (lidoEm) {
          consulta = consulta.eq('updated_at', lidoEm);
        }
        const { data: atualizados, error } = await consulta.select('id');
        if (error) {
          throw error;
        }
        exigirLinhaAtualizada(atualizados, lidoEm);
        // Limites da fazenda selecionada (em branco = vale o limite do item).
        if (!isGlobalMode && activeFarmId && data.tipo !== 'servico') {
          const num = (v: any) => (String(v ?? '').trim() === '' ? null : Number(v));
          const { error: pfErr } = await supabase.rpc('salvar_parametros_fazenda', {
            p_tenant_id: activeTenantId,
            p_fazenda_id: activeFarmId,
            p_produto_id: selectedProduct.id,
            p_minimo: num(data.pf_minimo),
            p_ponto_pedido: num(data.pf_ponto_pedido),
            p_maximo: num(data.pf_maximo),
          });
          if (pfErr) {
            throw pfErr;
          }
        }
      } else {
        const { data: newProd, error } = await supabase.from('produtos').insert([payload]).select();
        if (error) {
          throw error;
        }
        if (newProd && newProd[0]) {
          productId = newProd[0].id;
        }
        if (productId && estoqueInicial > 0) {
          const { data: mov, error: movErr } = await supabase.rpc(
            'registrar_movimentacao_estoque',
            {
              payload: {
                tenant_id: insertPayload.tenant_id,
                fazenda_id: insertPayload.fazenda_id,
                produto_id: productId,
                deposito_id: data.deposito_inicial_id,
                tipo: 'ENTRADA',
                quantidade: estoqueInicial,
                custo_unitario: custoPadrao,
                lote: String(data.lote_inicial || '').trim() || null,
                data_validade: data.validade_inicial || null,
                origem_destino: 'Estoque inicial (cadastro)',
                motivo: 'Estoque inicial',
                responsavel: 'Sistema',
              },
            }
          );
          if (movErr || (mov && !mov.success)) {
            // sem o saldo o cadastro fica incoerente: desfaz o produto criado agora
            await supabase
              .from('produtos')
              .update({ deleted_at: new Date().toISOString() })
              .eq('id', productId)
              .eq('tenant_id', activeTenantId);
            throw movErr || new Error(mov?.error || 'Falha ao lançar o estoque inicial.');
          }
        }
      }

      // FRO-23: categoria de mercado. Gravada à parte para o cadastro não falhar sem a coluna.
      const categoriaMercado = data.categoria_mercado || null;
      if (productId && categoriaMercado !== (selectedProduct?.categoria_mercado || null)) {
        const { error: catErr } = await supabase
          .from('produtos')
          .update({ categoria_mercado: categoriaMercado })
          .eq('id', productId)
          .eq('tenant_id', activeTenantId);
        if (catErr) {
          toast.error('A categoria de mercado não foi gravada (atualização pendente no banco).');
        }
      }

      // Salvar embalagens
      if (productId && data.embalagens) {
        // EST-15: por diferença. Os ids das embalagens são referenciados em pedidos e solicitações
        // de compra (itens[].embalagem_id): apagar tudo e regravar quebrava esse vínculo.
        const atuais = selectedProduct?.embalagens || [];
        const idsMantidos = new Set(
          (data.embalagens as any[]).filter((e) => e.id).map((e) => String(e.id))
        );
        const removidas = atuais
          .filter((e: any) => !idsMantidos.has(String(e.id)))
          .map((e: any) => e.id);
        if (removidas.length > 0) {
          const { error: delErr } = await supabase
            .from('produto_embalagens')
            .delete()
            .in('id', removidas)
            .eq('produto_id', productId);
          if (delErr) {
            throw delErr;
          }
        }
        for (const emb of data.embalagens as any[]) {
          if (emb.id) {
            const { error: upErr } = await supabase
              .from('produto_embalagens')
              .update({ descricao: emb.descricao, fator: Number(emb.fator) })
              .eq('id', emb.id)
              .eq('produto_id', productId);
            if (upErr) {
              throw upErr;
            }
          } else {
            const { error: insErr } = await supabase.from('produto_embalagens').insert({
              produto_id: productId,
              descricao: emb.descricao,
              fator: Number(emb.fator),
              tenant_id: insertPayload.tenant_id,
              fazenda_id: insertPayload.fazenda_id,
            });
            if (insErr) {
              throw insErr;
            }
          }
        }
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['inventory_products'] });
      queryClient.invalidateQueries({ queryKey: ['inventory_dashboard_stats'] });
      setIsModalOpen(false);
      toast.success(selectedProduct ? 'Item atualizado!' : 'Item cadastrado!');
    },
    onError: (err: any) => {
      console.error('[Inventory] Erro ao salvar item:', err);
      toast.error(`Não foi possível salvar o item: ${traduzErroEstoque(err.message)}`);
    },
  });

  const handleSubmit = async (data: any) => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para cadastrar ou editar itens de estoque.');
      return;
    }
    if (!canCreate && !selectedProduct) {
      toast.error(
        '⚠️ Selecione uma unidade específica para cadastrar um novo produto. No modo Visão Global, a fazenda deve ser definida.'
      );
      return;
    }
    saveProductMutation.mutate(data);
  };

  const isSubmitting = saveProductMutation.isPending;

  const processMovementMutation = useMutation({
    mutationFn: async (data: any) => {
      if (!activeFarm) {
        throw new Error('Unidade não selecionada');
      }
      // O MovementForm envia { ...cabeçalho, items }; a RPC antiga (process_fifo_movement)
      // lia campos soltos e falhava. Mesmo caminho da tela de Movimentações.
      const montado = montarPayloadsMovimentacao(data, activeFarm);
      if ('erro' in montado) {
        throw new Error(montado.erro);
      }
      await registrarMovimentacoes(montado.payloads);
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['inventory_products'] });
      setIsMovementModalOpen(false);
      toast.success('Movimentação registrada com sucesso!');
    },
    onError: (err: any) => {
      console.error('[Inventory] Erro ao registrar movimentação:', err);
      toast.error(`❌ Erro ao registrar movimentação: ${traduzErroEstoque(err.message)}`);
    },
  });

  const handleMovementSubmit = async (data: any) => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para lançar movimentações de estoque.');
      return;
    }
    processMovementMutation.mutate(data);
  };

  const handleExport = async (format: 'csv' | 'excel' | 'pdf') => {
    const loadingToast = toast.loading('Gerando exportação...');
    const porFazenda = !isGlobalMode && !!activeFarmId;

    try {
      // O cadastro de insumos é da empresa; com uma fazenda selecionada o saldo exibido (e exportado)
      // é o dos depósitos dela, igual à tela. Filtrar por produtos.fazenda_id (fazenda do cadastro)
      // omitia insumos cadastrados em outra fazenda mas estocados nesta.
      // Mesma consulta da tela (mesmos filtros), lida em páginas.
      const TAM = 500;
      const filteredData: any[] = [];
      for (let from = 0; ; from += TAM) {
        const { data, error } = await supabase.rpc('listar_insumos', {
          ...parametrosLista(),
          p_busca: searchTerm || null,
          p_limite: TAM,
          p_deslocamento: from,
        });
        if (error) {
          throw error;
        }
        const rows: any[] = (data as any)?.rows || [];
        filteredData.push(
          ...rows.map((p: any) => ({
            ...p,
            categoria: p.categoria || 'Geral',
            saldo_empresa: Number(p.estoque_total_empresa || 0),
          }))
        );
        if (rows.length < TAM) {
          break;
        }
      }

      if (filteredData.length === 0) {
        toast.dismiss(loadingToast);
        toast.error('Nenhum insumo para exportar com os filtros atuais.');
        return;
      }

      const escopo = porFazenda ? activeFarm?.name || 'Fazenda selecionada' : 'Todas as fazendas';
      const exportData = filteredData.map((item) => {
        const linha: Record<string, string | number> = {
          Nome: item.nome,
          Categoria: item.categoria,
          Marca: item.marca || '-',
          Unidade: item.unidade,
          Escopo: escopo,
          Estoque_Atual: item.estoque_atual || 0,
        };
        if (porFazenda) {
          linha.Estoque_Total_Empresa = item.saldo_empresa;
        }
        linha.Estoque_Minimo = item.estoque_minimo || 0;
        linha.Custo_Medio = item.custo_medio || 0;
        linha.Valor_Total = Number(item.estoque_atual || 0) * Number(item.custo_medio || 0);
        linha.Localizacao = item.localizacao || 'Geral';
        return linha;
      });

      toast.dismiss(loadingToast);
      if (format === 'csv') {
        exportToCSV(exportData, 'inventario_produtos');
      } else if (format === 'excel') {
        exportToExcel(exportData, 'inventario_produtos');
      } else if (format === 'pdf') {
        exportToPDF(exportData, 'inventario_produtos', 'Relatório de Inventário de Insumos');
      }
    } catch (err) {
      console.error('[Inventory] Erro na exportação:', err);
      toast.dismiss(loadingToast);
      toast.error('Erro ao buscar dados para exportação');
    }
  };

  const deleteProductMutation = useMutation({
    mutationFn: async (item: any) => {
      const { count } = await supabase
        .from('movimentacoes_estoque')
        .select('*', { count: 'estimated', head: true })
        .eq('tenant_id', activeTenantId)
        .eq('produto_id', item.id);
      const hasHistory = count ? count > 0 : false;

      if (!hasHistory) {
        const isConfirmed = await confirm({
          title: 'Atenção',
          description: `Tem certeza que deseja excluir permanentemente o item "${item.nome}"?`,
          confirmText: 'Confirmar',
          cancelText: 'Cancelar',
          variant: 'danger',
        });
        if (!isConfirmed) {
          return { cancelled: true };
        }
        const { error } = await supabase
          .from('produtos')
          .update({ deleted_at: new Date().toISOString() })
          .eq('id', item.id)
          .eq('tenant_id', activeTenantId);
        if (error) {
          throw error;
        }
        return { type: 'hard' };
      }
      // A trava vale para o saldo da EMPRESA (a tela mostra só o da fazenda ativa).
      const saldoEmpresa = Number(item.estoque_total_empresa ?? item.estoque_atual ?? 0);
      if (item.is_storable && saldoEmpresa > 0) {
        throw new Error(
          `Não é possível inativar o item "${item.nome}" pois ele possui histórico e saldo em estoque. Zere o estoque antes de inativar.`
        );
      }
      const isConfirmed = await confirm({
        title: 'Atenção',
        description: `O item "${item.nome}" possui histórico no sistema e não pode ser excluído. Deseja inativá-lo para que não apareça mais nas rotinas?`,
        confirmText: 'Confirmar',
        cancelText: 'Cancelar',
        variant: 'danger',
      });
      if (!isConfirmed) {
        return { cancelled: true };
      }

      const { error } = await supabase
        .from('produtos')
        .update({ is_active: false })
        .eq('id', item.id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
      return { type: 'soft' };
    },
    onSuccess: (res) => {
      if (res?.cancelled) {
        return;
      }
      queryClient.invalidateQueries({ queryKey: ['inventory_products'] });
      toast.success(
        res.type === 'hard' ? 'Item excluído com sucesso!' : 'Item inativado com sucesso!'
      );
    },
    onError: (err: any) => {
      toast.error(`❌ Erro na operação: ${err.message}`);
    },
  });

  const handleDelete = async (item: any) => {
    if (!podeExcluir) {
      toast.error('Seu perfil não tem permissão para excluir itens de estoque.');
      return;
    }
    deleteProductMutation.mutate(item);
  };

  const autoPurchaseMutation = useMutation({
    mutationFn: async (product: any) => {
      const farmId = activeFarmId || activeFarm?.id;
      const tenantId = activeTenantId || activeFarm?.tenantId;

      if (!farmId || !tenantId) {
        throw new Error('Selecione uma fazenda específica para solicitar a compra.');
      }

      const payload = {
        p_produto_id: product.id,
        p_fazenda_id: farmId,
        p_tenant_id: tenantId,
      };

      const { error, data } = await supabase.rpc('generate_auto_purchase_request', payload);

      if (error) {
        throw error;
      }
      return product.id;
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['reposicao_status'] });
      toast.success('Solicitação de compra gerada com sucesso!');
    },
    onError: (err: any) => {
      console.error('[Inventory] Erro ao solicitar compra:', err);
      toast.error(`❌ Erro ao solicitar compra: ${err.message || 'Erro desconhecido'}`);
    },
  });

  const handleAutoPurchaseRequest = async (product: any) => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para solicitar compras.');
      return;
    }
    autoPurchaseMutation.mutate(product);
  };

  const requestLoading = {
    ...Object.fromEntries(
      (products || []).map((p: any) => [
        p.id,
        autoPurchaseMutation.isPending && autoPurchaseMutation.variables?.id === p.id,
      ])
    ),
  };

  const handleViewHistory = async (product: any) => {
    setIsHistoryModalOpen(true);
    setHistoryLoading(true);

    const { data, error } = await supabase
      .from('movimentacoes_estoque')
      .select('*')
      .eq('tenant_id', activeTenantId)
      .eq('produto_id', product.id)
      .is('deleted_at', null)
      .order('created_at', { ascending: false })
      .limit(30);

    if (error) {
      console.error('[Inventory] Erro ao carregar o dossiê:', error);
      toast.error('Não foi possível carregar o histórico deste item.');
    }
    if (data) {
      // O razão grava ENTRADA/SAIDA (nunca 'IN'): antes toda entrada aparecia como "Saída para Consumo".
      setHistoryItems(
        data.map((m) => {
          const entrada = String(m.tipo).toUpperCase() === 'ENTRADA';
          const obs = String(m.observacao || '');
          const estorno = obs.startsWith('estorno_de:');
          const transferencia = obs.startsWith('transfer_id:');
          const inventario = m.origem === 'INVENTARIO';
          const titulo = estorno
            ? entrada
              ? 'Estorno de saída'
              : 'Estorno de entrada'
            : transferencia
              ? entrada
                ? 'Transferência recebida'
                : 'Transferência enviada'
              : inventario
                ? entrada
                  ? 'Ajuste de inventário (sobra)'
                  : 'Ajuste de inventário (falta)'
                : entrada
                  ? 'Entrada de estoque'
                  : 'Saída de estoque';
          const detalhe = [
            m.lote ? `Lote ${m.lote}` : null,
            m.data_validade ? `vence ${formatDateBR(m.data_validade)}` : null,
            m.origem_destino && !estorno && !transferencia
              ? String(m.origem_destino).slice(0, 60)
              : null,
          ]
            .filter(Boolean)
            .join(' · ');
          return {
            id: m.id,
            date: m.data_movimentacao || m.created_at,
            title: titulo,
            subtitle: `Qtd: ${formatNumber(Number(m.quantidade))} ${product.unidade}${detalhe ? ` · ${detalhe}` : ''}`,
            value: `R$ ${formatNumber(Number(m.quantidade) * Number(m.custo_unitario || 0))}`,
            status: entrada ? 'success' : 'warning',
          };
        })
      );
    }
    setHistoryLoading(false);
  };

  const currentProducts = products || [];

  const stats = [
    {
      label: 'Capital Imobilizado',
      value: dashboardData
        ? `R$ ${formatNumber(Number(dashboardData.capital_imobilizado))}`
        : '---',
      icon: DollarSign,
      color: '#10b981',
      progress:
        dashboardData && Number(dashboardData.capital_imobilizado) > 0
          ? Math.min(100, Math.log10(Number(dashboardData.capital_imobilizado)) * 15)
          : 0,
      trend: 'up' as const,
      change: 'Patrimônio em Insumos',
      periodLabel: 'Atual',
    },
    {
      label: 'Ruptura de Estoque',
      value: dashboardData ? dashboardData.itens_ruptura : '---',
      icon: AlertTriangle,
      color: '#ef4444',
      progress:
        dashboardData && totalCount > 0
          ? (Number(dashboardData.itens_ruptura) / totalCount) * 100
          : 0,
      trend: 'down' as const,
      change:
        dashboardData && dashboardData.itens_ruptura > 0
          ? 'Itens abaixo do mínimo'
          : 'Sem rupturas',
      periodLabel: 'Ação Necessária',
    },
    {
      rota: '/estoque/lotes?faixa=ate30',
      label: 'Maturidade (30d)',
      value: dashboardData ? `${dashboardData.itens_maturidade} itens` : '---',
      icon: FlaskConical,
      color: '#f59e0b',
      progress:
        dashboardData && totalCount > 0
          ? (Number(dashboardData.itens_maturidade) / totalCount) * 100
          : 0,
      trend: undefined,
      change:
        dashboardData && Number(dashboardData.itens_vencidos) > 0
          ? `${dashboardData.itens_vencidos} com lote vencido`
          : `Lotes que vencem em ${dashboardData?.dias_alerta_vencimento || 30} dias`,
      periodLabel: 'Monitoramento Lote',
    },
    {
      label: 'Giro de Estoque',
      value:
        dashboardData && dashboardData.giro_anual !== undefined
          ? `${Number(dashboardData.giro_anual).toFixed(1)}x`
          : '---',
      icon: Zap,
      color: '#3b82f6',
      progress: dashboardData ? Math.min(100, Number(dashboardData.giro_anual || 0) * 10) : 0,
      trend: 'up' as const,
      change: 'Consumo 90d projetado no ano',
      periodLabel: 'Giro anual',
    },
  ];

  const columns = [
    {
      header: 'Insumo / Código',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <div style={{ display: 'flex', alignItems: 'center', gap: '6px' }}>
            <span className="main-text" style={{ fontWeight: 800, color: '#1e293b' }}>
              {item.nome}
            </span>
            {item.is_active === false && (
              <span
                style={{
                  fontSize: '9px',
                  fontWeight: 800,
                  color: 'white',
                  background: '#94a3b8',
                  padding: '1px 6px',
                  borderRadius: '4px',
                  textTransform: 'uppercase',
                }}
              >
                Inativo
              </span>
            )}
            {item.tipo === 'servico' && (
              <span
                style={{
                  fontSize: '9px',
                  fontWeight: 800,
                  color: 'white',
                  background: 'hsl(var(--brand))',
                  padding: '1px 6px',
                  borderRadius: '4px',
                  textTransform: 'uppercase',
                }}
              >
                Serviço
              </span>
            )}
          </div>
          <span
            className="sub-meta"
            style={{ color: '#64748b', fontSize: '10px', fontWeight: 600 }}
          >
            {item.codigo ? `Cód: ${item.codigo}` : `ID: ${item.id?.slice(0, 8).toUpperCase()}`}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Categoria & Marca',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span style={{ fontSize: '12px', fontWeight: 600, color: '#334155' }}>
            {item.categoria}
          </span>
          <span
            className="sub-meta"
            style={{
              color: '#94a3b8',
              fontSize: '9px',
              fontWeight: 700,
              textTransform: 'uppercase',
            }}
          >
            {item.tipo === 'servico' ? 'Serviço' : item.marca || 'Sem Marca'}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Localização / Armazém',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span style={{ fontSize: '12px', fontWeight: 600, color: '#334155' }}>
            {item.tipo === 'servico'
              ? 'Sem Almoxarifado'
              : item.localizacao || 'Almoxarifado Geral'}
          </span>
          <span
            className="sub-meta"
            style={{
              color: '#94a3b8',
              fontSize: '9px',
              fontWeight: 700,
              textTransform: 'uppercase',
            }}
          >
            {item.tipo === 'servico' ? 'Mão de Obra / Execução' : 'Estoque Físico'}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Saldo & Nível de Estoque',
      accessor: (item: any) => {
        if (item.tipo === 'servico') {
          return (
            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: '6px',
                color: '#64748b',
                fontSize: '11.5px',
                fontWeight: 700,
              }}
            >
              <Zap size={13} style={{ color: 'hsl(var(--brand))' }} />
              <span>Não Estocável</span>
            </div>
          );
        }
        const atual = Number(item.estoque_atual || 0);
        const max = Number(item.estoque_maximo || 0);
        const min = Number(item.estoque_minimo || 0);
        // Crítico = mínimo definido e saldo abaixo dele (igual ao indicador do servidor).
        const isCritical = min > 0 && atual < min;
        // EST-28: sem estoque máximo cadastrado não há o que medir: a barra some em vez de mostrar 50%.
        const capacityPercent = max > 0 ? Math.min(100, (atual / max) * 100) : null;
        const cob = (cobertura as Record<string, any>)[item.id];
        const sugerido = pontoPedidoSugerido(cob?.dailyConsumption, item.prazo_reposicao_dias);

        return (
          <div
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: '4px',
              minWidth: '135px',
              textAlign: 'left',
            }}
          >
            <div
              style={{
                display: 'flex',
                justifyContent: 'space-between',
                alignItems: 'center',
                fontSize: '10px',
                fontWeight: 900,
                color: '#64748b',
              }}
            >
              <span style={{ display: 'flex', alignItems: 'center', gap: '4px', color: '#1e293b' }}>
                <Package size={12} color={isCritical ? '#f43f5e' : '#6366f1'} />
                {atual} {item.unidade || 'un'}
              </span>
              {capacityPercent !== null && (
                <span style={{ color: isCritical ? '#f43f5e' : '#10b981' }}>
                  {capacityPercent.toFixed(0)}%
                </span>
              )}
            </div>
            {capacityPercent !== null && (
              <div
                style={{
                  height: '6px',
                  width: '100%',
                  backgroundColor: '#f1f5f9',
                  borderRadius: '99px',
                  overflow: 'hidden',
                }}
              >
                <div
                  style={{
                    height: '100%',
                    transition: 'width 0.5s',
                    backgroundColor: isCritical
                      ? '#f43f5e'
                      : capacityPercent > 80
                        ? '#10b981'
                        : '#6366f1',
                    width: `${capacityPercent}%`,
                  }}
                />
              </div>
            )}
            {cob && (
              <span style={{ fontSize: '9.5px', fontWeight: 700, color: '#64748b' }}>
                Cobertura: {cob.days} d
                {sugerido !== null &&
                  ` · ponto sugerido ${sugerido} (informado ${item.ponto_pedido ?? '—'})`}
              </span>
            )}
          </div>
        );
      },
      align: 'left' as const,
    },
    {
      header: 'Custo Médio & Total',
      accessor: (item: any) => {
        if (item.tipo === 'servico') {
          return (
            <div
              style={{
                display: 'flex',
                flexDirection: 'column',
                alignItems: 'center',
                justifyContent: 'center',
                gap: '2px',
              }}
            >
              <span style={{ fontSize: '12px', fontWeight: 900, color: '#059669' }}>
                {Number(item.custo_medio || 0).toLocaleString('pt-BR', {
                  style: 'currency',
                  currency: 'BRL',
                })}
              </span>
              <span
                className="sub-meta"
                style={{ fontSize: '9px', textTransform: 'uppercase', color: '#94a3b8' }}
              >
                Por {item.unidade || 'un'}
              </span>
            </div>
          );
        }
        const totalValue = Number(item.estoque_atual || 0) * Number(item.custo_medio || 0);
        return (
          <div
            style={{
              display: 'flex',
              flexDirection: 'column',
              alignItems: 'center',
              justifyContent: 'center',
              gap: '2px',
            }}
          >
            <span style={{ fontSize: '12px', fontWeight: 900, color: '#059669' }}>
              {totalValue.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}
            </span>
            <span
              className="sub-meta"
              style={{ fontSize: '9px', textTransform: 'uppercase', color: '#94a3b8' }}
            >
              {Number(item.custo_medio || 0).toLocaleString('pt-BR', {
                style: 'currency',
                currency: 'BRL',
              })}{' '}
              / {item.unidade || 'un'}
            </span>
          </div>
        );
      },
      align: 'center' as const,
    },
    {
      header: 'Status Reposição',
      accessor: (item: any) => {
        if (item.tipo === 'servico') {
          return (
            <div style={{ display: 'flex', justifyContent: 'center' }}>
              <span className="status-pill success">Ativo</span>
            </div>
          );
        }
        return (
          <div style={{ display: 'flex', justifyContent: 'center' }}>
            <span
              className={`status-pill ${Number(item.estoque_atual || 0) < Number(item.estoque_minimo || 0) ? 'danger' : 'success'}`}
            >
              {Number(item.estoque_atual || 0) < Number(item.estoque_minimo || 0)
                ? 'Reposição'
                : 'Disponível'}
            </span>
          </div>
        );
      },
      align: 'center' as const,
    },
  ];

  return (
    <div className="inventory-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Estoque & Insumos', href: '/estoque/dashboard' },
              { label: 'Insumos & Serviços' },
            ]}
          />
          <h1 className="page-title">Insumos & Serviços</h1>
          <p className="page-subtitle">
            Rastreabilidade de estoque, custo médio e predição de suprimentos em tempo real.
          </p>
        </div>
        {podeEscrever && (
          <div className="page-actions">
            <button
              className="glass-btn secondary"
              onClick={() => {
                if (!activeFarmId || isGlobalMode) {
                  toast.error(
                    '⚠️ Selecione uma unidade/fazenda específica no menu superior para lançar movimentações. Não é possível movimentar no modo Visão Global.'
                  );
                  return;
                }
                setIsMovementModalOpen(true);
              }}
            >
              <ArrowRightLeft size={18} />
              MOVIMENTAÇÃO
            </button>
            <button className="primary-btn" onClick={handleOpenCreate}>
              <Plus size={18} />
              NOVO ITEM
            </button>
          </div>
        )}
      </header>

      <div className="next-gen-kpi-grid">
        {loading
          ? Array(4)
              .fill(0)
              .map((_, i) => (
                <TauzeStatCard
                  key={i}
                  loading={true}
                  label=""
                  value=""
                  icon={Package}
                  color=""
                  periodLabel="Estoque Atual"
                />
              ))
          : stats.map((stat, idx) => (
              <TauzeStatCard
                key={idx}
                label={stat.label}
                value={stat.value}
                icon={stat.icon}
                color={stat.color}
                progress={stat.progress}
                change={stat.change}
                periodLabel={stat.periodLabel}
                trend={stat.trend}
                onClick={(stat as any).rota ? () => navigate((stat as any).rota) : undefined}
              />
            ))}
      </div>

      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          {(
            [
              { key: 'all', label: 'Todos' },
              { key: 'produto', label: 'Insumos' },
              { key: 'servico', label: 'Serviços' },
            ] as const
          ).map(({ key, label }) => (
            <button
              key={key}
              className={`tauze-tab-item ${tipoAba === key ? 'active' : ''}`}
              onClick={() => {
                setTipoAba(key);
                setPage(1);
              }}
            >
              {label}
            </button>
          ))}
        </div>

        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Pesquisar insumos por nome ou categoria..."
            value={searchTerm}
            onChange={(e) => setSearchTerm(e.target.value)}
          />
        </div>

        <div className="view-mode-toggle">
          <button
            className={`view-btn ${viewMode === 'list' ? 'active' : ''}`}
            onClick={() => setViewMode('list')}
            title="Visualização em Lista"
          >
            <ListIcon size={18} />
          </button>
          <button
            className={`view-btn ${viewMode === 'grid' ? 'active' : ''}`}
            onClick={() => setViewMode('grid')}
            title="Visualização em Cards"
          >
            <LayoutGrid size={18} />
          </button>
        </div>

        <div className="tauze-filter-group">
          <button
            className={`icon-btn-secondary ${showAdvancedFilters ? 'active' : ''}`}
            title="Filtros Avançados"
            onClick={() => setShowAdvancedFilters(!showAdvancedFilters)}
          >
            <Filter size={20} />
          </button>
          <div className="export-dropdown-container">
            <button
              className="icon-btn-secondary"
              title="Exportar"
              onClick={() => {
                const menu = document.getElementById('export-menu-inventory');
                if (menu) {
                  menu.classList.toggle('active');
                }
              }}
            >
              <FileText size={20} />
            </button>
            <div id="export-menu-inventory" className="export-menu">
              <button
                onClick={() => {
                  handleExport('csv');
                  document.getElementById('export-menu-inventory')?.classList.remove('active');
                }}
              >
                Excel (.CSV)
              </button>
              <button
                onClick={() => {
                  handleExport('excel');
                  document.getElementById('export-menu-inventory')?.classList.remove('active');
                }}
              >
                Excel (.xlsx)
              </button>
              <button
                onClick={() => {
                  handleExport('pdf');
                  document.getElementById('export-menu-inventory')?.classList.remove('active');
                }}
              >
                PDF
              </button>
            </div>
          </div>
        </div>
      </div>

      <InventoryFilterModal
        isOpen={showAdvancedFilters}
        onClose={() => setShowAdvancedFilters(false)}
        filters={filterValues}
        setFilters={(f: any) => {
          setFilterValues(f);
          setPage(1);
        }}
      />

      <div className="management-content">
        {viewMode === 'list' ? (
          <ModernTable
            mobileCards
            emptyState={
              semFiltros ? (
                <EmptyState
                  title="Nenhum item cadastrado"
                  description="Esta unidade ainda não possui insumos ou serviços cadastrados. Cadastre o primeiro item para iniciar o monitoramento."
                  actionLabel={podeEscrever ? 'Novo Item' : undefined}
                  onAction={podeEscrever ? handleOpenCreate : undefined}
                  icon={Package}
                />
              ) : (
                <EmptyState
                  title="Nenhum registro encontrado"
                  description="Sua busca não retornou resultados."
                  icon={Search}
                />
              )
            }
            data={products}
            columns={columns}
            loading={loading}
            hideHeader={true}
            totalCount={totalCount}
            currentPage={page}
            onPageChange={setPage}
            itemsPerPage={pageSize}
            searchPlaceholder="Filtrar base de insumos..."
            actions={(item) => {
              const isCritical =
                Number(item.estoque_minimo || 0) > 0 &&
                Number(item.estoque_atual || 0) < Number(item.estoque_minimo || 0);
              const isRequested = requestedProducts[item.id];
              const isLoading = requestLoading[item.id];

              return (
                <div className="modern-actions">
                  {isCritical && podeEscrever && (
                    <button
                      className={`action-dot ${isRequested ? 'success' : 'warning'}`}
                      onClick={() => !isRequested && !isLoading && handleAutoPurchaseRequest(item)}
                      title={isRequested ? 'Compra Solicitada' : 'Solicitar Compra'}
                      disabled={isRequested || isLoading}
                      style={{
                        borderColor: isRequested ? '#10b981' : '#f59e0b',
                        color: isRequested ? '#10b981' : '#f59e0b',
                        background: isRequested
                          ? 'rgba(16, 185, 129, 0.1)'
                          : 'rgba(245, 158, 11, 0.1)',
                        cursor: isRequested ? 'default' : 'pointer',
                      }}
                    >
                      {isLoading ? (
                        <motion.div
                          animate={{ rotate: 360 }}
                          transition={{ repeat: Infinity, ease: 'linear', duration: 1 }}
                          style={{
                            width: '14px',
                            height: '14px',
                            border: '2px solid currentColor',
                            borderTopColor: 'transparent',
                            borderRadius: '50%',
                          }}
                        />
                      ) : isRequested ? (
                        <CheckCircle2 size={18} />
                      ) : (
                        <ShoppingCart size={18} />
                      )}
                    </button>
                  )}
                  <button
                    className="action-dot info"
                    onClick={() => handleViewHistory(item)}
                    title="Logs"
                  >
                    <ArrowRightLeft size={18} />
                  </button>
                  {podeEscrever && (
                    <button
                      className="action-dot edit"
                      onClick={() => handleOpenEdit(item)}
                      title="Editar"
                    >
                      <Edit3 size={18} />
                    </button>
                  )}
                  {podeExcluir && (
                    <button
                      className="action-dot delete"
                      onClick={() => handleDelete(item)}
                      title="Excluir/Inativar"
                    >
                      <Trash2 size={18} />
                    </button>
                  )}
                </div>
              );
            }}
          />
        ) : (
          <motion.div initial={{ opacity: 0 }} animate={{ opacity: 1 }} className="user-cards-grid">
            {products.length === 0 ? (
              <div
                className="user-card-premium"
                style={{
                  display: 'flex',
                  flexDirection: 'column',
                  alignItems: 'center',
                  justifyContent: 'center',
                  padding: '20px',
                  textAlign: 'center',
                  gap: '6px',
                  minHeight: '180px',
                  height: '100%',
                  boxShadow: 'none',
                }}
              >
                <div
                  style={{
                    margin: 0,
                    width: '40px',
                    height: '40px',
                    backgroundColor: 'rgba(16, 185, 129, 0.1)',
                    color: '#10b981',
                    borderRadius: '12px',
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'center',
                  }}
                >
                  {semFiltros ? <Package size={22} /> : <Search size={22} />}
                </div>
                <h3
                  style={{
                    fontSize: '14px',
                    fontWeight: 800,
                    color: 'hsl(var(--text-main))',
                    margin: 0,
                  }}
                >
                  {semFiltros ? 'Nenhum item cadastrado' : 'Nenhum registro encontrado'}
                </h3>
                <p
                  style={{
                    fontSize: '10.5px',
                    color: '#64748b',
                    margin: 0,
                    lineHeight: '1.3',
                    maxWidth: '260px',
                  }}
                >
                  {semFiltros
                    ? 'Não há insumos ou serviços cadastrados nesta unidade.'
                    : 'Sua busca não retornou resultados.'}
                </p>
                {semFiltros && podeEscrever && (
                  <button
                    className="primary-btn"
                    onClick={handleOpenCreate}
                    style={{
                      fontSize: '10.5px',
                      padding: '6px 12px',
                      height: '30px',
                      marginTop: '4px',
                      minHeight: 'auto',
                    }}
                  >
                    <Plus size={12} />
                    <span>NOVO ITEM</span>
                  </button>
                )}
              </div>
            ) : (
              products.map((p: any) => {
                const isService = p.tipo === 'servico';
                const isCritical =
                  !isService &&
                  Number(p.estoque_minimo || 0) > 0 &&
                  Number(p.estoque_atual) < Number(p.estoque_minimo);

                const getIcon = (cat: string) => {
                  if (isService) {
                    return <Zap size={32} style={{ color: 'hsl(var(--brand))' }} />;
                  }
                  if (cat?.includes('Semente')) {
                    return <Wheat size={32} />;
                  }
                  if (cat?.includes('Vacina') || cat?.includes('Medicamento')) {
                    return <FlaskConical size={32} />;
                  }
                  if (cat?.includes('Combustível')) {
                    return <Zap size={32} />;
                  }
                  return <Package size={32} />;
                };

                return (
                  <motion.div
                    key={p.id}
                    initial={{ opacity: 0, y: 10 }}
                    animate={{ opacity: 1, y: 0 }}
                    className={`user-card-premium ${isCritical ? 'stopped-badge' : 'active'}`}
                  >
                    <div className="card-left-section">
                      <div className="card-avatar">{getIcon(p.categoria)}</div>
                      <div className="card-bottom-actions">
                        <button
                          className="action-icon-btn info"
                          onClick={() => handleViewHistory(p)}
                          title="Dossiê"
                        >
                          <ArrowRightLeft size={14} />
                        </button>
                        {podeEscrever && (
                          <button
                            className="action-icon-btn edit"
                            onClick={() => handleOpenEdit(p)}
                            title="Editar"
                          >
                            <Edit3 size={14} />
                          </button>
                        )}
                        {podeExcluir && (
                          <button
                            className="action-icon-btn delete"
                            onClick={() => handleDelete(p)}
                            title="Excluir/Inativar"
                          >
                            <Trash2 size={14} />
                          </button>
                        )}
                        {isCritical && podeEscrever && (
                          <button
                            className={`action-icon-btn ${requestedProducts[p.id] ? 'success' : 'warning'}`}
                            onClick={() =>
                              !requestedProducts[p.id] &&
                              !requestLoading[p.id] &&
                              handleAutoPurchaseRequest(p)
                            }
                            title={
                              requestedProducts[p.id] ? 'Compra Solicitada' : 'Solicitar Compra'
                            }
                            disabled={requestedProducts[p.id] || requestLoading[p.id]}
                            style={{
                              borderColor: requestedProducts[p.id] ? '#10b981' : '#f59e0b',
                              color: requestedProducts[p.id] ? '#10b981' : '#f59e0b',
                              background: requestedProducts[p.id]
                                ? 'rgba(16, 185, 129, 0.1)'
                                : 'rgba(245, 158, 11, 0.1)',
                              cursor: requestedProducts[p.id] ? 'default' : 'pointer',
                            }}
                          >
                            {requestLoading[p.id] ? (
                              <motion.div
                                animate={{ rotate: 360 }}
                                transition={{ repeat: Infinity, ease: 'linear', duration: 1 }}
                                style={{
                                  width: '12px',
                                  height: '12px',
                                  border: '2px solid currentColor',
                                  borderTopColor: 'transparent',
                                  borderRadius: '50%',
                                }}
                              />
                            ) : requestedProducts[p.id] ? (
                              <CheckCircle2 size={14} />
                            ) : (
                              <ShoppingCart size={14} />
                            )}
                          </button>
                        )}
                      </div>
                    </div>

                    <div className="card-main-content">
                      <div className="card-header-info">
                        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px' }}>
                          <h3
                            style={{
                              fontSize: '16px',
                              fontWeight: 800,
                              color: 'hsl(var(--text-main))',
                              margin: 0,
                            }}
                          >
                            {p.nome}
                          </h3>
                          <span className="card-role-badge" style={{ marginTop: '4px' }}>
                            {isService ? 'SERVIÇO' : p.categoria || 'INSUMO'}
                          </span>
                        </div>
                        <span
                          className={`status-pill mini ${isCritical ? 'stopped' : 'active'}`}
                          style={{ fontSize: '8px', padding: '4px 8px', borderRadius: '6px' }}
                        >
                          {isService ? '✓ Ativo' : isCritical ? '⚠️ Reposição' : '✓ Disponível'}
                        </span>
                      </div>

                      <div className="card-meta-grid" style={{ gap: '6px', marginTop: '8px' }}>
                        {isService ? (
                          <div className="meta-item">
                            <Zap
                              size={12}
                              className="meta-icon"
                              style={{ color: 'hsl(var(--brand))' }}
                            />
                            <span style={{ fontWeight: 800, color: '#475569' }}>
                              Serviço Não Estocável
                            </span>
                          </div>
                        ) : (
                          <>
                            <div className="meta-item">
                              <Package size={12} className="meta-icon" />
                              <span
                                style={{
                                  fontWeight: 800,
                                  color: isCritical ? '#ef4444' : '#16a34a',
                                }}
                              >
                                Saldo: {p.estoque_atual || 0} {p.unidade} (Min:{' '}
                                {p.estoque_minimo || 0})
                              </span>
                            </div>

                            <div style={{ marginTop: '4px', marginBottom: '4px' }}>
                              <div
                                style={{
                                  height: '6px',
                                  width: '100%',
                                  backgroundColor: '#f1f5f9',
                                  borderRadius: '99px',
                                  overflow: 'hidden',
                                }}
                              >
                                <div
                                  style={{
                                    height: '100%',
                                    transition: 'width 0.5s',
                                    backgroundColor: isCritical ? '#ef4444' : '#10b981',
                                    width: `${Math.min(100, ((p.estoque_atual || 0) / (p.estoque_minimo * 2 || 1)) * 100)}%`,
                                  }}
                                />
                              </div>
                            </div>
                          </>
                        )}

                        <div className="meta-item">
                          <DollarSign size={12} className="meta-icon" />
                          <span>
                            {isService ? 'Valor / Custo' : 'Custo Médio'}:{' '}
                            {Number(p.custo_medio || 0).toLocaleString('pt-BR', {
                              style: 'currency',
                              currency: 'BRL',
                            })}
                            {isService ? ` por ${p.unidade}` : ''}
                          </span>
                        </div>

                        {!isService && (
                          <div style={{ display: 'flex', gap: '4px', marginTop: '4px' }}>
                            <span
                              style={{
                                fontSize: '9px',
                                fontWeight: 900,
                                background: '#ecfdf5',
                                color: '#059669',
                                padding: '4px 8px',
                                borderRadius: '6px',
                              }}
                            >
                              Ativo:{' '}
                              {(
                                Number(p.estoque_atual || 0) * Number(p.custo_medio || 0)
                              ).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}
                            </span>
                          </div>
                        )}
                      </div>
                      <div
                        className="card-footer-meta"
                        style={{
                          display: 'flex',
                          justifyContent: 'space-between',
                          alignItems: 'center',
                          gap: '8px',
                          borderTop: '1px dashed rgba(148, 163, 184, 0.15)',
                          paddingTop: '6px',
                          marginTop: '12px',
                        }}
                      >
                        <div
                          className="meta-item"
                          style={{
                            display: 'flex',
                            alignItems: 'center',
                            gap: '4px',
                            fontSize: '10px',
                            fontWeight: 700,
                            color: '#64748b',
                          }}
                        >
                          <Boxes size={12} style={{ color: 'hsl(var(--brand))' }} />
                          <span>
                            {isService
                              ? 'Mão de Obra'
                              : `Loc: ${p.localizacao || 'Almoxarifado Geral'}`}
                          </span>
                        </div>
                      </div>
                    </div>
                  </motion.div>
                );
              })
            )}
            {podeEscrever && (
              <button className="add-product-card-premium" onClick={handleOpenCreate}>
                <Plus size={32} />
                <span>NOVO ITEM</span>
              </button>
            )}
          </motion.div>
        )}

        {/* A visão em cards (padrão) não tinha paginação: só os 12 primeiros itens eram alcançáveis. */}
        {viewMode !== 'list' && totalCount > pageSize && (
          <div
            style={{
              display: 'flex',
              justifyContent: 'center',
              alignItems: 'center',
              gap: '12px',
              padding: '16px 0',
            }}
          >
            <button
              className="icon-btn-secondary"
              disabled={page <= 1}
              onClick={() => setPage((p) => Math.max(1, p - 1))}
              title="Página anterior"
              style={{ width: 'auto', padding: '0 14px' }}
            >
              Anterior
            </button>
            <span style={{ fontSize: '12px', fontWeight: 700 }}>
              Página {page} de {Math.max(1, Math.ceil(totalCount / pageSize))} · {totalCount} itens
            </span>
            <button
              className="icon-btn-secondary"
              disabled={page >= Math.ceil(totalCount / pageSize)}
              onClick={() => setPage((p) => p + 1)}
              title="Próxima página"
              style={{ width: 'auto', padding: '0 14px' }}
            >
              Próxima
            </button>
          </div>
        )}
      </div>

      <style>{`
        .view-mode-toggle {
          display: flex;
          background: hsl(var(--bg-main));
          padding: 4px;
          border-radius: 12px;
          gap: 4px;
          margin: 0 16px;
        }

        .view-btn {
          width: 32px;
          height: 32px;
          display: flex;
          align-items: center;
          justify-content: center;
          border-radius: 8px;
          border: none;
          background: transparent;
          color: hsl(var(--text-muted));
          cursor: pointer;
          transition: 0.2s;
        }

        .view-btn.active {
          background: hsl(var(--bg-card));
          color: hsl(var(--brand));
          box-shadow: 0 4px 10px rgba(0,0,0,0.1);
        }

        .user-cards-grid {
          display: grid;
          grid-template-columns: repeat(3, 1fr);
          gap: 24px;
          padding: 8px;
        }

        @media (max-width: 1400px) {
          .user-cards-grid { grid-template-columns: repeat(2, 1fr); }
        }

        @media (max-width: 900px) {
          .user-cards-grid { grid-template-columns: 1fr; }
        }

        .user-card-premium {
          background: hsl(var(--bg-card));
          border-radius: 24px;
          border: 1px solid hsl(var(--border));
          display: flex;
          overflow: hidden;
          padding: 0;
          min-height: 180px;
          height: auto;
          transition: all 0.3s cubic-bezier(0.4, 0, 0.2, 1);
          box-shadow: 0 4px 15px rgba(0,0,0,0.03);
          position: relative;
          text-align: left;
        }

        .user-card-premium::before {
          content: '';
          position: absolute;
          left: 0;
          top: 0;
          bottom: 0;
          width: 6px;
          background: hsl(var(--border-strong));
          transition: 0.3s;
        }

        .user-card-premium.active::before {
          background: #16a34a;
          box-shadow: 4px 0 15px rgba(22, 163, 74, 0.3);
        }

        .user-card-premium.stopped-badge::before {
          background: #ef4444;
          box-shadow: 4px 0 15px rgba(239, 68, 68, 0.3);
        }

        .user-card-premium:hover {
          transform: translateY(-6px);
          box-shadow: var(--shadow-lg);
          border-color: hsl(var(--brand) / 0.35);
        }

        .card-left-section {
          width: 130px;
          flex-shrink: 0;
          background: hsl(var(--bg-main) / 0.5);
          display: flex;
          flex-direction: column;
          align-items: center;
          justify-content: center;
          border-right: 1px solid hsl(var(--border));
        }

        .card-avatar {
          width: 56px;
          height: 56px;
          background: hsl(var(--bg-card));
          color: hsl(var(--brand));
          border-radius: 18px;
          display: flex;
          align-items: center;
          justify-content: center;
          box-shadow: 0 8px 20px rgba(0,0,0,0.1);
          border: 1px solid hsl(var(--border));
          margin-bottom: 8px;
        }

        .card-main-content {
          flex: 1;
          padding: 12px 16px;
          display: flex;
          flex-direction: column;
          justify-content: space-between;
          min-width: 0;
        }

        .card-header-info h3 {
          font-size: 16px;
          font-weight: 900;
          color: hsl(var(--text-main));
          margin-bottom: 2px;
          letter-spacing: -0.02em;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }

        .card-role-badge {
          display: inline-block;
          font-size: 9px;
          font-weight: 800;
          color: hsl(var(--brand));
          background: hsl(var(--brand) / 0.1);
          padding: 3px 8px;
          border-radius: 6px;
          text-transform: uppercase;
          letter-spacing: 0.05em;
        }

        .card-meta-grid {
          display: grid;
          grid-template-columns: 1fr;
          gap: 4px;
          margin-top: 6px;
        }

        .meta-item {
          display: flex;
          align-items: center;
          gap: 6px;
          color: hsl(var(--text-muted));
          font-size: 11px;
          font-weight: 600;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }

        .meta-icon {
          color: hsl(var(--brand));
          flex-shrink: 0;
        }

        .card-bottom-actions {
          display: flex;
          flex-wrap: nowrap;
          justify-content: center;
          gap: 6px;
          width: 100%;
          margin-top: 8px;
        }

        .action-icon-btn {
          width: 32px;
          height: 32px;
          border-radius: 10px;
          border: 1px solid hsl(var(--border));
          background: hsl(var(--bg-card));
          color: hsl(var(--text-muted));
          display: flex;
          align-items: center;
          justify-content: center;
          cursor: pointer;
          transition: 0.2s;
        }

        .action-icon-btn:hover {
          background: hsl(var(--brand));
          color: white;
          transform: scale(1.1);
          border-color: hsl(var(--brand));
        }

        .action-icon-btn.delete:hover {
          background: #ef4444;
          border-color: #ef4444;
          color: white;
        }

        .tauze-label { display: block; font-size: 11px; font-weight: 800; color: #64748b; margin-bottom: 8px; text-transform: uppercase; letter-spacing: 0.05em; }
        .tauze-input { width: 100%; padding: 12px 16px; border-radius: 12px; border: 1px solid hsl(var(--border)); font-size: 14px; transition: 0.2s; background: hsl(var(--bg-main)); color: #1e293b; font-weight: 600; }
        .tauze-input:focus { border-color: #3b82f6; background: hsl(var(--bg-card)); outline: none; box-shadow: 0 0 0 4px rgba(59, 130, 246, 0.1); }

        .add-product-card-premium {
          border: 2px dashed #e2e8f0;
          border-radius: 24px;
          display: flex;
          flex-direction: column;
          align-items: center;
          justify-content: center;
          gap: 12px;
          background: transparent;
          cursor: pointer;
          color: #94a3b8;
          transition: 0.2s;
          min-height: 180px;
          height: 100%;
        }

        .add-product-card-premium:hover {
          border-color: #10b981;
          color: #10b981;
          background: rgba(16, 185, 129, 0.02);
        }

        .add-product-card-premium span { font-size: 11px; font-weight: 900; letter-spacing: 0.05em; }

        [data-theme='dark'] .add-product-card-premium {
          background: hsl(var(--bg-main)) !important;
          border-color: hsl(var(--border)) !important;
          color: hsl(var(--text-main)) !important;
        }
      `}</style>

      <ProductForm
        depositos={depositosForm}
        isOpen={isModalOpen && podeEscrever}
        onClose={() => setIsModalOpen(false)}
        onSubmit={handleSubmit}
        initialData={selectedProduct}
        hasHistory={selectedProduct?.hasHistory}
      />

      <MovementForm
        isOpen={isMovementModalOpen && podeEscrever}
        onClose={() => setIsMovementModalOpen(false)}
        onSubmit={handleMovementSubmit}
        defaultType="out"
      />

      <HistoryModal
        isOpen={isHistoryModalOpen}
        onClose={() => setIsHistoryModalOpen(false)}
        title="Dossiê de Movimentação"
        subtitle="Rastreabilidade de entradas e saídas de insumos"
        items={historyItems}
        loading={historyLoading}
      />
    </div>
  );
};
