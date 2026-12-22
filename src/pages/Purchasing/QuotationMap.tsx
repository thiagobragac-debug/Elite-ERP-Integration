import React, { useState, useEffect } from 'react';
import { usePersistentState } from '../../hooks/usePersistentState';

function buildSparkline(
  records: any[],
  dateField: string,
  valueField: string | null,
  buckets = 7
): { value: number; label: string }[] {
  if (!records || records.length === 0) {
    return [];
  }
  const sorted = [...records]
    .filter((r) => r[dateField])
    .sort((a, b) => new Date(a[dateField]).getTime() - new Date(b[dateField]).getTime());
  if (sorted.length === 0) {
    return [];
  }
  const first = new Date(sorted[0][dateField]).getTime();
  const last = new Date(sorted[sorted.length - 1][dateField]).getTime();
  const totalMs = Math.max(last - first, 1);
  const bucketMs = totalMs / buckets;
  return Array.from({ length: buckets }, (_, i) => {
    const bStart = first + i * bucketMs;
    const bEnd = bStart + bucketMs;
    const inBucket = sorted.filter((r) => {
      const t = new Date(r[dateField]).getTime();
      return i === buckets - 1 ? t >= bStart && t <= bEnd : t >= bStart && t < bEnd;
    });
    const v =
      inBucket.length === 0
        ? 0
        : valueField
          ? inBucket.reduce((s, r) => s + Number(r[valueField] || 0), 0)
          : inBucket.length;
    return {
      value: Number(v.toFixed(2)),
      label: new Date(bStart + bucketMs / 2).toLocaleDateString('pt-BR', {
        day: '2-digit',
        month: '2-digit',
      }),
    };
  });
}
import { useNavigate, useSearchParams } from 'react-router-dom';
import {
  BarChart2,
  Plus,
  Search,
  Filter,
  TrendingDown,
  TrendingUp,
  CheckCircle2,
  ChevronRight,
  MoreVertical,
  Building2,
  DollarSign,
  Calendar,
  FileText,
  ArrowRight,
  Trash2,
  Edit3,
  History,
  Target,
  Zap,
  ShoppingCart,
} from 'lucide-react';
import { motion } from 'framer-motion';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { supabase } from '../../lib/supabase';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { useTenant } from '../../contexts/TenantContext';
import { QuotationForm } from '../../components/Forms/QuotationForm';
import { QuotationMatrixModal } from './components/QuotationMatrixModal';
import { QuotationGroupModal } from './components/QuotationGroupModal';
import { agruparCotacoes, contarProcessosEmAnalise } from './utils/cotacaoGrupo';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { QuotationFilterModal } from './components/QuotationFilterModal';
import { EmptyState } from '../../components/Feedback/EmptyState';
import toast from 'react-hot-toast';
import { traduzErroAlcada } from './utils/alcada';
import { usePermissions } from '../../hooks/usePermissions';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useConfirm } from '../../contexts/ConfirmContext';
import { hasDraftForKey } from '../../hooks/useFormDraft';
import { resumirCotacao, motivoNaoAprovar, brl } from './utils/cotacao';

export const QuotationMap: React.FC = () => {
  // Gravar/excluir seguem a matriz de permissões do perfil (o servidor também confere).
  const { can } = usePermissions();
  const podeEscrever = can('compras_pedidos', 'write');
  const podeExcluir = can('compras_pedidos', 'delete');
  const podeAprovar = can('compras_pedidos', 'approve');
  const { activeTenantId } = useTenant();
  const { confirm, askText } = useConfirm();
  const { activeFarm, isGlobalMode, activeFarmId, applyFarmFilter, canCreate, insertPayload } =
    useFarmFilter();
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const [searchTerm, setSearchTerm] = useState('');
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [searchParams, setSearchParams] = useSearchParams();
  const activeTab = (searchParams.get('tab') as 'OPEN' | 'CLOSED') || 'OPEN';
  const setActiveTab = (tab: string) => {
    setSearchParams(
      (prev) => {
        const n = new URLSearchParams(prev);
        n.set('tab', tab);
        return n;
      },
      { replace: true }
    );
  };
  const [selectedQuotation, setSelectedQuotation] = useState<any>(null);
  const [selectedMatrixQuotation, setSelectedMatrixQuotation] = useState<any>(null);
  const [grupoAberto, setGrupoAberto] = useState<string | null>(null);
  const [isMatrixOpen, setIsMatrixOpen] = useState(false);
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'QuotationMap_showAdvancedFilters',
    false
  );
  const [filterValues, setFilterValues] = useState({
    status: 'all',
    minSaving: 0,
    minBids: 0,
    dateStart: '',
    dateEnd: '',
  });

  // Auto-reabrir: restaura formulário se existe rascunho (usuário navegou sem cancelar)
  useEffect(() => {
    if (!activeTenantId || isModalOpen) {
      return;
    }
    if (hasDraftForKey(`quotation_form_${activeTenantId}`)) {
      queueMicrotask(() => setIsModalOpen(true));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId]);

  const isReady = isGlobalMode ? !!activeTenantId : !!activeFarmId;

  // React Query Fetch
  const { data: quotations = [], isLoading: loading } = useQuery({
    queryKey: ['purchasing_quotations', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      let query = supabase
        .from('mapas_cotacao')
        .select(
          'id, status, produto_id, quantidade, unidade, dados_fornecedores, fazenda_id, tenant_id, created_at, grupo_id, solicitacao_item_idx, produtos(nome)'
        )
        .eq('tenant_id', activeTenantId)
        .limit(500)
        .order('created_at', { ascending: false });
      query = applyFarmFilter(query);
      const { data, error } = await query;
      if (error) {
        throw error;
      }

      // O jsonb guarda só o id do fornecedor: busca nome e status para exibir o vencedor e
      // para barrar a contratação de fornecedor inativo ou bloqueado.
      const ids = new Set<string>();
      (data || []).forEach((q: any) =>
        (q.dados_fornecedores || []).forEach((s: any) => s?.supplier_id && ids.add(s.supplier_id))
      );
      const nomes: Record<string, string> = {};
      const status: Record<string, string> = {};
      if (ids.size > 0) {
        const { data: parceiros } = await supabase
          .from('parceiros')
          .select('id, nome, status')
          .eq('tenant_id', activeTenantId)
          .in('id', [...ids]);
        (parceiros || []).forEach((p: any) => {
          nomes[p.id] = p.nome;
          status[p.id] = p.status;
        });
      }

      // Mapas que já viraram pedido (coluna cotacao_id da migration de vínculos; sem ela a
      // consulta falha e todos aparecem como "sem pedido").
      const pedidoPorCotacao: Record<string, { id: string; numero: string }> = {};
      const idsCot = (data || []).map((q: any) => q.id);
      if (idsCot.length > 0) {
        const { data: pedidos } = await supabase
          .from('pedidos_compra')
          .select('id, numero_pedido, cotacao_id')
          .eq('tenant_id', activeTenantId)
          .in('cotacao_id', idsCot);
        (pedidos || []).forEach((pd: any) => {
          if (pd.cotacao_id) {
            pedidoPorCotacao[pd.cotacao_id] = { id: pd.id, numero: pd.numero_pedido };
          }
        });
      }

      return (data || []).map((q: any) => ({
        ...q,
        pedido: pedidoPorCotacao[q.id] || null,
        titulo: q.produtos?.nome || 'Produto não encontrado',
        suppliers: q.dados_fornecedores || [],
        resumo: resumirCotacao(q, nomes, status),
      }));
    },
    enabled: isReady,
  });

  // COM-03: mapas do mesmo grupo aparecem numa linha só
  const linhas = React.useMemo(() => agruparCotacoes(quotations), [quotations]);
  const grupoSelecionado = linhas.find((l: any) => l.grupo && l.grupo_id === grupoAberto) || null;

  // Calculate real saving metrics dynamically
  // Um grupo (solicitação com vários itens) é um processo só, como na lista: conta linhas, não mapas.
  const abertas = contarProcessosEmAnalise(linhas);
  // Diferença de custo total (preço × quantidade + frete) entre a proposta mais cara e a mais
  // barata de cada mapa — é a economia de escolher a melhor, não um preço unitário.
  let totalSaving = 0;
  let totalBids = 0;
  quotations.forEach((q: any) => {
    totalBids += q.resumo?.propostas.length || 0;
    totalSaving += q.resumo?.economiaValor || 0;
  });
  const avgBids = quotations.length > 0 ? (totalBids / quotations.length).toFixed(1) : 0;

  const stats = [
    {
      label: 'Mapas em Análise',
      value: abertas > 0 ? abertas : '---',
      icon: BarChart2,
      color: '#10b981',
      progress: linhas.length > 0 ? (abertas / linhas.length) * 100 : 0,
      change: abertas > 0 ? 'Processos Ativos' : 'Nenhum ativo',
      sparkline: buildSparkline(quotations || [], 'created_at', 'preco'),
    },
    {
      label: 'Saving Acumulado',
      value: totalSaving > 0 ? brl(totalSaving) : '---',
      icon: TrendingDown,
      color: '#3b82f6',
      progress: totalSaving > 0 ? Math.min(100, Math.log10(totalSaving + 1) * 20) : 0,
      trend: totalSaving > 0 ? ('down' as const) : undefined,
      change: totalSaving > 0 ? 'Economia Real' : 'Sem saving',
      sparkline: buildSparkline(quotations || [], 'created_at', 'preco'),
    },
    {
      label: 'Densidade de Rede',
      value: quotations.length > 0 && totalBids > 0 ? `${avgBids} propostas` : '---',
      icon: Building2,
      color: '#f59e0b',
      progress: quotations.length > 0 ? Math.min(100, Number(avgBids) * 20) : 0,
      change: quotations.length > 0 ? 'Média por Mapa' : 'Sem cotações',
      sparkline: buildSparkline(quotations || [], 'created_at', 'preco'),
    },
    {
      label: 'Cotações Fechadas',
      value: (() => {
        const fechadas = quotations.filter((q) => q.status === 'closed').length;
        return fechadas > 0 ? fechadas : '---';
      })(),
      icon: Target,
      color: '#166534',
      progress:
        quotations.length > 0
          ? (quotations.filter((q) => q.status === 'closed').length / quotations.length) * 100
          : 0,
      change: quotations.length > 0 ? 'Contratos firmados' : 'Sem dados',
      sparkline: buildSparkline(quotations || [], 'created_at', 'preco'),
    },
  ];

  const handleOpenCreate = () => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para criar em Compras.');
      return;
    }
    setSelectedQuotation(null);
    setIsModalOpen(true);
  };

  const handleOpenEdit = (quot: any) => {
    if (quot.grupo) {
      toast.error('Cotação de vários itens: abra o comparativo para contratar por item.');
      return;
    }
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para editar em Compras.');
      return;
    }
    if (quot.status === 'closed') {
      toast.error('Mapa encerrado não pode ser editado: o fornecedor já foi contratado.');
      return;
    }
    setSelectedQuotation(quot);
    setIsModalOpen(true);
  };

  const saveQuotationMutation = useMutation({
    mutationFn: async (formData: any) => {
      // COM-03: solicitação com vários itens grava um mapa por item, todos no mesmo grupo (insert único: a
      // solicitação continua aprovada durante a gravação).
      if (!selectedQuotation && Array.isArray(formData.mapas) && formData.mapas.length > 0) {
        const grupoId = crypto.randomUUID();
        const linhas = formData.mapas.map((m: any) => ({
          produto_id: m.item_id,
          quantidade: parseFloat(m.quantity),
          unidade: m.unit,
          dados_fornecedores: m.suppliers,
          status: 'analyzing',
          ...insertPayload,
          solicitacao_id: formData.request_id || null,
          grupo_id: grupoId,
          solicitacao_item_idx: m.solicitacao_item_idx,
        }));
        const { error: erroGrupo } = await supabase.from('mapas_cotacao').insert(linhas);
        if (erroGrupo) {
          throw erroGrupo;
        }
        return;
      }
      const payload = {
        produto_id: formData.item_id,
        quantidade: parseFloat(formData.quantity),
        unidade: formData.unit,
        dados_fornecedores: formData.suppliers,
        status: selectedQuotation?.status || 'analyzing',
      };

      if (selectedQuotation) {
        const { error } = await supabase
          .from('mapas_cotacao')
          .update(payload)
          .eq('id', selectedQuotation.id)
          .eq('tenant_id', activeTenantId);
        if (error) {
          throw error;
        }
        return;
      }

      // Cotação aberta a partir de uma solicitação já aprovada na triagem: grava o vínculo (o servidor
      // recusa solicitação não aprovada). Banco sem a coluna: grava sem o vínculo.
      const solicitacaoId = formData.request_id || null;
      let { error } = await supabase
        .from('mapas_cotacao')
        .insert([{ ...payload, ...insertPayload, solicitacao_id: solicitacaoId }]);
      if (error && (error.code === 'PGRST204' || /solicitacao_id/.test(error.message))) {
        ({ error } = await supabase
          .from('mapas_cotacao')
          .insert([{ ...payload, ...insertPayload }]));
      }
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['purchasing_quotations'] });
      setIsModalOpen(false);
      toast.success(selectedQuotation ? 'Mapa de cotação atualizado!' : 'Mapa de cotação criado!');
    },
    onError: (err: any) => {
      toast.error(`Erro ao salvar cotação: ${traduzErroAlcada(err.message)}`);
    },
  });

  const handleSubmit = async (formData: any) => {
    if (!canCreate) {
      toast.error(
        '⚠️ Selecione uma unidade específica para criar um mapa de cotação. No modo Visão Global, a fazenda emitente deve ser definida.'
      );
      // Rejeita para o formulário manter o rascunho.
      throw new Error('SEM_FAZENDA');
    }
    // mutateAsync: o rascunho só é descartado se a gravação deu certo.
    await saveQuotationMutation.mutateAsync(formData);
  };

  const deleteQuotationMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('mapas_cotacao')
        .delete()
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['purchasing_quotations'] });
      toast.success('Mapa de cotação excluído!');
    },
    onError: (err: any) => {
      toast.error(`Erro ao excluir cotação: ${err.message}`);
    },
  });

  const handleDelete = async (id: string) => {
    if (!podeExcluir) {
      toast.error('Seu perfil não tem permissão para excluir em Compras.');
      return;
    }
    const alvo = linhas.find((q: any) => q.id === id);
    if (alvo?.grupo && alvo.mapas.some((m: any) => m.pedido || m.status === 'closed')) {
      toast.error('Há item contratado ou com pedido neste grupo: não dá para excluir o grupo.');
      return;
    }
    if (alvo?.pedido) {
      toast.error(
        `Este mapa gerou o pedido #${alvo.pedido.numero}. Exclua ou cancele o pedido primeiro.`
      );
      return;
    }
    const isConfirmed = await confirm({
      title: 'Atenção',
      description: 'Deseja excluir este mapa de cotação?',
      confirmText: 'Confirmar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }
    if (alvo?.grupo) {
      for (const m of alvo.mapas) {
        await deleteQuotationMutation.mutateAsync(m.id);
      }
      return;
    }
    deleteQuotationMutation.mutate(id);
  };

  const handleViewDetails = (quot: any) => {
    if (quot.grupo) {
      setGrupoAberto(quot.grupo_id);
      return;
    }
    setSelectedMatrixQuotation(quot);
    setIsMatrixOpen(true);
  };

  // LIVE-23: logo após contratar, oferece abrir o pedido de compra já preenchido pela cotação. Nada é gravado
  // aqui: o comprador revisa natureza, depósito e prazo e só então salva.
  const avisarContratado = (mapaId: string, texto: string) =>
    toast.success(
      (t) => (
        <span>
          {texto}{' '}
          <button
            type="button"
            style={{
              marginLeft: 8,
              fontWeight: 700,
              textDecoration: 'underline',
              background: 'none',
              border: 'none',
              cursor: 'pointer',
              color: 'inherit',
            }}
            onClick={() => {
              toast.dismiss(t.id);
              navigate(`/compras/pedido?cotacao=${mapaId}`);
            }}
          >
            Gerar pedido agora
          </button>
        </span>
      ),
      { duration: 12000 }
    );

  // EST-03: o servidor pede justificativa (poucas propostas ou não é a mais barata); pergunta e repete
  const fecharMapa = async (mapaId: string, fornecedores: unknown, titulo?: string) => {
    const gravar = (justificativa?: string) =>
      supabase
        .from('mapas_cotacao')
        .update({
          status: 'closed',
          dados_fornecedores: fornecedores,
          ...(justificativa ? { justificativa } : {}),
        } as never)
        .eq('id', mapaId)
        .eq('tenant_id', activeTenantId);
    let { error } = await gravar();
    const pedido = error && /JUSTIFICATIVA_COTACAO: (.*)$/s.exec(error.message);
    if (pedido) {
      const texto = await askText({
        title: titulo ? `Justifique a escolha: ${titulo}` : 'Justifique a escolha',
        description: pedido[1],
        confirmText: 'Contratar',
        cancelText: 'Voltar',
        variant: 'warning',
        input: { label: 'Justificativa', minLength: 15 },
      });
      if (texto === null) {
        throw new Error('Contratação cancelada: sem justificativa.');
      }
      ({ error } = await gravar(texto.trim()));
    }
    if (error) {
      throw new Error(error.message.replace(/^(PROPOSTA_VENCIDA|JUSTIFICATIVA_COTACAO): /, ''));
    }
  };

  const approveSupplierMutation = useMutation({
    mutationFn: async ({
      quotationId,
      chosenSupplier,
    }: {
      quotationId: string;
      chosenSupplier: any;
    }) => {
      const quot = quotations.find((q) => q.id === quotationId);
      if (!quot) {
        throw new Error('Cotação não localizada');
      }

      if (quot.status === 'closed') {
        throw new Error('Este mapa já foi encerrado.');
      }
      const rawSuppliers = quot.suppliers || quot.dados_fornecedores || [];
      // A proposta vencedora é identificada pela posição na lista (a mesma da tela): comparar por
      // nome ou por preço+prazo marcava duas propostas parecidas como vencedoras.
      const indiceEscolhido = Number(chosenSupplier.indice);
      if (!Number.isInteger(indiceEscolhido) || !rawSuppliers[indiceEscolhido]) {
        throw new Error('Proposta não encontrada neste mapa.');
      }
      const updatedSuppliers = rawSuppliers.map((s: any, i: number) => ({
        ...s,
        isWinner: i === indiceEscolhido,
        vencedor: i === indiceEscolhido,
      }));

      await fecharMapa(quotationId, updatedSuppliers);
      return { quotationId, updatedSuppliers };
    },
    onSuccess: (res) => {
      queryClient.invalidateQueries({ queryKey: ['purchasing_quotations'] });
      setIsMatrixOpen(false);
      avisarContratado(res.quotationId, 'Fornecedor aprovado e mapa encerrado.');
    },
    onError: (err: any) => {
      console.error('[QuotationMap] Error approving supplier:', err);
      toast.error(`❌ Erro ao aprovar parceiro: ${err.message || 'Erro desconhecido'}`);
    },
  });

  // COM-03: contrata um fornecedor por item do grupo (cada item encerra o seu mapa)
  const contratarGrupo = async (escolhas: { mapaId: string; indice: number }[]) => {
    if (!podeAprovar) {
      toast.error('Seu perfil não tem permissão para aprovar cotações.');
      return;
    }
    const alvo = linhas.find((l: any) => l.grupo && l.grupo_id === grupoAberto);
    const itens = escolhas.map((e) => {
      const m = alvo?.mapas.find((x: any) => x.id === e.mapaId);
      return { m, p: m?.resumo.propostas[e.indice], e };
    });
    for (const { m, p } of itens) {
      const motivo = p ? motivoNaoAprovar(p) : 'Proposta não encontrada.';
      if (motivo) {
        toast.error(`${m?.titulo || 'Item'}: ${motivo}`);
        return;
      }
    }
    const ok = await confirm({
      title: 'Contratar os itens escolhidos?',
      description: `${itens
        .map(({ m, p }) => `${m.titulo}: ${p.nome}`)
        .join(' · ')}. Cada mapa será encerrado e não poderá ser reaberto.`,
      confirmText: 'Contratar',
      cancelText: 'Voltar',
      variant: 'warning',
    });
    if (!ok) {
      return;
    }
    try {
      for (const { m, e } of itens) {
        const atualizados = (m.dados_fornecedores || []).map((s: any, i: number) => ({
          ...s,
          isWinner: i === e.indice,
          vencedor: i === e.indice,
        }));
        await fecharMapa(m.id, atualizados, m.titulo);
      }
      queryClient.invalidateQueries({ queryKey: ['purchasing_quotations'] });
      avisarContratado(itens[0].e.mapaId, 'Itens contratados e mapas encerrados.');
    } catch (err: any) {
      queryClient.invalidateQueries({ queryKey: ['purchasing_quotations'] });
      toast.error(`Erro ao contratar: ${err.message || 'Erro desconhecido'}`);
    }
  };

  const handleApproveSupplier = async (quotationId: string, chosenSupplier: any) => {
    if (!podeAprovar) {
      toast.error('Seu perfil não tem permissão para aprovar cotações.');
      return;
    }
    const motivo = motivoNaoAprovar(chosenSupplier);
    if (motivo) {
      toast.error(motivo);
      return;
    }
    const ok = await confirm({
      title: 'Contratar este fornecedor?',
      description: `${chosenSupplier.nome} — custo total ${brl(chosenSupplier.custoTotal)}, prazo de ${chosenSupplier.prazo} dia(s). O mapa será encerrado e não poderá ser reaberto.`,
      confirmText: 'Contratar',
      cancelText: 'Voltar',
      variant: 'warning',
    });
    if (!ok) {
      return;
    }
    await approveSupplierMutation.mutateAsync({ quotationId, chosenSupplier });
  };

  // Filtro único (lista e exportação): antes era copiado nos dois lugares e divergia.
  const passaFiltro = (q: any) => {
    const matchesSearch = (q.titulo || '').toLowerCase().includes(searchTerm.toLowerCase());
    const matchesTab = activeTab === 'OPEN' ? q.status !== 'closed' : q.status === 'closed';
    const matchesBids = (q.resumo?.propostas.length || 0) >= filterValues.minBids;
    const matchesSaving = (q.resumo?.economiaPercentual || 0) >= filterValues.minSaving;
    const matchesStatus = filterValues.status === 'all' || q.status === filterValues.status;
    const matchesDate =
      (!filterValues.dateStart || new Date(q.created_at) >= new Date(filterValues.dateStart)) &&
      (!filterValues.dateEnd ||
        new Date(q.created_at) <= new Date(`${filterValues.dateEnd}T23:59:59`));
    return (
      matchesSearch && matchesTab && matchesBids && matchesSaving && matchesStatus && matchesDate
    );
  };

  const handleExport = (format: 'csv' | 'excel' | 'pdf') => {
    const filteredData = linhas.filter(passaFiltro);

    const exportData = filteredData.map((item: any) => {
      const r = item.resumo;
      return {
        Item: item.titulo,
        Quantidade: `${item.quantidade} ${item.unidade}`,
        Propostas: r.propostas.length,
        Menor_Custo_Total: r.menor ? r.menor.custoTotal : 0,
        Economia_Percentual: `${r.economiaPercentual.toFixed(1)}%`,
        Fornecedor_Vencedor: r.vencedor ? r.vencedor.nome : '---',
        Prazo_Vencedor_Dias: r.vencedor ? r.vencedor.prazo : '---',
        Status: item.status === 'closed' ? 'Contratado' : 'Em Análise',
      };
    });

    if (format === 'csv') {
      exportToCSV(exportData, 'mapas_cotacao');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'mapas_cotacao');
    } else if (format === 'pdf') {
      exportToPDF(exportData, 'mapas_cotacao', 'Relatório de Mapas de Cotação e Saving');
    }
  };

  const tableColumns = [
    {
      header: 'Item / Código',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span className="main-text" style={{ fontWeight: 800, color: '#1e293b' }}>
            {item.titulo}
          </span>
          <span
            className="sub-meta"
            style={{ color: '#64748b', fontSize: '10px', fontWeight: 600 }}
          >
            ID: {item.id?.slice(0, 8).toUpperCase()}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Quantidade Demandada',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            gap: '6px',
            color: '#475569',
            fontWeight: 700,
            fontSize: '12px',
          }}
        >
          <span>
            {item.quantidade} {item.unidade}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Propostas',
      accessor: (item: any) => (
        <div
          style={{ display: 'flex', alignItems: 'center', justifyContent: 'center', gap: '6px' }}
        >
          <span
            className="status-pill info"
            style={{ fontSize: '10px', padding: '2px 8px', fontWeight: 800 }}
          >
            {item.resumo.propostas.length}{' '}
            {item.resumo.propostas.length === 1 ? 'proposta' : 'propostas'}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Fornecedor contratado',
      accessor: (item: any) => {
        const { vencedor } = item.resumo;
        if (item.grupo && item.vencedoresTexto) {
          return (
            <span style={{ fontSize: '12px', fontWeight: 700, color: '#059669' }}>
              <CheckCircle2 size={12} color="#059669" /> {item.vencedoresTexto}
            </span>
          );
        }
        return vencedor ? (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
            <span
              style={{
                fontSize: '12px',
                fontWeight: 700,
                color: '#059669',
                display: 'flex',
                alignItems: 'center',
                gap: '4px',
              }}
            >
              <CheckCircle2 size={12} color="#059669" /> {vencedor.nome}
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
              Prazo: {vencedor.prazo} {vencedor.prazo === 1 ? 'dia' : 'dias'}
            </span>
          </div>
        ) : (
          <span className="sub-meta italic text-amber-600">Aguardando definição</span>
        );
      },
      align: 'left' as const,
    },
    {
      header: 'Economia (custo total)',
      accessor: (item: any) => {
        const r = item.resumo;
        if (r.validas.length < 2) {
          return (
            <span style={{ fontSize: '11px', color: '#94a3b8', fontWeight: 700 }}>
              Precisa de 2 propostas
            </span>
          );
        }
        return (
          <div
            style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', gap: '2px' }}
          >
            <span
              className="status-pill active"
              style={{
                fontSize: '10px',
                padding: '2px 8px',
                fontWeight: 900,
                background: '#ecfdf5',
                color: '#059669',
                border: '1px solid #a7f3d0',
              }}
            >
              {r.economiaPercentual.toFixed(1)}% · {brl(r.economiaValor)}
            </span>
          </div>
        );
      },
      align: 'center' as const,
    },
    {
      header: 'Menor custo total / Status',
      accessor: (item: any) => {
        const { menor } = item.resumo;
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
            <span style={{ fontSize: '12px', fontWeight: 900, color: '#0f172a' }}>
              {menor ? brl(menor.custoTotal) : '--'}
            </span>
            <span
              className={`status-pill ${item.status === 'closed' ? 'active' : 'warning'}`}
              style={{ fontSize: '8px', padding: '1px 5px' }}
            >
              {item.status === 'closed' ? 'Contratado' : 'Em Análise'}
            </span>
          </div>
        );
      },
      align: 'center' as const,
    },
  ];

  return (
    <div className="quotation-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Compras', href: '/compras/dashboard' },
              { label: 'Mapas de Cotação' },
            ]}
          />
          <h1 className="page-title">Mapas de Cotação</h1>
          <p className="page-subtitle">
            Análise comparativa de mercado, saving de suprimentos e tomada de decisão estratégica em
            tempo real.
          </p>
        </div>
        <div className="page-actions">
          {podeEscrever && (
            <button className="primary-btn" onClick={handleOpenCreate}>
              <Plus size={18} />
              NOVA COTAÇÃO
            </button>
          )}
        </div>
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
                  icon={BarChart2}
                  color=""
                  periodLabel="Mês Atual"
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
                trend={stat.trend}
                sparkline={stat.sparkline}
                periodLabel="Mês Atual"
              />
            ))}
      </div>

      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          <button
            className={`tauze-tab-item ${activeTab === 'OPEN' ? 'active' : ''}`}
            onClick={() => setActiveTab('OPEN')}
          >
            Mapas Ativos
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'CLOSED' ? 'active' : ''}`}
            onClick={() => setActiveTab('CLOSED')}
          >
            Encerrados
          </button>
        </div>

        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Buscar por item ou parceiro..."
            value={searchTerm}
            onChange={(e) => setSearchTerm(e.target.value)}
          />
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
                const menu = document.getElementById('export-menu-quotation');
                if (menu) {
                  menu.classList.toggle('active');
                }
              }}
            >
              <FileText size={20} />
            </button>
            <div id="export-menu-quotation" className="export-menu">
              <button
                onClick={() => {
                  handleExport('csv');
                  document.getElementById('export-menu-quotation')?.classList.remove('active');
                }}
              >
                Excel (.CSV)
              </button>
              <button
                onClick={() => {
                  handleExport('excel');
                  document.getElementById('export-menu-quotation')?.classList.remove('active');
                }}
              >
                Excel (.xlsx)
              </button>
              <button
                onClick={() => {
                  handleExport('pdf');
                  document.getElementById('export-menu-quotation')?.classList.remove('active');
                }}
              >
                PDF
              </button>
            </div>
          </div>
        </div>
      </div>

      <QuotationFilterModal
        isOpen={showAdvancedFilters}
        onClose={() => setShowAdvancedFilters(false)}
        filters={filterValues}
        setFilters={setFilterValues}
      />

      <div className="management-content">
        <ModernTable
          emptyState={
            linhas.filter((q) =>
              activeTab === 'OPEN' ? q.status !== 'closed' : q.status === 'closed'
            ).length === 0 ? (
              <EmptyState
                title={
                  activeTab === 'OPEN'
                    ? 'Nenhum mapa de cotação ativo'
                    : 'Nenhum mapa de cotação encerrado'
                }
                description={
                  activeTab === 'OPEN'
                    ? 'Não há processos de cotação de mercado ativos no momento.'
                    : 'Não há históricos de cotações encerradas nesta unidade.'
                }
                actionLabel="Nova Cotação"
                onAction={podeEscrever ? handleOpenCreate : undefined}
                icon={BarChart2}
              />
            ) : (
              <EmptyState
                title="Nenhum registro encontrado"
                description="Sua busca não retornou resultados."
                icon={Search}
              />
            )
          }
          data={linhas.filter(passaFiltro)}
          columns={tableColumns}
          loading={loading}
          hideHeader={true}
          actions={(item) => (
            <div className="modern-actions">
              {item.status === 'closed' && !item.pedido && (
                <button
                  className="action-dot info"
                  onClick={() =>
                    item.grupo
                      ? setGrupoAberto(item.grupo_id)
                      : navigate(`/compras/pedido?cotacao=${item.id}`)
                  }
                  title="Gerar pedido de compra com o fornecedor contratado"
                >
                  <ShoppingCart size={18} />
                </button>
              )}
              <button
                className="action-dot info"
                onClick={() => handleViewDetails(item)}
                title="Comparativo"
              >
                <History size={18} />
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
                  onClick={() => handleDelete(item.id)}
                  title="Excluir"
                >
                  <Trash2 size={18} />
                </button>
              )}
            </div>
          )}
        />
      </div>

      <QuotationForm
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        onSubmit={handleSubmit}
        initialData={selectedQuotation}
      />

      <QuotationGroupModal
        isOpen={!!grupoSelecionado}
        onClose={() => setGrupoAberto(null)}
        grupo={grupoSelecionado}
        podeAprovar={podeAprovar}
        onContratar={contratarGrupo}
        onGerarPedido={(mapaId) => navigate(`/compras/pedido?cotacao=${mapaId}`)}
      />

      <QuotationMatrixModal
        isOpen={isMatrixOpen}
        onClose={() => setIsMatrixOpen(false)}
        quotation={selectedMatrixQuotation}
        onApprove={handleApproveSupplier}
        podeAprovar={podeAprovar}
      />
    </div>
  );
};
