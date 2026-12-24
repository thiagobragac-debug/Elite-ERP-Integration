import React, { useState, useEffect } from 'react';
import { usePersistentState } from '../../hooks/usePersistentState';
import { useDebounce } from '../../hooks/useDebounce';

import { useNavigate, useSearchParams } from 'react-router-dom';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useReportData, fetchReportDataById } from '../../hooks/useReportData';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import {
  Plus,
  Users,
  Layers,
  ArrowRightLeft,
  MapPin,
  Trash2,
  Search,
  Filter,
  FileText,
  Edit3,
  Eye,
  Calendar,
  LayoutGrid,
  List as ListIcon,
  TrendingUp,
  Tag,
  Archive,
  RefreshCw,
  Activity,
  AlertCircle,
  AlertTriangle,
  Clock,
  Truck,
  CheckCircle2,
  UserPlus,
} from 'lucide-react';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { atualizarCadastro } from '../../lib/cadastrosAtualizados';
import { supabase } from '../../lib/supabase';
import { LotForm } from '../../components/Forms/LotForm';
import { RelocateForm } from '../../components/Forms/RelocateForm';
import { AssignToLoteForm } from '../../components/Forms/AssignToLoteForm';
import { AnimalListModal } from '../../components/Modals/AnimalListModal';
import { LoteDetalhesModal } from './components/LoteDetalhesModal';
import { MoverLoteDePastoModal } from './components/MoverLoteDePastoModal';
import { ProcessarLoteModal } from '../../components/Modals/ProcessarLoteModal';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { LotFilterModal } from './components/LotFilterModal';
import { useAuth } from '../../contexts/AuthContext';
import { logAudit } from '../../utils/audit';
import { useViewMode } from '../../hooks/useViewMode';
import './LotManagement.css';
import toast from 'react-hot-toast';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useConfirm } from '../../contexts/ConfirmContext';
import { usePermissions } from '../../hooks/usePermissions';
import { formatarReais, numeroOuNulo, type ResultadoLote } from '../../utils/resultadoLote';
import { exigirLinhaAtualizada } from '../../utils/travaOtimista';

const EMPTY_TAB_TEXT: Record<string, string> = {
  ATIVO: 'Não há lotes ativos nesta fazenda.',
  PENDENTE: 'Nenhum lote aguardando recebimento de nota fiscal.',
  FINALIZADO: 'Nenhum lote finalizado. Lotes encerrados após a venda ou o abate aparecem aqui.',
  ARQUIVADO: 'Nenhum lote arquivado.',
};

export const LotManagement: React.FC = () => {
  const { confirm } = useConfirm();
  const { can } = usePermissions();
  const {
    activeFarm,
    isGlobalMode,
    activeFarmId,
    activeTenantId,
    applyFarmFilter,
    canCreate,
    insertPayload,
  } = useFarmFilter();
  const queryClient = useQueryClient();
  const navigate = useNavigate();
  const { user } = useAuth();
  const [searchTerm, setSearchTerm] = useState('');
  const debouncedSearchTerm = useDebounce(searchTerm, 300);
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [formActionId, setFormActionId] = useState<number>(0);
  const [isRelocateModalOpen, setIsRelocateModalOpen] = useState(false);
  const [isAssignModalOpen, setIsAssignModalOpen] = useState(false);
  const [selectedLot, setSelectedLot] = useState<any>(null);
  const [isDetailsModalOpen, setIsDetailsModalOpen] = useState(false);
  const [isLoteDetailsOpen, setIsLoteDetailsOpen] = useState(false);
  const [lotToView, setLotToView] = useState<any>(null);
  const [searchParams, setSearchParams] = useSearchParams();
  const rawTab = (searchParams.get('tab') || 'ATIVO').toUpperCase();
  const activeTab = (
    ['ATIVO', 'PENDENTE', 'ARQUIVADO', 'FINALIZADO'].includes(rawTab) ? rawTab : 'ATIVO'
  ) as 'ATIVO' | 'PENDENTE' | 'ARQUIVADO' | 'FINALIZADO';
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
  const [isProcessModalOpen, setIsProcessModalOpen] = useState(false);
  const [lotToMove, setLotToMove] = useState<any>(null);
  const [lotToProcess, setLotToProcess] = useState<any>(null);
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'LotManagement_showAdvancedFilters',
    false
  );
  const [filterValues, setFilterValues] = useState({
    dateStart: '',
    dateEnd: '',
    finalidades: [] as string[],
    minOccupancy: 0,
    uniformityLevel: 'all',
  });
  const [viewMode, setViewMode] = useViewMode('pecuaria-lot-management', 'grid');

  const [page, setPage] = useState(1);
  const pageSize = 12;

  const hasActiveFilters =
    !!debouncedSearchTerm.trim() ||
    !!filterValues.dateStart ||
    !!filterValues.dateEnd ||
    filterValues.finalidades.length > 0 ||
    filterValues.minOccupancy > 0 ||
    filterValues.uniformityLevel !== 'all';

  const clearAllFilters = () => {
    setSearchTerm('');
    setFilterValues({
      dateStart: '',
      dateEnd: '',
      finalidades: [],
      minOccupancy: 0,
      uniformityLevel: 'all',
    });
  };

  // Aba, busca e filtros são resolvidos no servidor (paginação, contagens e KPIs
  // batem com o que aparece). Qualquer mudança volta para a página 1.
  const serverFilters = {
    tab: activeTab,
    search: debouncedSearchTerm.trim(),
    ...filterValues,
  };
  const filtersKey = JSON.stringify(serverFilters);
  // Ajuste de estado durante a renderização (padrão do React; evita efeito + render extra).
  const [prevFiltersKey, setPrevFiltersKey] = useState(filtersKey);
  if (prevFiltersKey !== filtersKey) {
    setPrevFiltersKey(filtersKey);
    setPage(1);
  }

  // Relógio para o SLA dos lotes pendentes (Date.now() não pode ser chamado no render).
  const [agora, setAgora] = useState(() => Date.now());
  useEffect(() => {
    const id = setInterval(() => setAgora(Date.now()), 60_000);
    return () => clearInterval(id);
  }, []);

  const {
    data: fetchedLotsRaw = [],
    stats = [],
    loading = false,
    error = null,
    totalCount = 0,
    meta,
    refresh,
  } = useReportData('lotes', { page, pageSize, filters: serverFilters });

  // O hook tipa as linhas como Record<string, unknown>; esta tela usa os campos do lote.
  const fetchedLots = fetchedLotsRaw as any[];

  const tabCounts: Record<string, number> = meta?.tabCounts || {};
  const pendingAlertCount: number = meta?.pendingAlertCount || 0;
  // Carência/peso/GMD que não puderam ser consultados NÃO viram "zero em carência": avisa.
  const indicadoresIndisponiveis = !!(meta?.carenciaIndisponivel || meta?.metricasIndisponiveis);
  useEffect(() => {
    if (indicadoresIndisponiveis) {
      toast.error('Não foi possível calcular carência, peso ou GMD dos lotes. Atualize a página.', {
        id: 'lotes-indicadores-indisponiveis',
      });
    }
  }, [indicadoresIndisponiveis]);

  const handleOpenCreate = () => {
    setSelectedLot(null);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  const handleOpenEdit = (lot: any) => {
    setSelectedLot(lot);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  const toggleArchiveMutation = useMutation({
    mutationFn: async ({
      lot,
      newStatus,
      isArchived,
    }: {
      lot: any;
      newStatus: string;
      isArchived: boolean;
    }) => {
      const { error } = await supabase
        .from('lotes')
        .update({ status: newStatus })
        .eq('id', lot.id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }

      if (activeTenantId) {
        await logAudit({
          tenant_id: activeTenantId,
          user_id: user?.id,
          action: isArchived ? 'RESTORE' : 'ARCHIVE',
          entity: 'Lote',
          entity_id: lot.id,
          description: `Lote "${lot.nome}" foi ${isArchived ? 'reativado' : 'arquivado'}`,
          old_data: { status: lot.status || 'ATIVO' },
          new_data: { status: newStatus },
        });
      }
    },
    onSuccess: () => {
      atualizarCadastro(queryClient, 'lotes');
      toast.success('Lote atualizado com sucesso.');
    },
    onError: (err: any) => {
      toast.error(`Erro ao arquivar/reativar lote: ${err.message}`);
      refresh();
    },
  });

  const handleToggleArchive = async (lot: any) => {
    const isArchived = lot.status?.toUpperCase() === 'ARQUIVADO';
    const newStatus = isArchived ? 'ATIVO' : 'ARQUIVADO';
    if (!isArchived) {
      // Sempre bloquear se houver erro na consulta — nunca usar heurística de nome
      const { count, error: countError } = await supabase
        .from('animais')
        .select('*', { count: 'exact', head: true })
        .eq('lote_id', lot.id)
        .not('status', 'in', '("ABATIDO","MORTO","VENDIDO","DESCARTADO","EXTRAVIADO")')
        .is('deleted_at', null)
        .eq('tenant_id', activeTenantId);

      if (countError) {
        toast.error('Não foi possível verificar os animais do lote. Tente novamente.');
        return;
      }

      if (count && count > 0) {
        toast.error(
          `Lote "${lot.nome}" possui ${count} animais ativos. Remaneje antes de arquivar.`
        );
        return;
      }
    }

    const isConfirmed = await confirm({
      title: isArchived ? 'Reativar lote' : 'Arquivar lote',
      description: isArchived
        ? `Reativar o lote "${lot.nome}"? Ele volta para a aba Ativos e pode receber animais.`
        : `Arquivar o lote "${lot.nome}"? Ele sai de uso, mas o histórico é mantido e você pode reativá-lo depois.`,
      confirmText: isArchived ? 'Reativar' : 'Arquivar',
      cancelText: 'Cancelar',
      variant: 'warning',
    });
    if (!isConfirmed) {
      return;
    }

    // Optimistic update removido para garantir SOT no React Query

    toggleArchiveMutation.mutate({ lot, newStatus, isArchived });
  };

  const finalizeLotMutation = useMutation({
    mutationFn: async (lot: any) => {
      // PCT-15 (REB-18): o servidor apura o resultado, grava o retrato e muda o status numa transação só.
      const { data: resultado, error } = await supabase.rpc('lote_finalizar', {
        p_lote_id: lot.id,
      });
      if (error) {
        throw error;
      }
      if (activeTenantId) {
        await logAudit({
          tenant_id: activeTenantId,
          user_id: user?.id,
          action: 'FINALIZE',
          entity: 'Lote',
          entity_id: lot.id,
          description: `Lote "${lot.nome}" foi finalizado`,
          old_data: { status: lot.status || 'ATIVO' },
          new_data: { status: 'FINALIZADO' },
        });
      }
      return resultado as ResultadoLote | null;
    },
    onSuccess: (resultado) => {
      atualizarCadastro(queryClient, 'lotes');
      queryClient.invalidateQueries({ queryKey: ['resultado-lote'] });
      queryClient.invalidateQueries({ queryKey: ['resultado-lotes'] });
      setIsLoteDetailsOpen(false);
      const margem = numeroOuNulo(resultado?.margem);
      toast.success(
        margem !== null
          ? `Lote encerrado. Resultado: ${formatarReais(margem)} de margem. Ele passa a aparecer na aba Finalizados.`
          : 'Lote encerrado. Ele passa a aparecer na aba Finalizados.'
      );
    },
    onError: (err: any) => {
      toast.error(`Erro ao finalizar lote: ${err.message}`);
      refresh();
    },
  });

  const handleFinalize = async (lot: any) => {
    // Finalizar encerra o ciclo: só é permitido com o lote vazio (animais já vendidos/abatidos/remanejados).
    const { count, error: countError } = await supabase
      .from('animais')
      .select('*', { count: 'exact', head: true })
      .eq('lote_id', lot.id)
      .eq('tenant_id', activeTenantId)
      .is('deleted_at', null)
      .not('status', 'in', '("ABATIDO","MORTO","VENDIDO","DESCARTADO","EXTRAVIADO")');

    if (countError) {
      toast.error('Não foi possível verificar os animais do lote. Tente novamente.');
      return;
    }
    if (count && count > 0) {
      toast.error(`Lote "${lot.nome}" ainda tem ${count} animal(is). Remaneje antes de finalizar.`);
      return;
    }

    const isConfirmed = await confirm({
      title: 'Encerrar lote',
      description: `Encerrar o lote "${lot.nome}"? O resultado (custo da @ produzida, custo por cabeça/dia e margem) é calculado e guardado, e o lote deixa de receber animais. O histórico é mantido.`,
      confirmText: 'Encerrar lote',
      cancelText: 'Cancelar',
      variant: 'warning',
    });
    if (!isConfirmed) {
      return;
    }

    finalizeLotMutation.mutate(lot);
  };

  const deleteLotMutation = useMutation({
    mutationFn: async (id: string) => {
      // Soft delete com deleção lógica do timestamp
      const { error } = await supabase
        .from('lotes')
        .update({
          status: 'FINALIZADO',
          deleted_at: new Date().toISOString(),
        })
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onMutate: async (deletedId) => {
      await queryClient.cancelQueries({ queryKey: ['report'] });
      const previousQueries = queryClient.getQueriesData({ queryKey: ['report'] });
      queryClient.setQueriesData({ queryKey: ['report'] }, (old: any) => {
        if (!old) {
          return old;
        }
        return {
          ...old,
          data: old.data ? old.data.filter((item: any) => item.id !== deletedId) : [],
        };
      });
      return { previousQueries };
    },
    onSuccess: () => {
      toast.success('Lote excluído.');
      atualizarCadastro(queryClient, 'lotes');
    },
    onError: (err: any, deletedId, context: any) => {
      if (context?.previousQueries) {
        context.previousQueries.forEach(([queryKey, data]: any) => {
          queryClient.setQueryData(queryKey, data);
        });
      }
      toast.error(`Erro ao excluir lote: ${err.message}`);
    },
  });

  const handleDelete = async (id: string) => {
    // Excluir um lote com animais deixaria esses animais presos a um lote invisível.
    const { count, error: countError } = await supabase
      .from('animais')
      .select('*', { count: 'exact', head: true })
      .eq('lote_id', id)
      .eq('tenant_id', activeTenantId)
      .is('deleted_at', null)
      .not('status', 'in', '("ABATIDO","MORTO","VENDIDO","DESCARTADO","EXTRAVIADO")');

    if (countError) {
      toast.error('Não foi possível verificar os animais do lote. Tente novamente.');
      return;
    }
    if (count && count > 0) {
      toast.error(`Este lote possui ${count} animal(is). Remaneje os animais antes de excluir.`);
      return;
    }

    const isConfirmed = await confirm({
      title: 'Excluir lote',
      description:
        'Deseja excluir este lote? Ele deixará de aparecer nas listas. Para apenas tirá-lo de uso mantendo o histórico, prefira Arquivar.',
      confirmText: 'Confirmar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }

    // Optimistic update removido

    deleteLotMutation.mutate(id);
  };

  // "Detalhes" abre o resumo do lote; "Ver animais" abre a lista de animais.
  const handleViewDetails = (lot: any) => {
    setLotToView(lot);
    setIsLoteDetailsOpen(true);
  };

  const handleViewAnimals = (lot: any) => {
    setLotToView(lot);
    setIsLoteDetailsOpen(false);
    setIsDetailsModalOpen(true);
  };

  const saveLotMutation = useMutation({
    mutationFn: async (payload: any) => {
      if (selectedLot) {
        const lidoEm = (selectedLot as { updated_at?: string }).updated_at;
        let consulta = supabase
          .from('lotes')
          .update(payload)
          .eq('id', selectedLot.id)
          .eq('tenant_id', activeTenantId);
        if (lidoEm) {
          consulta = consulta.eq('updated_at', lidoEm);
        }
        const { data: atualizadas, error } = await consulta.select('id');
        if (error) {
          throw error;
        }
        exigirLinhaAtualizada(atualizadas, lidoEm);
      } else {
        const { error } = await supabase.from('lotes').insert([
          {
            ...insertPayload,
            ...payload,
          },
        ]);
        if (error) {
          throw error;
        }
      }
    },
    onSuccess: () => {
      atualizarCadastro(queryClient, 'lotes');
      setIsModalOpen(false);
      toast.success(selectedLot ? 'Lote atualizado com sucesso.' : 'Lote cadastrado com sucesso.');
    },
    onError: (err: any) => {
      if (err?.code === '23505') {
        toast.error('Já existe um lote com este nome. Escolha um nome diferente.');
      } else if (err?.code === '23514' && !/check constraint/i.test(err?.message ?? '')) {
        // regra de metas do lote: o servidor já manda a frase pronta
        toast.error(err.message);
      } else {
        toast.error(`Erro ao salvar lote: ${err.message}`);
      }
      refresh();
    },
  });

  const handleSubmit = async (data: any) => {
    const payload = {
      nome: data.nome,
      finalidade: data.finalidade || '',
      descricao: data.descricao,
      status: data.status || 'ATIVO',
      capacidade: parseInt(data.capacidade) || 0,
      data_inicio: data.data_inicio,
      data_fim_prevista: data.data_fim_prevista || null,
      gmd_alvo: parseFloat(data.gmd_alvo) || 0,
      peso_alvo: parseFloat(data.peso_alvo) || 0,
      fazenda_id: data.fazenda_id || null,
      especie_id: 'bovino',
      aptidao_id: 'corte',
      cor: data.cor || '#6366f1',
      dias_ciclo: parseInt(data.dias_ciclo) || null,
      peso_entrada: parseFloat(data.peso_entrada) || null,
      pasto_id: data.pasto_id || null,
      sexo_permitido: data.sexo_permitido || 'MISTO',
      regime_alimentar: data.regime_alimentar || null,
      custo_diario: parseFloat(data.custo_diario) || null,
      programa_bonificacao: data.programa_bonificacao || null,
      meta_rendimento_carcaca: parseFloat(data.meta_rendimento_carcaca) || null,
      peso_carcaca_alvo: parseFloat(data.peso_carcaca_alvo) || null,
      exige_rastreabilidade: data.exige_rastreabilidade || false,
      // Campos NF/SLA — persistidos apenas quando PENDENTE (mas enviados sempre; banco ignora null)
      data_limite: data.data_limite || null,
      fornecedor: data.fornecedor || null,
      nf_numero: data.nf_numero || null,
      quantidade_nota: parseInt(data.quantidade_nota) || null,
      custo_total_aquisicao: parseFloat(data.custo_total_aquisicao) || null,
      custo_por_cabeca: parseFloat(data.custo_por_cabeca) || null,
    };

    // Optimistic insert/update removido

    // Espera gravar: se o banco recusar, o formulário continua aberto e o rascunho não é apagado.
    await saveLotMutation.mutateAsync(payload);
  };

  const handleExport = async (format: 'csv' | 'excel' | 'pdf') => {
    // Exporta TODOS os lotes da aba/filtros atuais, não só a página visível.
    let lotsToExport: any[] = fetchedLots;
    try {
      if (activeTenantId) {
        const all = await fetchReportDataById(
          'lotes',
          activeTenantId,
          activeFarmId || undefined,
          1,
          1000,
          serverFilters
        );
        lotsToExport = all.data;
      }
    } catch {
      toast.error('Não foi possível carregar todos os lotes; exportando a página atual.');
    }
    if (lotsToExport.length === 0) {
      toast.error('Não há lotes para exportar nesta aba.');
      return;
    }

    const exportData = lotsToExport.map((item: any) => ({
      Nome: item.nome,
      Status: item.status || 'ATIVO',
      Finalidade: item.finalidade || '',
      Animais: item.quantidade_animais ?? 0,
      Capacidade: item.capacidade || '',
      Ocupacao_Pct: item.capacidade
        ? Math.round(((item.quantidade_animais || 0) / item.capacidade) * 100)
        : '',
      Peso_Medio_Kg: item.peso_medio ? Math.round(item.peso_medio) : '',
      CV_Peso_Pct: item.cv_peso != null ? Number(item.cv_peso.toFixed(1)) : '',
      GMD_Real: item.gmd_real != null ? Number(Number(item.gmd_real).toFixed(3)) : '',
      GMD_Alvo: item.gmd_alvo,
      Peso_Alvo: item.peso_alvo,
      Data_Inicio: item.data_inicio,
    }));

    if (format === 'csv') {
      // Excel pt-BR (separador ';') lê "1.2" como data e "2026-10-01" como texto:
      // no CSV, decimais saem com vírgula e a data como dd/mm/aaaa.
      const csvData = exportData.map((row) =>
        Object.fromEntries(
          Object.entries(row).map(([k, v]) => [
            k,
            k === 'Data_Inicio'
              ? v
                ? new Date(`${v}T12:00:00`).toLocaleDateString('pt-BR')
                : ''
              : typeof v === 'number'
                ? String(v).replace('.', ',')
                : v,
          ])
        )
      );
      exportToCSV(csvData, 'log_lotes');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'log_lotes');
    } else if (format === 'pdf') {
      // No PDF as 12 colunas disputam a largura da folha: rótulos curtos e legíveis
      // (os nomes internos como "Ocupacao_Pct" apareciam crus e quebrados no meio da palavra).
      const decimalBR = (v: unknown) => (typeof v === 'number' ? String(v).replace('.', ',') : v);
      const pdfData = exportData.map((row) => ({
        Nome: row.Nome,
        Status: row.Status,
        Finalidade: row.Finalidade,
        Animais: row.Animais,
        'Cap.': row.Capacidade,
        'Ocup. %': row.Ocupacao_Pct,
        'Peso méd. kg': row.Peso_Medio_Kg,
        'CV %': decimalBR(row.CV_Peso_Pct),
        'GMD real': decimalBR(row.GMD_Real),
        'GMD meta': decimalBR(row.GMD_Alvo),
        'Peso alvo': decimalBR(row.Peso_Alvo),
        Início: row.Data_Inicio
          ? new Date(`${row.Data_Inicio}T12:00:00`).toLocaleDateString('pt-BR')
          : '',
      }));
      exportToPDF(pdfData, 'log_lotes', 'Relatório de Lotes');
    }
  };

  // Já vem filtrado (aba, busca, finalidade, datas, ocupação, uniformidade) e
  // paginado do servidor.
  const filteredLots = fetchedLots;

  const tableColumns = [
    {
      header: 'Lote / Código',
      accessor: (item: any) => (
        <div style={{ display: 'flex', alignItems: 'center', gap: '8px', textAlign: 'left' }}>
          <div
            style={{
              width: '10px',
              height: '10px',
              borderRadius: '50%',
              backgroundColor: item.cor || '#6366f1',
              flexShrink: 0,
              boxShadow: `0 0 6px ${item.cor || '#6366f1'}66`,
            }}
          />
          <div style={{ display: 'flex', flexDirection: 'column', gap: '2px' }}>
            <span className="main-text" style={{ fontWeight: 800, color: '#1e293b' }}>
              {item.nome}
            </span>
            <span
              className="sub-meta"
              style={{ color: '#64748b', fontSize: '10px', fontWeight: 600 }}
            >
              ID: {item.id?.slice(0, 8).toUpperCase()}
            </span>
          </div>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Finalidade / Categoria',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span style={{ fontSize: '12px', fontWeight: 600, color: '#334155' }}>
            {item.finalidade || item.descricao || '---'}
          </span>
          <span
            className="sub-meta"
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: '4px',
              textTransform: 'uppercase',
              fontWeight: 700,
              fontSize: '9px',
              letterSpacing: '0.05em',
              color: '#94a3b8',
            }}
          >
            <Tag size={10} /> Bovinos
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Capacidade & Ocupação',
      accessor: (item: any) => {
        const currentAnimals = item.quantidade_animais || 0;
        const occupancy = item.capacidade
          ? Math.min(100, Math.round((currentAnimals / item.capacidade) * 100))
          : 0;
        const isOvercrowded = occupancy > 90;
        return (
          <div
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: '4px',
              minWidth: '140px',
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
                fontStyle: 'italic',
                color: '#64748b',
              }}
            >
              <span style={{ display: 'flex', alignItems: 'center', gap: '4px' }}>
                <Users size={10} /> OCUPAÇÃO
              </span>
              <span style={{ color: isOvercrowded ? '#f43f5e' : '#6366f1' }}>{occupancy}%</span>
            </div>
            <div
              style={{
                height: '6px',
                backgroundColor: '#f1f5f9',
                borderRadius: '99px',
                overflow: 'hidden',
              }}
            >
              <div
                style={{
                  height: '100%',
                  borderRadius: '99px',
                  transition: 'width 0.5s',
                  backgroundColor: isOvercrowded ? '#f43f5e' : '#6366f1',
                  width: `${occupancy}%`,
                }}
              />
            </div>
            <span style={{ fontSize: '9px', fontWeight: 700, color: '#94a3b8', marginTop: '2px' }}>
              {currentAnimals} /{' '}
              {item.capacidade ? `${item.capacidade} cabeças` : '--- (capacidade não definida)'}
            </span>
          </div>
        );
      },
      align: 'left' as const,
    },
    {
      header: 'Meta (GMD Alvo)',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            flexDirection: 'column',
            alignItems: 'center',
            justifyContent: 'center',
            gap: '4px',
          }}
        >
          <div
            style={{
              color: '#059669',
              backgroundColor: '#ecfdf5',
              padding: '2px 8px',
              borderRadius: '9999px',
              border: '1px solid #d1fae5',
              fontSize: '10px',
              fontWeight: 900,
              display: 'flex',
              alignItems: 'center',
              gap: '4px',
            }}
          >
            <TrendingUp size={10} /> {item.gmd_alvo ? `${item.gmd_alvo} kg/d` : 'N/D'}
          </div>
          <span
            style={{
              fontSize: '9px',
              fontWeight: 700,
              color: '#94a3b8',
              letterSpacing: '0.05em',
              textTransform: 'uppercase',
            }}
          >
            {item.gmd_real != null
              ? `Real ${Number(item.gmd_real).toFixed(2).replace('.', ',')}`
              : 'Real ---'}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Ciclo / Dias de Uso',
      accessor: (item: any) => {
        let days = 0;
        if (item.data_inicio) {
          days = Math.floor(
            (new Date().getTime() - new Date(item.data_inicio).getTime()) / (1000 * 3600 * 24)
          );
        }
        return (
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
              gap: '6px',
              color: '#64748b',
              fontWeight: 600,
              fontSize: '12px',
            }}
          >
            <Calendar size={14} />
            <span>{days > 0 ? `${days} dias` : 'Hoje'}</span>
          </div>
        );
      },
      align: 'center' as const,
    },
    {
      header: 'Atenção',
      accessor: (item: any) => {
        const lista: Array<{ nivel: string; texto: string }> = item.alertas || [];
        if (lista.length === 0) {
          return <span style={{ color: '#94a3b8', fontSize: 11 }}>—</span>;
        }
        const primeiro = lista[0];
        return (
          <div
            className="card-alerts"
            style={{ justifyContent: 'center', flexWrap: 'nowrap' }}
            title={lista.map((a) => `• ${a.texto}`).join('\n')}
          >
            <span className={`lot-alert ${primeiro.nivel}`} style={{ maxWidth: 220 }}>
              {primeiro.texto}
            </span>
            {lista.length > 1 && <span className="lot-alert more">+{lista.length - 1}</span>}
          </div>
        );
      },
      align: 'center' as const,
    },
    {
      header: 'Status Operacional',
      accessor: (item: any) => {
        const st = (item.status || 'ATIVO').toUpperCase();
        const isActive = st === 'ATIVO';
        const label =
          st === 'ATIVO'
            ? 'EM USO'
            : st === 'PENDENTE'
              ? 'PENDENTE (NF)'
              : st === 'FINALIZADO'
                ? 'FINALIZADO'
                : 'ARQUIVADO';
        return (
          <div style={{ display: 'flex', justifyContent: 'center' }}>
            <span className={`status-pill ${isActive ? 'active' : 'warning'}`}>{label}</span>
          </div>
        );
      },
      align: 'center' as const,
    },
  ];

  return (
    <div className="lot-mgmt-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Bovinocultura', href: '/bovinocultura/dashboard' },
              { label: 'Lotes' },
            ]}
          />
          <h1 className="page-title">Lotes</h1>
          <p className="page-subtitle">
            Organização do rebanho, rastreabilidade por grupo e controle de lotação em tempo real.
          </p>
        </div>
        <div className="page-actions">
          {can('bovinocultura_lotes', 'write') && (
            <button className="glass-btn secondary" onClick={() => setIsAssignModalOpen(true)}>
              <UserPlus size={18} />
              ASSOCIAR ANIMAIS
            </button>
          )}
          {can('bovinocultura_lotes', 'write') && (
            <button className="glass-btn secondary" onClick={() => setIsRelocateModalOpen(true)}>
              <ArrowRightLeft size={18} />
              REMANEJAR
            </button>
          )}
          {can('bovinocultura_lotes', 'write') && (
            <button className="primary-btn" onClick={handleOpenCreate}>
              <Plus size={18} />
              NOVO LOTE
            </button>
          )}
        </div>
      </header>

      <div className="next-gen-kpi-grid">
        {loading
          ? Array(4)
              .fill(0)
              .map((_, i) => <KPISkeleton key={i} />)
          : stats?.map((stat: any, idx: number) => <TauzeStatCard key={idx} {...stat} />)}
      </div>

      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          <button
            className={`tauze-tab-item ${activeTab === 'ATIVO' ? 'active' : ''}`}
            onClick={() => setActiveTab('ATIVO')}
          >
            Lotes Ativos
            {(tabCounts.ATIVO || 0) > 0 && (
              <span style={{ opacity: 0.6, marginLeft: 6, fontSize: 11 }}>{tabCounts.ATIVO}</span>
            )}
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'PENDENTE' ? 'active' : ''}`}
            onClick={() => setActiveTab('PENDENTE')}
            style={{ display: 'flex', alignItems: 'center', gap: '6px' }}
          >
            Pendentes
            {(tabCounts.PENDENTE || 0) > 0 && (
              <span
                style={{
                  fontSize: '10px',
                  background:
                    pendingAlertCount > 0 ? 'hsl(var(--danger, 0 84% 60%))' : 'hsl(var(--warning))',
                  color: '#fff',
                  padding: '2px 6px',
                  borderRadius: '10px',
                  fontWeight: 800,
                }}
              >
                {tabCounts.PENDENTE}
              </span>
            )}
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'FINALIZADO' ? 'active' : ''}`}
            onClick={() => setActiveTab('FINALIZADO')}
          >
            Finalizados
            {(tabCounts.FINALIZADO || 0) > 0 && (
              <span style={{ opacity: 0.6, marginLeft: 6, fontSize: 11 }}>
                {tabCounts.FINALIZADO}
              </span>
            )}
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'ARQUIVADO' ? 'active' : ''}`}
            onClick={() => setActiveTab('ARQUIVADO')}
          >
            Arquivados
            {(tabCounts.ARQUIVADO || 0) > 0 && (
              <span style={{ opacity: 0.6, marginLeft: 6, fontSize: 11 }}>
                {tabCounts.ARQUIVADO}
              </span>
            )}
          </button>
        </div>

        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Filtrar por nome do lote..."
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
            title={hasActiveFilters ? 'Filtros Avançados (há filtros ativos)' : 'Filtros Avançados'}
            onClick={() => setShowAdvancedFilters(!showAdvancedFilters)}
            style={{ position: 'relative' }}
          >
            <Filter size={20} />
            {hasActiveFilters && (
              <span
                style={{
                  position: 'absolute',
                  top: 6,
                  right: 6,
                  width: 8,
                  height: 8,
                  borderRadius: '50%',
                  background: '#f59e0b',
                }}
              />
            )}
          </button>
          <div className="export-dropdown-container">
            <button
              className="icon-btn-secondary"
              title="Exportar"
              onClick={() => {
                const menu = document.getElementById('export-menu-lots');
                if (menu) {
                  menu.classList.toggle('active');
                }
              }}
            >
              <FileText size={20} />
            </button>
            <div id="export-menu-lots" className="export-menu">
              <button
                onClick={() => {
                  handleExport('csv');
                  document.getElementById('export-menu-lots')?.classList.remove('active');
                }}
              >
                Excel (.CSV)
              </button>
              <button
                onClick={() => {
                  handleExport('excel');
                  document.getElementById('export-menu-lots')?.classList.remove('active');
                }}
              >
                Excel (.xlsx)
              </button>
              <button
                onClick={() => {
                  handleExport('pdf');
                  document.getElementById('export-menu-lots')?.classList.remove('active');
                }}
              >
                PDF
              </button>
            </div>
          </div>
        </div>
      </div>

      <LotFilterModal
        isOpen={showAdvancedFilters}
        onClose={() => setShowAdvancedFilters(false)}
        filters={filterValues}
        setFilters={setFilterValues}
      />

      <div className="management-content">
        {viewMode === 'list' ? (
          <ModernTable
            emptyState={
              hasActiveFilters ? (
                <EmptyState
                  title="Nenhum lote encontrado"
                  description="Nenhum lote desta aba atende à busca e aos filtros aplicados."
                  actionLabel="Limpar filtros"
                  onAction={clearAllFilters}
                  icon={Search}
                />
              ) : activeTab === 'ATIVO' ? (
                <EmptyState
                  title="Nenhum lote ativo"
                  description="Nenhum lote ativo nesta fazenda. Organize o rebanho criando um lote de manejo."
                  actionLabel={can('bovinocultura_lotes', 'write') ? 'Novo Lote' : undefined}
                  onAction={can('bovinocultura_lotes', 'write') ? handleOpenCreate : undefined}
                  icon={Layers}
                />
              ) : (
                <EmptyState
                  title="Nada por aqui"
                  description={EMPTY_TAB_TEXT[activeTab]}
                  icon={Layers}
                />
              )
            }
            data={filteredLots}
            columns={tableColumns}
            loading={loading}
            hideHeader={true}
            totalCount={totalCount}
            currentPage={page}
            onPageChange={setPage}
            itemsPerPage={pageSize}
            searchPlaceholder="Filtrar base de lotes..."
            actions={(item) => (
              <div className="modern-actions">
                <button
                  className="action-dot info"
                  onClick={() => handleViewDetails(item)}
                  title="Detalhes do lote"
                  aria-label="Detalhes do lote"
                >
                  <Eye size={18} />
                </button>
                {can('financeiro', 'read') &&
                  can('mercado', 'read') &&
                  item.status?.toUpperCase() === 'ATIVO' && (
                    <button
                      className="action-dot info"
                      onClick={() => navigate(`/mercado/indicadores?lote=${item.id}`)}
                      title="Venda projetada: margem hoje e segurando o lote"
                      aria-label="Venda projetada do lote"
                    >
                      <TrendingUp size={18} />
                    </button>
                  )}
                {can('bovinocultura_pastos', 'write') && item.status?.toUpperCase() === 'ATIVO' && (
                  <button
                    className="action-dot info"
                    onClick={() => setLotToMove(item)}
                    title="Mover de pasto"
                    aria-label="Mover lote de pasto"
                  >
                    <MapPin size={18} />
                  </button>
                )}
                {can('bovinocultura_lotes', 'write') && (
                  <button
                    className="action-dot edit"
                    onClick={() => handleOpenEdit(item)}
                    title="Editar lote"
                    aria-label="Editar lote"
                  >
                    <Edit3 size={18} />
                  </button>
                )}
                {can('bovinocultura_lotes', 'write') && (
                  <button
                    className={`action-dot ${item.status?.toUpperCase() === 'ARQUIVADO' ? 'success' : 'warning'}`}
                    onClick={() => handleToggleArchive(item)}
                    title={
                      item.status?.toUpperCase() === 'ARQUIVADO' ? 'Reativar Lote' : 'Arquivar Lote'
                    }
                    aria-label={
                      item.status?.toUpperCase() === 'ARQUIVADO' ? 'Reativar lote' : 'Arquivar lote'
                    }
                  >
                    {item.status?.toUpperCase() === 'ARQUIVADO' ? (
                      <RefreshCw size={18} />
                    ) : (
                      <Archive size={18} />
                    )}
                  </button>
                )}
                {can('bovinocultura_lotes', 'delete') && (
                  <button
                    className="action-dot delete"
                    onClick={() => handleDelete(item.id)}
                    title="Excluir lote"
                    aria-label="Excluir lote"
                  >
                    <Trash2 size={18} />
                  </button>
                )}
              </div>
            )}
          />
        ) : (
          <div className="lot-cards-grid animate-fade-in">
            {filteredLots.length === 0 ? (
              <div
                className="lot-card-premium"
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
                  {hasActiveFilters ? <Search size={22} /> : <Layers size={22} />}
                </div>
                <h3
                  style={{
                    fontSize: '14px',
                    fontWeight: 800,
                    color: 'hsl(var(--text-main))',
                    margin: 0,
                  }}
                >
                  {hasActiveFilters
                    ? 'Nenhum lote encontrado'
                    : activeTab === 'ATIVO'
                      ? 'Nenhum lote ativo'
                      : 'Nada por aqui'}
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
                  {hasActiveFilters
                    ? 'Nenhum lote desta aba atende à busca e aos filtros aplicados.'
                    : activeTab === 'ATIVO'
                      ? 'Não há lotes ativos nesta fazenda.'
                      : EMPTY_TAB_TEXT[activeTab]}
                </p>
                {hasActiveFilters && (
                  <button
                    className="glass-btn secondary"
                    onClick={clearAllFilters}
                    style={{
                      fontSize: '10.5px',
                      padding: '6px 12px',
                      height: '30px',
                      marginTop: '4px',
                      minHeight: 'auto',
                    }}
                  >
                    Limpar filtros
                  </button>
                )}
                {!hasActiveFilters &&
                  activeTab === 'ATIVO' &&
                  can('bovinocultura_lotes', 'write') && (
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
                      <Plus size={14} /> NOVO LOTE
                    </button>
                  )}
              </div>
            ) : (
              filteredLots.map((l) => {
                if (activeTab === 'PENDENTE') {
                  // SLA dinâmico — nunca usa data fixa
                  const now = agora;
                  const limite = l.data_limite ? new Date(l.data_limite).getTime() : null;
                  const isSlaExpired = limite !== null && limite < now;
                  const isSlaWarning =
                    limite !== null && !isSlaExpired && limite < now + 3 * 24 * 60 * 60 * 1000;
                  const daysLeft =
                    limite !== null ? Math.ceil((limite - now) / (1000 * 60 * 60 * 24)) : null;

                  const slaBorderColor = isSlaExpired
                    ? '#ef4444'
                    : isSlaWarning
                      ? '#f59e0b'
                      : '#10b981';
                  const slaCardClass = isSlaExpired
                    ? 'danger-badge'
                    : isSlaWarning
                      ? 'warning-badge'
                      : 'info-badge';
                  return (
                    <div
                      key={l.id}
                      className={`lot-card-premium ${slaCardClass}`}
                      style={{ animation: isSlaExpired ? 'pulse-border 2s infinite' : 'none' }}
                    >
                      <div
                        style={{
                          position: 'absolute',
                          left: 0,
                          top: 0,
                          bottom: 0,
                          width: '6px',
                          backgroundColor: slaBorderColor,
                          boxShadow: `4px 0 15px ${slaBorderColor}55`,
                          zIndex: 2,
                        }}
                      />
                      <div className="card-left-section" style={{ width: '120px' }}>
                        <div
                          className="card-avatar"
                          style={{
                            backgroundColor: isSlaExpired
                              ? 'rgba(239,68,68,0.1)'
                              : isSlaWarning
                                ? 'rgba(245,158,11,0.1)'
                                : 'rgba(16,185,129,0.1)',
                            color: isSlaExpired ? '#ef4444' : isSlaWarning ? '#f59e0b' : '#10b981',
                            borderColor: isSlaExpired
                              ? 'rgba(239,68,68,0.2)'
                              : isSlaWarning
                                ? 'rgba(245,158,11,0.2)'
                                : 'rgba(16,185,129,0.2)',
                          }}
                        >
                          <Truck size={28} />
                        </div>
                        <span
                          style={{
                            fontSize: '10px',
                            fontWeight: 800,
                            color: 'hsl(var(--text-muted))',
                            textAlign: 'center',
                            margin: '4px 0',
                          }}
                        >
                          NF DE ENTRADA
                        </span>
                      </div>

                      <div
                        className="card-main-content"
                        style={{
                          display: 'flex',
                          flexDirection: 'column',
                          gap: '8px',
                          padding: '16px 20px',
                        }}
                      >
                        <div
                          style={{
                            display: 'flex',
                            justifyContent: 'space-between',
                            alignItems: 'flex-start',
                          }}
                        >
                          <div>
                            <h3
                              style={{
                                fontSize: '15.5px',
                                fontWeight: 900,
                                color: 'hsl(var(--text-main))',
                                margin: 0,
                              }}
                            >
                              {l.nome}
                            </h3>
                            <span
                              style={{
                                fontSize: '11px',
                                color: 'hsl(var(--text-muted))',
                                fontWeight: 600,
                              }}
                            >
                              Fornecedor: {l.fornecedor || 'não informado'}
                            </span>
                          </div>
                          <span
                            className={`status-pill mini ${
                              isSlaExpired ? 'stopped' : isSlaWarning ? 'pending' : 'active'
                            }`}
                            style={{
                              display: 'flex',
                              alignItems: 'center',
                              gap: 4,
                              fontSize: '9px',
                              fontWeight: 800,
                            }}
                          >
                            {isSlaExpired ? (
                              <>
                                <AlertTriangle size={10} /> SLA EXPIRADO
                              </>
                            ) : isSlaWarning ? (
                              <>
                                <Clock size={10} /> VENCENDO
                              </>
                            ) : (
                              <>
                                <CheckCircle2 size={10} /> AGUARDANDO
                              </>
                            )}
                          </span>
                        </div>

                        {/* Custo total e custo/cabeça */}
                        <div
                          style={{
                            display: 'grid',
                            gridTemplateColumns: '1fr 1fr 1fr',
                            gap: '8px',
                            background: 'hsl(var(--bg-main)/0.4)',
                            padding: '10px 14px',
                            borderRadius: '12px',
                            border: '1px solid hsl(var(--border)/0.5)',
                          }}
                        >
                          <div>
                            <div
                              style={{
                                fontSize: '9px',
                                fontWeight: 800,
                                color: '#94a3b8',
                                textTransform: 'uppercase',
                              }}
                            >
                              Animais na NF
                            </div>
                            <div
                              style={{
                                fontSize: '14px',
                                fontWeight: 900,
                                color: 'hsl(var(--text-main))',
                              }}
                            >
                              {l.quantidade_nota ?? '---'} Cab.
                            </div>
                          </div>
                          <div>
                            <div
                              style={{
                                fontSize: '9px',
                                fontWeight: 800,
                                color: '#94a3b8',
                                textTransform: 'uppercase',
                              }}
                            >
                              Custo/Cab.
                            </div>
                            <div style={{ fontSize: '13px', fontWeight: 900, color: '#10b981' }}>
                              {l.custo_por_cabeca
                                ? new Intl.NumberFormat('pt-BR', {
                                    style: 'currency',
                                    currency: 'BRL',
                                  }).format(l.custo_por_cabeca)
                                : '---'}
                            </div>
                          </div>
                          <div>
                            <div
                              style={{
                                fontSize: '9px',
                                fontWeight: 800,
                                color: '#94a3b8',
                                textTransform: 'uppercase',
                              }}
                            >
                              Total NF
                            </div>
                            <div
                              style={{
                                fontSize: '13px',
                                fontWeight: 900,
                                color: 'hsl(var(--text-main))',
                              }}
                            >
                              {l.custo_total_aquisicao
                                ? new Intl.NumberFormat('pt-BR', {
                                    style: 'currency',
                                    currency: 'BRL',
                                    notation: 'compact',
                                  }).format(l.custo_total_aquisicao)
                                : '---'}
                            </div>
                          </div>
                        </div>

                        <div
                          style={{
                            display: 'flex',
                            justifyContent: 'space-between',
                            alignItems: 'center',
                            marginTop: 'auto',
                          }}
                        >
                          <span
                            style={{
                              fontSize: '11px',
                              fontWeight: 700,
                              color: isSlaExpired
                                ? '#ef4444'
                                : isSlaWarning
                                  ? '#f59e0b'
                                  : 'hsl(var(--text-muted))',
                              display: 'flex',
                              alignItems: 'center',
                              gap: '4px',
                            }}
                          >
                            <Clock size={12} />
                            {isSlaExpired
                              ? `Expirado em ${l.data_limite ? new Date(l.data_limite).toLocaleDateString('pt-BR') : '---'}`
                              : daysLeft !== null
                                ? `${daysLeft}d restante${daysLeft !== 1 ? 's' : ''}`
                                : 'Sem prazo'}
                          </span>

                          <button
                            className="primary-btn"
                            style={{
                              height: '32px',
                              minHeight: 'auto',
                              padding: '0 14px',
                              fontSize: '11px',
                              fontWeight: 900,
                              background: isSlaExpired
                                ? 'linear-gradient(135deg, #ef4444, #dc2626)'
                                : 'linear-gradient(135deg, hsl(var(--brand)), hsl(var(--brand)/0.8))',
                              boxShadow: isSlaExpired
                                ? '0 4px 12px rgba(239, 68, 68, 0.25)'
                                : '0 4px 12px hsl(var(--brand)/0.25)',
                            }}
                            onClick={() => {
                              setLotToProcess(l);
                              setIsProcessModalOpen(true);
                            }}
                          >
                            PROCESSAR AGORA
                          </button>
                        </div>
                      </div>
                    </div>
                  );
                }

                const cvPeso = (l as any).cv_peso as number | null | undefined;
                const pesoMedio = (l as any).peso_medio as number | null | undefined;
                const animaisPesados = (l as any).animais_pesados as number | undefined;
                const totalAnimals = l.quantidade_animais !== undefined ? l.quantidade_animais : 0;
                const capacity = l.capacidade || 0;
                const occupancyPercent = capacity > 0 ? (totalAnimals / capacity) * 100 : 0;
                const alertas: Array<{ nivel: 'danger' | 'warning' | 'info'; texto: string }> =
                  l.alertas || [];
                const temAlertaCritico = alertas.some((a) => a.nivel === 'danger');
                const temAlertaAtencao = alertas.some((a) => a.nivel === 'warning');
                const gmdReal = l.gmd_real as number | null | undefined;
                const diasEmUso = l.dias_em_uso as number | null | undefined;
                const diasRestantes = l.dias_restantes as number | null | undefined;
                const projecao = l.projecao_peso_alvo as string | null | undefined;

                let badgeClass = 'active'; // green
                let badgeText = 'ATIVO';
                let borderClass = 'active';

                if (l.status?.toUpperCase() === 'ARQUIVADO') {
                  badgeClass = 'stopped';
                  badgeText = 'ARQUIVADO';
                  borderClass = 'danger-badge';
                } else if (l.status?.toUpperCase() === 'FINALIZADO') {
                  badgeClass = 'stopped';
                  badgeText = 'FINALIZADO';
                  borderClass = '';
                } else if (occupancyPercent > 100) {
                  badgeClass = 'stopped';
                  badgeText = 'SUPERLOTADO';
                  borderClass = 'danger-badge';
                } else if (temAlertaCritico) {
                  badgeClass = 'stopped';
                  badgeText = 'CRÍTICO';
                  borderClass = 'danger-badge';
                } else if (occupancyPercent > 80 || temAlertaAtencao) {
                  badgeClass = 'warning-badge';
                  badgeText = 'ATENÇÃO';
                  borderClass = 'warning-badge';
                }

                return (
                  <div key={l.id} className={`lot-card-premium ${borderClass}`}>
                    {/* Indicador de cor vertical personalizado */}
                    <div
                      style={{
                        position: 'absolute',
                        left: 0,
                        top: 0,
                        bottom: 0,
                        width: '6px',
                        backgroundColor:
                          l.cor ||
                          (l.status?.toUpperCase() === 'ARQUIVADO' ? '#94a3b8' : '#10b981'),
                        boxShadow: `4px 0 15px ${l.cor || '#10b981'}55`,
                        zIndex: 2,
                      }}
                    />
                    <div className="card-left-section">
                      <div
                        className="card-avatar"
                        style={{
                          backgroundColor: l.cor ? `${l.cor}15` : undefined,
                          color: l.cor || 'var(--brand)',
                          borderColor: l.cor ? `${l.cor}33` : undefined,
                          boxShadow: l.cor ? `0 8px 20px ${l.cor}15` : undefined,
                        }}
                      >
                        <Layers size={28} />
                      </div>
                      <div className="card-bottom-actions">
                        <button
                          className="action-icon-btn info"
                          onClick={(e) => {
                            e.stopPropagation();
                            handleViewDetails(l);
                          }}
                          title="Detalhes do lote"
                          aria-label="Detalhes do lote"
                        >
                          <Eye size={14} />
                        </button>
                        {can('bovinocultura_pastos', 'write') &&
                          l.status?.toUpperCase() === 'ATIVO' && (
                            <button
                              className="action-icon-btn"
                              onClick={(e) => {
                                e.stopPropagation();
                                setLotToMove(l);
                              }}
                              title="Mover de pasto"
                              aria-label="Mover lote de pasto"
                            >
                              <MapPin size={14} />
                            </button>
                          )}
                        {can('bovinocultura_lotes', 'write') && (
                          <button
                            className="action-icon-btn edit"
                            onClick={(e) => {
                              e.stopPropagation();
                              handleOpenEdit(l);
                            }}
                            title="Editar lote"
                            aria-label="Editar lote"
                          >
                            <Edit3 size={14} />
                          </button>
                        )}
                        {can('bovinocultura_lotes', 'write') && (
                          <button
                            className={`action-icon-btn ${l.status?.toUpperCase() === 'ARQUIVADO' ? 'success' : 'warning'}`}
                            onClick={(e) => {
                              e.stopPropagation();
                              handleToggleArchive(l);
                            }}
                            title={
                              l.status?.toUpperCase() === 'ARQUIVADO'
                                ? 'Reativar Lote'
                                : 'Arquivar Lote'
                            }
                            aria-label={
                              l.status?.toUpperCase() === 'ARQUIVADO'
                                ? 'Reativar lote'
                                : 'Arquivar lote'
                            }
                          >
                            {l.status?.toUpperCase() === 'ARQUIVADO' ? (
                              <RefreshCw size={14} />
                            ) : (
                              <Archive size={14} />
                            )}
                          </button>
                        )}
                        {can('bovinocultura_lotes', 'delete') && (
                          <button
                            className="action-icon-btn delete"
                            onClick={(e) => {
                              e.stopPropagation();
                              handleDelete(l.id);
                            }}
                            title="Excluir lote"
                            aria-label="Excluir lote"
                          >
                            <Trash2 size={14} />
                          </button>
                        )}
                      </div>
                    </div>

                    <div className="card-main-content">
                      <div
                        className="card-header-info"
                        style={{ flexDirection: 'column', alignItems: 'flex-start', gap: '6px' }}
                      >
                        <div className="title-row" style={{ width: '100%' }}>
                          <h3
                            style={{
                              fontSize: '16px',
                              fontWeight: 800,
                              color: 'hsl(var(--text-main))',
                              width: '100%',
                            }}
                          >
                            {l.nome}
                          </h3>
                        </div>
                        <div
                          className="meta-row"
                          style={{ display: 'flex', alignItems: 'center', gap: '8px' }}
                        >
                          <span className={`status-pill mini ${badgeClass}`}>{badgeText}</span>
                          <div className="card-type-meta">
                            {l.finalidade || l.descricao || 'Finalidade não definida'}
                          </div>
                        </div>
                      </div>

                      <div className="card-occupation-section">
                        <div className="occ-header">
                          <span>OCUPAÇÃO ATUAL</span>
                          <span className={occupancyPercent > 100 ? 'critical' : ''}>
                            {Math.round(occupancyPercent)}%
                          </span>
                        </div>
                        <div className="occ-bar-container">
                          <div
                            className={`occ-bar-fill ${occupancyPercent > 100 ? 'critical' : occupancyPercent > 80 ? 'warning' : ''}`}
                            style={{ width: `${Math.min(occupancyPercent, 100)}%` }}
                          />
                        </div>
                        <div className="occ-footer">
                          {totalAnimals} / {capacity > 0 ? `${capacity} Cabeças` : '--- Cabeças'}
                        </div>
                      </div>

                      {badgeText !== 'ARQUIVADO' && badgeText !== 'FINALIZADO' && (
                        <div className="card-perf-grid">
                          <div title="GMD médio dos animais do lote (última pesagem) contra a meta">
                            <span className="perf-label">GMD real</span>
                            <strong>
                              {gmdReal != null ? gmdReal.toFixed(2).replace('.', ',') : '---'}
                            </strong>
                            <span className="perf-sub">
                              {l.gmd_alvo
                                ? `meta ${Number(l.gmd_alvo).toFixed(2).replace('.', ',')}`
                                : 'sem meta'}
                            </span>
                          </div>
                          <div title="Dias desde o início do lote e dias até o fim previsto">
                            <span className="perf-label">Ciclo</span>
                            <strong>
                              {diasEmUso != null ? `${Math.max(diasEmUso, 0)}d` : '---'}
                            </strong>
                            <span
                              className="perf-sub"
                              style={
                                diasRestantes != null && diasRestantes < 0
                                  ? { color: '#ef4444' }
                                  : undefined
                              }
                            >
                              {diasRestantes == null
                                ? 'sem prazo'
                                : diasRestantes >= 0
                                  ? `${diasRestantes}d restantes`
                                  : `${Math.abs(diasRestantes)}d de atraso`}
                            </span>
                          </div>
                          <div title="Peso-alvo de saída; a data é a projeção mantido o GMD real">
                            <span className="perf-label">Peso-alvo</span>
                            <strong>{l.peso_alvo ? `${Math.round(l.peso_alvo)} kg` : '---'}</strong>
                            <span className="perf-sub">
                              {projecao
                                ? `proj. ${projecao.split('-').reverse().slice(0, 2).join('/')}`
                                : 'sem projeção'}
                            </span>
                          </div>
                        </div>
                      )}

                      {alertas.length > 0 && (
                        <div
                          className="card-alerts"
                          title={alertas.map((a) => `• ${a.texto}`).join('\n')}
                        >
                          {alertas.slice(0, 2).map((a, i) => (
                            <span key={i} className={`lot-alert ${a.nivel}`}>
                              {a.nivel === 'info' ? (
                                <AlertCircle size={11} />
                              ) : (
                                <AlertTriangle size={11} />
                              )}
                              {a.texto}
                            </span>
                          ))}
                          {alertas.length > 2 && (
                            <span className="lot-alert more">+{alertas.length - 2}</span>
                          )}
                        </div>
                      )}

                      <div className="card-footer-meta">
                        <div
                          className="meta-item"
                          title={
                            cvPeso != null && pesoMedio
                              ? `Peso médio ${Math.round(pesoMedio)} kg · CV (uniformidade) ${cvPeso.toFixed(1).replace('.', ',')}% em ${animaisPesados} animais`
                              : 'CV de peso exige ao menos 3 animais pesados no lote'
                          }
                        >
                          <TrendingUp size={12} />
                          <span>
                            {pesoMedio ? `${Math.round(pesoMedio)} kg` : '--- kg'}
                            {' · CV '}
                            {cvPeso != null ? `${cvPeso.toFixed(1).replace('.', ',')}%` : '---'}
                          </span>
                        </div>
                        <div className="meta-item">
                          <Activity size={12} />
                          <span className="card-farm-meta">
                            {isGlobalMode ? 'Multi-Fazenda' : activeFarm?.name || 'Fazenda 01'}
                          </span>
                        </div>
                      </div>
                    </div>
                  </div>
                );
              })
            )}
            {can('bovinocultura_lotes', 'write') && (
              <button className="add-lot-card-premium" onClick={handleOpenCreate}>
                <Plus size={32} />
                <span>NOVO LOTE</span>
              </button>
            )}
          </div>
        )}
      </div>

      <LotForm
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        actionId={formActionId}
        onSubmit={handleSubmit}
        initialData={selectedLot}
        loading={saveLotMutation.isPending}
      />

      <RelocateForm
        isOpen={isRelocateModalOpen}
        onClose={() => setIsRelocateModalOpen(false)}
        actionId={formActionId}
        onSubmit={() => {
          refresh();
          setIsRelocateModalOpen(false);
        }}
      />

      <AssignToLoteForm
        isOpen={isAssignModalOpen}
        onClose={() => setIsAssignModalOpen(false)}
        onSubmit={() => {
          refresh();
          setIsAssignModalOpen(false);
        }}
      />

      <MoverLoteDePastoModal
        isOpen={!!lotToMove}
        onClose={() => setLotToMove(null)}
        onDone={() => refresh()}
        lote={lotToMove}
        tenantId={activeTenantId}
      />

      <LoteDetalhesModal
        isOpen={isLoteDetailsOpen}
        onClose={() => setIsLoteDetailsOpen(false)}
        lote={lotToView}
        tenantId={activeTenantId}
        onVerAnimais={handleViewAnimals}
        onFinalizar={
          can('bovinocultura_lotes', 'write') && can('financeiro', 'read')
            ? handleFinalize
            : undefined
        }
        podeVerFinanceiro={can('financeiro', 'read')}
      />

      <AnimalListModal
        isOpen={isDetailsModalOpen}
        onClose={() => setIsDetailsModalOpen(false)}
        title={`Animais no Lote: ${lotToView?.nome}`}
        filterField="lote_id"
        filterValue={lotToView?.id}
      />
      <ProcessarLoteModal
        isOpen={isProcessModalOpen}
        onClose={() => setIsProcessModalOpen(false)}
        lote={lotToProcess}
        onSuccess={() => {
          setIsProcessModalOpen(false);
          atualizarCadastro(queryClient, 'lotes');
        }}
      />
      <style>{`
        @keyframes pulse-border {
          0% { box-shadow: 0 0 0 0 rgba(239, 68, 68, 0.4); }
          70% { box-shadow: 0 0 0 6px rgba(239, 68, 68, 0); }
          100% { box-shadow: 0 0 0 0 rgba(239, 68, 68, 0); }
        }
        .lot-cards-grid {
          display: grid;
          grid-template-columns: repeat(3, 1fr);
          gap: 24px;
          padding: 8px;
        }

        @media (max-width: 1400px) {
          .lot-cards-grid { grid-template-columns: repeat(2, 1fr); }
        }

        @media (max-width: 900px) {
          .lot-cards-grid { grid-template-columns: 1fr; }
        }

        .lot-card-premium {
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

        .lot-card-premium::before {
          content: '';
          position: absolute;
          left: 0;
          top: 0;
          bottom: 0;
          width: 6px;
          background: #94a3b8;
          transition: 0.3s;
        }

        .lot-card-premium.active::before {
          background: #10b981;
          box-shadow: 4px 0 15px rgba(16, 185, 129, 0.3);
        }

        .lot-card-premium.info-badge::before {
          background: #3b82f6;
          box-shadow: 4px 0 15px rgba(59, 130, 246, 0.3);
        }

        .lot-card-premium.warning-badge::before {
          background: #f59e0b;
          box-shadow: 4px 0 15px rgba(245, 158, 11, 0.3);
        }

        .lot-card-premium.danger-badge::before {
          background: #ef4444;
          box-shadow: 4px 0 15px rgba(239, 68, 68, 0.3);
        }

        .lot-card-premium:hover {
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
          min-width: 0; /* aviso longo não empurra o conteúdo para fora do cartão */
          flex: 1;
          padding: 12px 18px;
          display: flex;
          flex-direction: column;
          justify-content: space-between;
        }

        .lot-card-premium .card-header-info .title-row {
          display: flex;
          justify-content: flex-start;
          align-items: center;
          margin-bottom: 4px;
          gap: 8px;
          min-width: 0;
        }

        .lot-card-premium .card-header-info h3 {
          font-size: 16px;
          font-weight: 900;
          letter-spacing: -0.02em;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
          min-width: 0;
          flex: 0 1 auto;
        }

        .lot-card-premium .status-pill.mini {
          font-size: 9px;
          padding: 3px 8px;
          border-radius: 6px;
          flex-shrink: 0;
          white-space: nowrap;
        }

        .card-type-meta {
          font-size: 10px;
          font-weight: 800;
          color: #94a3b8;
          text-transform: uppercase;
          letter-spacing: 0.05em;
        }

        .card-occupation-section {
          margin: 4px 0;
        }

        .occ-header {
          display: flex;
          justify-content: space-between;
          font-size: 10px;
          font-weight: 800;
          margin-bottom: 2px;
          color: #64748b;
        }

        .occ-header .critical { color: #ef4444; }

        .occ-bar-container {
          height: 6px;
          background: hsl(var(--bg-main));
          border-radius: 3px;
          overflow: hidden;
          margin-bottom: 2px;
        }

        .occ-bar-fill {
          height: 100%;
          background: #3b82f6;
          border-radius: 3px;
          transition: 0.5s;
        }

        .occ-bar-fill.warning { background: #f59e0b; }
        .occ-bar-fill.critical { background: #ef4444; }

        .occ-footer {
          font-size: 10px;
          font-weight: 600;
          color: #94a3b8;
        }

        .card-perf-grid {
          display: grid;
          grid-template-columns: repeat(3, 1fr);
          gap: 6px;
          margin: 8px 0 4px;
          padding: 8px 10px;
          border-radius: 12px;
          background: hsl(var(--bg-main) / 0.5);
          border: 1px solid hsl(var(--border) / 0.6);
        }
        .card-perf-grid > div { display: flex; flex-direction: column; min-width: 0; }
        .perf-label { font-size: 9px; font-weight: 800; letter-spacing: 0.05em; text-transform: uppercase; color: #94a3b8; }
        .card-perf-grid strong { font-size: 14px; font-weight: 900; color: hsl(var(--text-main)); }
        .perf-sub { font-size: 10px; font-weight: 600; color: #94a3b8; }

        .card-alerts { display: flex; flex-wrap: wrap; gap: 4px; margin: 4px 0; }
        .lot-alert {
          display: inline-flex; align-items: center; gap: 4px;
          font-size: 10px; font-weight: 700; padding: 2px 8px; border-radius: 6px;
          max-width: 100%;
        }
        .lot-alert svg { flex-shrink: 0; }
        .lot-alert.danger { background: rgba(239,68,68,0.12); color: #ef4444; }
        .lot-alert.warning { background: rgba(245,158,11,0.14); color: #d97706; }
        .lot-alert.info { background: rgba(100,116,139,0.12); color: #64748b; }
        .lot-alert.more { background: transparent; color: #94a3b8; }

        .card-footer-meta {
          display: flex;
          justify-content: space-between;
          align-items: center;
          margin-top: auto;
        }

        .meta-item {
          display: flex;
          align-items: center;
          gap: 6px;
          font-size: 11px;
          font-weight: 600;
          color: #64748b;
        }

        .card-farm-meta {
          color: #10b981;
          font-weight: 800;
        }

        .card-bottom-actions {
          display: flex;
          flex-wrap: wrap;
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
          color: #64748b;
          display: flex;
          align-items: center;
          justify-content: center;
          cursor: pointer;
          transition: 0.2s;
        }

        .action-icon-btn:hover {
          background: hsl(var(--brand));
          color: white;
          border-color: hsl(var(--brand));
        }

        .action-icon-btn.delete:hover { background: #ef4444; border-color: #ef4444; }

        .add-lot-card-premium {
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

        .add-lot-card-premium:hover {
          border-color: #10b981;
          color: #10b981;
          background: rgba(16, 185, 129, 0.02);
        }

        .add-lot-card-premium span { font-size: 11px; font-weight: 900; letter-spacing: 0.05em; }

        [data-theme='dark'] .lot-card-premium,
        [data-theme='dark'] .add-lot-card-premium {
          background: hsl(var(--bg-main)) !important;
          border-color: hsl(var(--border)) !important;
          color: hsl(var(--text-main)) !important;
        }

        [data-theme='dark'] .card-left-section {
          background: hsl(var(--bg-card) / 0.3) !important;
          border-color: hsl(var(--border)) !important;
        }

        [data-theme='dark'] .card-avatar,
        [data-theme='dark'] .action-icon-btn {
          background: hsl(var(--bg-card)) !important;
          border-color: hsl(var(--border)) !important;
          color: hsl(var(--text-main)) !important;
        }

        [data-theme='dark'] .action-icon-btn:hover {
          background: hsl(var(--brand)) !important;
          color: white !important;
        }

        [data-theme='dark'] .action-icon-btn.delete:hover {
          background: #ef4444 !important;
        }
      `}</style>
    </div>
  );
};

export default LotManagement;
