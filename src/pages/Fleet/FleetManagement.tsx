import { decimal, quantia } from '../../utils/format';
import { useState, useEffect, useMemo } from 'react';
import { hojeBrasilia } from '../../utils/date';
import { fetchAllRows } from '../../utils/supabasePaging';
import { confirmar } from '../../lib/dialogos';
import { usePersistentState } from '../../hooks/usePersistentState';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';

// Data sem hora ("2026-12-07") é dia local: lida como UTC ela aparece um dia antes no Brasil.
const tempoLocal = (v: any): number =>
  new Date(typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v) ? `${v}T12:00:00` : v).getTime();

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
    .sort((a, b) => tempoLocal(a[dateField]) - tempoLocal(b[dateField]));
  if (sorted.length === 0) {
    return [];
  }
  const first = tempoLocal(sorted[0][dateField]);
  let last = tempoLocal(sorted[sorted.length - 1][dateField]);
  // Ensure at least 7 days spread if all records are on the same day to avoid duplicate labels
  if (last - first < 86400000 * 7) {
    last = first + 86400000 * 7;
  }
  const totalMs = Math.max(last - first, 1);
  const bucketMs = totalMs / buckets;
  return Array.from({ length: buckets }, (_, i) => {
    const bStart = first + i * bucketMs;
    const bEnd = bStart + bucketMs;
    const inBucket = sorted.filter((r) => {
      const t = tempoLocal(r[dateField]);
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

function formatPlural(count: number, singular: string, plural: string) {
  return count === 1 ? `1 ${singular}` : `${count} ${plural}`;
}

import { useSearchParams } from 'react-router-dom';
import { UsageLog } from './components/UsageLog';
import { Freights } from './components/Freights';
import { Operators } from './components/Operators';
import { Documents } from './components/Documents';
import { Tires } from './components/Tires';
import { PumpClosing } from './components/PumpClosing';
import { DieselReceiptPanel } from './components/DieselReceiptPanel';
import { PlannedOperations } from './components/PlannedOperations';
import { TelemetryImport } from './components/TelemetryImport';
import { Checklist } from './components/Checklist';
import { usePermissions } from '../../hooks/usePermissions';
import {
  Truck,
  Tractor,
  Car,
  Settings,
  Plus,
  Search,
  Filter,
  AlertCircle,
  Activity,
  Trash2,
  PackageX,
  Undo2,
  Edit3,
  History,
  FileText,
  Gauge,
  LayoutGrid,
  List as ListIcon,
  DollarSign,
  Zap,
  Clock,
  Wrench as Tool,
  CheckCircle,
  KanbanSquare,
} from 'lucide-react';
import { motion } from 'framer-motion';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { buscarTodasAsLinhas } from './utils/buscarTodas';
import { supabase } from '../../lib/supabase';
import { MachineForm } from '../../components/Forms/MachineForm';
import { HistoryModal } from '../../components/Modals/HistoryModal';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { FleetFilterModal } from './components/FleetFilterModal';
import toast from 'react-hot-toast';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useServerPagination } from '../../hooks/useServerPagination';
import { useConfirm } from '../../contexts/ConfirmContext';
import { hasDraftForKey } from '../../hooks/useFormDraft';
import { dicaCustoMaquina, textoCustoMaquina } from './utils/custoMaquina';
import { MaintenanceBoard } from './components/MaintenanceBoard';
import { BaixaMaquinaModal } from './components/BaixaMaquinaModal';
import {
  MEDIDOR_HORAS,
  MEDIDOR_KM,
  formatarMedidor,
  infoStatusMaquina,
  intervaloRevisaoPadrao,
  camposEdicaoMaquina,
  medidorAtual,
  proximaRevisao,
  statusOS,
  unidadeMedidor,
} from '../../utils/manutencaoFrota';

export const FleetManagement: React.FC = () => {
  const { page, pageSize, totalCount, setTotalCount, setPage, getRange } = useServerPagination(20);
  const { confirm } = useConfirm();
  const {
    activeFarm,
    isGlobalMode,
    activeFarmId,
    activeTenantId,
    applyFarmFilter,
    canCreate,
    insertPayload,
  } = useFarmFilter();
  // a barreira real é o servidor; aqui só se esconde o que o perfil não pode fazer
  const { can } = usePermissions();
  const podeEscrever = can('frota', 'write');
  const podeExcluir = can('frota', 'delete');
  // FRO-04: baixa de máquina
  const [maquinaBaixa, setMaquinaBaixa] = useState<{ id: string; nome: string } | null>(null);
  const [searchParams, setSearchParams] = useSearchParams();
  const abaParam = searchParams.get('aba');
  const ABAS = [
    'maquinas',
    'uso',
    'fretes',
    'operadores',
    'documentos',
    'pneus',
    'bomba',
    'checklist',
  ] as const;
  type Aba = (typeof ABAS)[number];
  const aba: Aba = ABAS.find((x) => x === abaParam) ?? 'maquinas';
  const setAba = (a: Aba) =>
    setSearchParams(
      (prev) => {
        const n = new URLSearchParams(prev);
        if (a !== 'maquinas') {
          n.set('aba', a);
        } else {
          n.delete('aba');
        }
        return n;
      },
      { replace: true }
    );
  const [searchTerm, setSearchTerm] = useState('');
  const [activeCategory, setActiveCategory] = useState('All');
  const queryClient = useQueryClient();
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [formActionId, setFormActionId] = useState<number>(0);
  const [selectedMachine, setSelectedMachine] = useState<any>(null);
  const [isHistoryModalOpen, setIsHistoryModalOpen] = usePersistentState(
    'FleetManagement_isHistoryModalOpen',
    false
  );
  const [historyItems, setHistoryItems] = useState<any[]>([]);
  // o dossiê mostra os 10 mais recentes; "Ver todos" abre a lista inteira (FRO-23 item 7)
  const [historyVerTudo, setHistoryVerTudo] = useState(false);
  const LIMITE_DOSSIE = 10;
  const [historyLoading, setHistoryLoading] = useState(false);
  const [historyTitle, setHistoryTitle] = useState('');
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'FleetManagement_showAdvancedFilters',
    false
  );
  const [filterValues, setFilterValues] = useState({
    status: 'all',
    marcas: [] as string[],
    minYear: '',
    maxYear: '',
  });
  const [viewMode, setViewMode] = useState<'list' | 'grid' | 'kanban'>('grid');

  // filtro novo começa da primeira página (a página 3 de antes pode nem existir)
  useEffect(() => {
    queueMicrotask(() => setPage(1));
  }, [searchTerm, activeCategory, filterValues, activeFarmId, setPage]);

  // Auto-reabrir: restaura formulário se existe rascunho (usuário navegou sem cancelar)
  useEffect(() => {
    if (!activeTenantId || isModalOpen) {
      return;
    }
    if (hasDraftForKey(`machine_form_${activeTenantId}`)) {
      queueMicrotask(() => setIsModalOpen(true));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId]);

  /** Filtros da lista de máquinas (busca, classe, status, marca, ano); a exportação usa os mesmos. */
  const filtrarMaquinas = (consulta: any) => {
    let machQuery = applyFarmFilter(consulta);

    // vírgula e parênteses quebram o filtro "or" do PostgREST
    const termoBusca = searchTerm.replace(/[,()]/g, ' ').trim();
    if (termoBusca) {
      machQuery = machQuery.or(
        `nome.ilike.%${termoBusca}%,placa.ilike.%${termoBusca}%,modelo.ilike.%${termoBusca}%`
      );
    }
    if (activeCategory !== 'All') {
      machQuery = machQuery.eq('classe', activeCategory);
    }
    if (filterValues.status !== 'all') {
      machQuery = machQuery.eq('status', filterValues.status);
    }
    if (filterValues.marcas && filterValues.marcas.length > 0) {
      machQuery = machQuery.in('marca', filterValues.marcas);
    }
    if (filterValues.minYear) {
      machQuery = machQuery.gte('ano', parseInt(filterValues.minYear));
    }
    if (filterValues.maxYear) {
      machQuery = machQuery.lte('ano', parseInt(filterValues.maxYear));
    }
    return machQuery;
  };

  const { data: machinesData, isLoading: loadingMachines } = useQuery({
    queryKey: [
      'machines',
      activeFarmId,
      activeTenantId,
      isGlobalMode,
      page,
      pageSize,
      searchTerm,
      activeCategory,
      filterValues,
    ],
    queryFn: async () => {
      const { from, to } = getRange();
      const machQuery = filtrarMaquinas(
        supabase.from('maquinas').select('*', { count: 'exact' }).eq('tenant_id', activeTenantId)
      );

      const { data, error, count } = await machQuery
        .range(from, to)
        .order('created_at', { ascending: false })
        .order('id');
      if (error) {
        throw error;
      }
      setTotalCount(count || 0);

      const finalData: any[] = data || [];
      return finalData.map((m: any) => ({
        ...m,
        categoria: m.tipo || '',
        status: m.status || 'active',
      }));
    },
    enabled: isGlobalMode ? !!activeTenantId : !!activeFarmId,
  });

  const machines = machinesData || [];

  // Indicadores sobre a frota inteira: a lista acima é só a página visível.
  const { data: frotaToda = [] } = useQuery({
    queryKey: ['machines', activeFarmId, activeTenantId, isGlobalMode, 'indicadores'],
    queryFn: () =>
      fetchAllRows<any>((de, ate) =>
        applyFarmFilter(
          supabase
            .from('maquinas')
            .select('id, status')
            .eq('tenant_id', activeTenantId)
            .order('id')
            .range(de, ate)
        )
      ),
    enabled: isGlobalMode ? !!activeTenantId : !!activeFarmId,
  });

  // Custo por hora/km de cada máquina (do período medido pelos abastecimentos; visão no servidor)
  const { data: custosData = [] } = useQuery({
    queryKey: ['machine_costs', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      let q = supabase.from('vw_frota_custo_maquina').select('*').eq('tenant_id', activeTenantId);
      q = applyFarmFilter(q);
      const { data, error } = await q;
      if (error) {
        throw error;
      }
      return data || [];
    },
    enabled: isGlobalMode ? !!activeTenantId : !!activeFarmId,
  });
  const custoPorMaquina = useMemo(
    () => new Map<string, any>(custosData.map((c: any) => [c.maquina_id, c])),
    [custosData]
  );
  const textoCusto = (m: any) => textoCustoMaquina(custoPorMaquina.get(m.id), unidadeMedidor(m));
  const dicaCusto = (m: any) => dicaCustoMaquina(custoPorMaquina.get(m.id), unidadeMedidor(m));

  const { data: fuelData = [], isLoading: loadingFuel } = useQuery({
    queryKey: ['fuelStats', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: () => {
      const desde = `${Number(hojeBrasilia().slice(0, 4)) - 1}${hojeBrasilia().slice(4)}`;
      return fetchAllRows<any>((de, ate) =>
        applyFarmFilter(
          supabase
            .from('abastecimentos')
            .select('litros, maquina_id, created_at')
            .eq('tenant_id', activeTenantId)
            .gte('data', desde)
            .order('id')
            .range(de, ate)
        )
      );
    },
    enabled: isGlobalMode ? !!activeTenantId : !!activeFarmId,
  });

  const loading = loadingMachines || loadingFuel;

  const stats = useMemo(() => {
    if (frotaToda.length === 0) {
      return [
        {
          label: 'Frota Cadastrada',
          value: '---',
          icon: Truck,
          color: 'hsl(var(--brand))',
          progress: 0,
          trend: 'none' as const,
          change: 'Sem máquinas',
          periodLabel: 'Frota Geral',
          sparkline: [],
        },
        {
          label: 'Paradas',
          value: 0,
          icon: Tool,
          color: '#ef4444',
          progress: 0,
          trend: 'none' as const,
          change: 'Frota operacional',
          periodLabel: 'Parada Técnica',
          sparkline: [],
        },
        {
          label: 'Consumo Total (L)',
          value: '---',
          icon: Activity,
          color: '#f59e0b',
          progress: 0,
          trend: 'none' as const,
          change: 'Sem abastecimentos',
          periodLabel: 'Total Abastecido',
          sparkline: [],
        },
        {
          label: 'Disponibilidade',
          value: '---',
          icon: AlertCircle,
          color: '#10b981',
          progress: 0,
          trend: 'none' as const,
          change: 'Sem dados',
          periodLabel: 'Situação atual',
          sparkline: [],
        },
      ];
    }
    const total = frotaToda.length;
    // parada = em manutenção, quebrada ou em reforma; máquina baixada não entra na conta
    const baixadas = frotaToda.filter((m: any) => m.status === 'inactive').length;
    const emManutencao = frotaToda.filter((m: any) =>
      ['maintenance', 'broken', 'reforming'].includes(m.status)
    ).length;
    const frotaUtil = total - baixadas;
    const emOperacao = frotaUtil - emManutencao;
    const disponibilidade = frotaUtil > 0 ? (emOperacao / frotaUtil) * 100 : 0;

    const totalLitros = fuelData.reduce((acc: number, f: any) => acc + Number(f.litros || 0), 0);
    const machinesWithFuel = new Set(fuelData.map((f: any) => f.maquina_id)).size;
    const avgConsumo = machinesWithFuel > 0 ? totalLitros / machinesWithFuel : 0;

    return [
      {
        label: 'Frota Cadastrada',
        value: frotaUtil,
        icon: Truck,
        color: total > 0 ? 'hsl(var(--brand))' : '#94a3b8',
        progress: 100,
        trend: 'none' as const,
        change: `${emOperacao} em operação${
          baixadas > 0 ? ` · ${formatPlural(baixadas, 'baixada', 'baixadas')}` : ''
        }`,
        periodLabel: 'Frota Geral',
        sparkline: [],
      },
      {
        label: 'Paradas',
        value: emManutencao,
        icon: Tool,
        color: emManutencao > 0 ? '#ef4444' : '#10b981',
        progress: total > 0 ? (emManutencao / total) * 100 : 0,
        trend: 'none' as const,
        change:
          emManutencao > 0 ? formatPlural(emManutencao, 'parada', 'paradas') : 'Nenhum parado',
        periodLabel: 'Parada Técnica',
        sparkline: [],
      },
      {
        label: 'Consumo Total (L)',
        value: totalLitros > 0 ? `${totalLitros.toLocaleString('pt-BR')} L` : '0 L',
        icon: Activity,
        color: totalLitros > 0 ? '#f59e0b' : '#94a3b8',
        progress: totalLitros > 0 ? Math.min(100, (totalLitros / 1000) * 10) : 0,
        trend: totalLitros > 0 ? ('up' as const) : ('none' as const),
        change: avgConsumo > 0 ? `Média: ${avgConsumo.toFixed(0)}L/máq.` : 'Sem dados no período',
        periodLabel: 'Últimos 12 meses',
        sparkline: fuelData.length > 0 ? buildSparkline(fuelData, 'created_at', 'litros') : [],
      },
      {
        label: 'Disponibilidade',
        value: frotaUtil > 0 ? `${decimal(disponibilidade, 1)}%` : '---',
        icon: CheckCircle,
        color: frotaUtil > 0 ? '#10b981' : '#94a3b8',
        progress: disponibilidade,
        trend:
          frotaUtil === 0
            ? ('none' as const)
            : disponibilidade >= 80
              ? ('up' as const)
              : ('down' as const),
        change: frotaUtil > 0 ? 'Aptas a trabalhar agora' : 'Nenhuma máquina ativa',
        periodLabel: 'Situação atual',
        sparkline: [],
      },
    ];
  }, [frotaToda, fuelData]);

  const handleOpenCreate = () => {
    setSelectedMachine(null);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  const atualizarMaquinas = () =>
    queryClient.invalidateQueries({
      queryKey: ['machines', activeFarmId, activeTenantId, isGlobalMode],
    });

  const desfazerBaixa = async (machine: any) => {
    if (
      !(await confirmar(
        `Desfazer a baixa de "${machine.nome}"? O título a receber da venda será cancelado.`
      ))
    ) {
      return;
    }
    const { error } = await supabase.rpc('frota_desfazer_baixa', { p_id: machine.id });
    if (error) {
      toast.error(error.message);
      return;
    }
    toast.success('Baixa desfeita.');
    atualizarMaquinas();
  };

  const handleOpenEdit = (machine: any) => {
    setSelectedMachine(machine);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  const saveMutation = useMutation({
    mutationFn: async (formData: any) => {
      // A unidade escolhida no formulário (horas x km) é o tipo de medidor da máquina.
      // Antes vinha do NOME da categoria: colheitadeira e pá carregadeira viravam "km".
      const emKm = formData.unidade_medida === 'km';
      const tipoMedidor = emKm ? MEDIDOR_KM : MEDIDOR_HORAS;
      const payload: Record<string, unknown> = {
        ...camposEdicaoMaquina(formData),
        // na edição, intervalo em branco fica como estava
        ...(selectedMachine
          ? {}
          : {
              intervalo_revisao:
                parseInt(formData.intervalo_revisao) || intervaloRevisaoPadrao(tipoMedidor),
            }),
        // centro de custo = fazenda dona do ativo, escolhida no formulário
        fazenda_id: formData.unidade_id || insertPayload.fazenda_id,
      };

      // Edição não regrava o medidor nem troca a unidade: o horímetro/hodômetro avança pelos
      // abastecimentos e ordens de serviço, e regravar o valor aberto na tela o faria voltar.
      if (!selectedMachine) {
        payload.tenant_id = insertPayload.tenant_id;
        payload.tipo_medidor = tipoMedidor;
        payload.horimetro_atual = emKm ? 0 : parseFloat(formData.horimetro_inicial) || 0;
        payload.quilometragem_atual = emKm ? parseFloat(formData.quilometragem_inicial) || 0 : 0;
        // a contagem para a primeira revisão parte da leitura com que a máquina entrou na frota
        payload.ultimo_medidor_revisao = emKm
          ? payload.quilometragem_atual
          : payload.horimetro_atual;
      }

      if (selectedMachine) {
        const { error } = await supabase
          .from('maquinas')
          .update(payload)
          .eq('id', selectedMachine.id)
          .eq('tenant_id', activeTenantId);
        if (error) {
          throw error;
        }
      } else {
        const { error } = await supabase.from('maquinas').insert([payload]);
        if (error) {
          throw error;
        }
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({
        queryKey: ['machines', activeFarmId, activeTenantId, isGlobalMode],
      });
      setIsModalOpen(false);
      toast.success(
        selectedMachine ? 'Ativo atualizado com sucesso!' : 'Ativo cadastrado com sucesso!'
      );
    },
    onError: (err: any) => {
      const msg = String(err?.message || '');
      if (err?.code === '23505' && msg.includes('ux_maquinas_placa')) {
        toast.error('Já existe uma máquina ativa com esta placa. Confira o cadastro.');
      } else if (err?.code === '23505' && msg.includes('ux_maquinas_patrimonio')) {
        toast.error('Já existe uma máquina ativa com este patrimônio. Confira o cadastro.');
      } else {
        toast.error(`Erro ao salvar máquina: ${msg}`);
      }
    },
  });

  const handleSubmit = async (formData: any) => {
    if (!formData.unidade_id && !canCreate && !selectedMachine) {
      toast.error(
        '⚠️ Selecione uma unidade específica para cadastrar um novo ativo. Em “Todas as fazendas”, a fazenda proprietária deve ser definida.'
      );
      return;
    }
    saveMutation.mutate(formData);
  };

  const deleteMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('maquinas')
        .delete()
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({
        queryKey: ['machines', activeFarmId, activeTenantId, isGlobalMode],
      });
      toast.success('Ativo excluído com sucesso!');
    },
    onError: (err: any) => {
      toast.error(`Erro ao excluir ativo: ${err.message}`);
    },
  });

  const handleDelete = async (id: string) => {
    const isConfirmed = await confirm({
      title: 'Atenção',
      description:
        'Só é possível excluir máquina sem nenhum registro. Máquinas com histórico não podem ser excluídas: dê baixa (Inativa). A exclusão não pode ser desfeita.',
      confirmText: 'Confirmar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }
    deleteMutation.mutate(id);
  };

  const handleExport = async (format: 'csv' | 'excel' | 'pdf') => {
    // exporta todas as máquinas do filtro (não só a página de 20) — FRO-19
    let todas: any[];
    try {
      const r = await buscarTodasAsLinhas<any>((de, ate) =>
        filtrarMaquinas(supabase.from('maquinas').select('*').eq('tenant_id', activeTenantId))
          .order('created_at', { ascending: false })
          .order('id')
          .range(de, ate)
      );
      todas = r.linhas;
      if (r.truncado) {
        toast('Exportação limitada às primeiras 50.000 máquinas.');
      }
    } catch (err: any) {
      toast.error(err?.message || 'Não foi possível buscar as máquinas para exportar.');
      return;
    }
    if (todas.length === 0) {
      toast.error('Nenhuma máquina para exportar com este filtro.');
      return;
    }

    const exportData = todas.map((item) => ({
      Nome: item.nome,
      Categoria: item.tipo || '-',
      Marca: item.marca || '-',
      Modelo: item.modelo || '-',
      Ano: item.ano || '-',
      Placa: item.placa || '-',
      Uso_Atual: formatarMedidor(medidorAtual(item), unidadeMedidor(item)),
      Status: infoStatusMaquina(item.status).rotulo,
      Combustivel: item.combustivel || '-',
    }));

    if (format === 'csv') {
      exportToCSV(exportData, 'frota_veiculos');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'frota_veiculos');
    } else if (format === 'pdf') {
      exportToPDF(exportData, 'frota_veiculos', 'Relatório de Frota e Maquinários');
    }
  };

  const handleViewHistory = async (machine: any) => {
    setHistoryTitle(`Histórico: ${machine.nome}`);
    setHistoryVerTudo(false);
    setIsHistoryModalOpen(true);
    setHistoryLoading(true);
    try {
      // Buscar histórico real de manutenções e abastecimentos do banco
      const [maintResult, fuelResult] = await Promise.all([
        supabase
          .from('manutencao_frota')
          .select('*', { count: 'exact' })
          .eq('tenant_id', activeTenantId)
          .eq('maquina_id', machine.id)
          .order('data_inicio', { ascending: false }),
        supabase
          .from('abastecimentos')
          .select('*', { count: 'exact' })
          .eq('tenant_id', activeTenantId)
          .eq('maquina_id', machine.id)
          .order('data', { ascending: false }),
      ]);

      const maintItems = (maintResult.data || []).map((m: any) => ({
        id: m.id,
        date: m.data_inicio,
        title: `Manutenção: ${m.tipo || 'Geral'}`,
        subtitle: m.descricao || 'Sem descrição',
        value:
          m.custo > 0
            ? Number(m.custo).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })
            : 'Sem custo',
        status: statusOS(m.status) === 'completed' ? 'success' : 'warning',
      }));

      const fuelItems = (fuelResult.data || []).map((f: any) => ({
        id: f.id,
        date: f.data,
        title: `Abastecimento: ${quantia(f.litros)}L`,
        subtitle: f.tipo_combustivel || 'Diesel',
        value:
          f.valor_total > 0
            ? Number(f.valor_total).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })
            : '---',
        status: 'info',
      }));

      const combined = [...maintItems, ...fuelItems].sort(
        (a, b) => new Date(b.date).getTime() - new Date(a.date).getTime()
      );

      setHistoryItems(
        combined.length > 0
          ? combined
          : [
              {
                id: '0',
                date: new Date().toISOString(),
                title: 'Sem registros',
                subtitle: 'Nenhuma manutenção ou abastecimento encontrado para este ativo.',
                value: '---',
                status: 'info',
              },
            ]
      );
    } catch (err) {
      console.error('[FleetManagement] Erro ao buscar histórico:', err);
      setHistoryItems([]);
    } finally {
      setHistoryLoading(false);
    }
  };

  const columns = [
    {
      header: 'Ativo / Identificação',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span className="main-text" style={{ fontWeight: 800, color: 'hsl(var(--text-main))' }}>
            {item.nome}
          </span>
          <span
            className="sub-meta"
            style={{ color: '#64748b', fontSize: '10px', fontWeight: 600 }}
          >
            {item.placa || item.modelo || 'Sem placa'}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Categoria & Combustível',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            flexDirection: 'column',
            gap: '2px',
            alignItems: 'center',
            justifyContent: 'center',
          }}
        >
          <span style={{ fontSize: '12px', fontWeight: 600, color: 'hsl(var(--text-main))' }}>
            {item.categoria || 'Geral'}
          </span>
          <span
            className="sub-meta"
            style={{
              color: '#94a3b8',
              fontSize: '9px',
              fontWeight: 700,
            }}
          >
            {item.combustivel || 'Sem combustível informado'}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Uso Atual',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            gap: '4px',
            fontSize: '12px',
            fontWeight: 700,
            color: 'hsl(var(--text-main))',
          }}
        >
          <Gauge size={14} color="#6366f1" />
          <span>{formatarMedidor(medidorAtual(item), unidadeMedidor(item))}</span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Custo por hora/km',
      accessor: (item: any) => (
        <span style={{ fontSize: '12px', fontWeight: 700 }} title={dicaCusto(item)}>
          {textoCusto(item)}
        </span>
      ),
      align: 'center' as const,
    },
    {
      header: 'Meta de Consumo',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            gap: '4px',
            fontSize: '12px',
            fontWeight: 700,
            color: 'hsl(var(--text-muted))',
          }}
        >
          <span>
            {item.consumo_estimado
              ? `${quantia(item.consumo_estimado)} ${unidadeMedidor(item) === 'km' ? 'km/L' : 'L/h'}`
              : 'Meta não informada'}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Próxima Revisão',
      accessor: (item: any) => {
        const rev = proximaRevisao(item);
        const progressPercent = rev.progresso;
        const isCritical = progressPercent > 90;

        return (
          <div
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: '4px',
              minWidth: '130px',
              margin: '0 auto',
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
              <span>
                {rev.atrasada
                  ? `Atrasada ${formatarMedidor(rev.atraso, rev.unidade)}`
                  : `Faltam ${formatarMedidor(rev.restante, rev.unidade)}`}
              </span>
              <span
                style={{
                  color: isCritical ? '#f43f5e' : progressPercent > 70 ? '#f59e0b' : '#10b981',
                }}
              >
                {progressPercent.toFixed(0)}%
              </span>
            </div>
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
                    : progressPercent > 70
                      ? '#f59e0b'
                      : '#10b981',
                  width: `${progressPercent}%`,
                }}
              />
            </div>
          </div>
        );
      },
      align: 'center' as const,
    },
    {
      header: 'Status Operacional',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span className={`status-pill ${infoStatusMaquina(item.status).classe}`}>
            {infoStatusMaquina(item.status).rotulo}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
  ];

  const categories: [string, string][] = [
    ['All', 'Todas as classes'],
    ['TRATOR', 'Trator'],
    ['COLHEDORA', 'Colhedora'],
    ['MAQUINA_PESADA', 'Máquina pesada'],
    ['IMPLEMENTO', 'Implemento'],
    ['CAMINHAO', 'Caminhão'],
    ['UTILITARIO', 'Utilitário / picape'],
    ['MOTO', 'Moto'],
    ['OUTRO', 'Outras'],
  ];

  return (
    <div className="fleet-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Máquina & Frota', href: '/frota/dashboard' },
              { label: 'Máquinas & Equipamentos' },
            ]}
          />
          <h1 className="page-title">Máquinas & Equipamentos</h1>
          <p className="page-subtitle">
            Cadastro da frota, situação de cada máquina e contagem para a próxima revisão.
          </p>
        </div>
        <div className="page-actions">
          {podeEscrever && (
            <button className="primary-btn" onClick={handleOpenCreate}>
              <Plus size={18} />
              Novo ativo
            </button>
          )}
        </div>
      </header>

      <div className="tauze-tab-group" style={{ marginBottom: '16px' }}>
        <button
          className={`tauze-tab-item ${aba === 'maquinas' ? 'active' : ''}`}
          onClick={() => setAba('maquinas')}
        >
          Máquinas
        </button>
        <button
          className={`tauze-tab-item ${aba === 'uso' ? 'active' : ''}`}
          onClick={() => setAba('uso')}
        >
          Apontamento de uso
        </button>
        {can('frota_fretes', 'read') && (
          <button
            className={`tauze-tab-item ${aba === 'fretes' ? 'active' : ''}`}
            onClick={() => setAba('fretes')}
          >
            Fretes
          </button>
        )}
        <button
          className={`tauze-tab-item ${aba === 'operadores' ? 'active' : ''}`}
          onClick={() => setAba('operadores')}
        >
          Operadores
        </button>
        <button
          className={`tauze-tab-item ${aba === 'documentos' ? 'active' : ''}`}
          onClick={() => setAba('documentos')}
        >
          Documentos
        </button>
        <button
          className={`tauze-tab-item ${aba === 'pneus' ? 'active' : ''}`}
          onClick={() => setAba('pneus')}
        >
          Pneus
        </button>
        {can('frota_bomba', 'read') && (
          <button
            className={`tauze-tab-item ${aba === 'bomba' ? 'active' : ''}`}
            onClick={() => setAba('bomba')}
          >
            Bomba interna
          </button>
        )}
        <button
          className={`tauze-tab-item ${aba === 'checklist' ? 'active' : ''}`}
          onClick={() => setAba('checklist')}
        >
          Checklist
        </button>
      </div>

      {aba === 'uso' && (
        <>
          <UsageLog />
          <PlannedOperations />
          <TelemetryImport />
        </>
      )}
      {aba === 'fretes' && can('frota_fretes', 'read') && <Freights />}
      {aba === 'operadores' && <Operators />}
      {aba === 'documentos' && <Documents />}
      {aba === 'pneus' && <Tires />}
      {aba === 'bomba' && can('frota_bomba', 'read') && (
        <>
          <PumpClosing />
          <DieselReceiptPanel />
        </>
      )}
      {aba === 'checklist' && <Checklist />}

      <div style={{ display: aba !== 'maquinas' ? 'none' : undefined }}>
        <div className="next-gen-kpi-grid">
          {loading
            ? Array(4)
                .fill(0)
                .map((_, i) => <KPISkeleton key={i} />)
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
                  sparkline={stat.sparkline}
                  trend={stat.trend === 'up' || stat.trend === 'down' ? stat.trend : undefined}
                />
              ))}
        </div>

        <div className="tauze-controls-row">
          <div className="tauze-search-wrapper" style={{ flex: 1 }}>
            <Search size={18} className="s-icon" />
            <input
              type="text"
              className="tauze-search-input"
              style={{ width: '100%' }}
              placeholder="Pesquisar por nome, placa ou modelo..."
              value={searchTerm}
              onChange={(e) => setSearchTerm(e.target.value)}
            />
          </div>

          <select
            className="tauze-search-input"
            style={{
              width: '200px',
              cursor: 'pointer',
              height: '40px',
              borderRadius: '8px',
              border: '1px solid hsl(var(--border))',
              background: 'hsl(var(--bg-main))',
              color: 'hsl(var(--text-main))',
              padding: '0 12px',
            }}
            value={activeCategory}
            onChange={(e) => setActiveCategory(e.target.value)}
          >
            {categories.map(([valor, rotulo]) => (
              <option key={valor} value={valor}>
                {rotulo}
              </option>
            ))}
          </select>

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
            <button
              className={`view-btn ${viewMode === 'kanban' ? 'active' : ''}`}
              onClick={() => setViewMode('kanban')}
              title="Kanban de Manutenção"
            >
              <KanbanSquare size={18} />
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
                  const menu = document.getElementById('export-menu-fleet');
                  if (menu) {
                    menu.classList.toggle('active');
                  }
                }}
              >
                <FileText size={20} />
              </button>
              <div id="export-menu-fleet" className="export-menu">
                <button
                  onClick={() => {
                    handleExport('csv');
                    document.getElementById('export-menu-fleet')?.classList.remove('active');
                  }}
                >
                  Excel (.CSV)
                </button>
                <button
                  onClick={() => {
                    handleExport('excel');
                    document.getElementById('export-menu-fleet')?.classList.remove('active');
                  }}
                >
                  Excel (.xlsx)
                </button>
                <button
                  onClick={() => {
                    handleExport('pdf');
                    document.getElementById('export-menu-fleet')?.classList.remove('active');
                  }}
                >
                  PDF
                </button>
              </div>
            </div>
          </div>
        </div>

        <FleetFilterModal
          isOpen={showAdvancedFilters}
          onClose={() => setShowAdvancedFilters(false)}
          filters={filterValues}
          setFilters={setFilterValues}
        />

        <div className="management-content">
          {viewMode === 'kanban' ? (
            <MaintenanceBoard podeEscrever={can('frota_manutencao', 'write')} />
          ) : viewMode === 'list' ? (
            <ModernTable
              emptyState={
                <EmptyState
                  title="Nenhum ativo cadastrado"
                  description="A frota desta unidade ainda não possui ativos registrados. Cadastre o primeiro maquinário para iniciar o controle da frota."
                  actionLabel={podeEscrever ? 'Novo Ativo' : undefined}
                  onAction={podeEscrever ? handleOpenCreate : undefined}
                  icon={Truck}
                />
              }
              data={machines}
              columns={columns}
              loading={loading}
              hideHeader={true}
              totalCount={totalCount}
              currentPage={page}
              onPageChange={setPage}
              itemsPerPage={pageSize}
              searchPlaceholder="Filtrar base de ativos..."
              actions={(item) => (
                <div className="modern-actions">
                  <button
                    className="action-dot info"
                    onClick={() => handleViewHistory(item)}
                    title="Logs"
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
                  {podeEscrever &&
                    (item.data_baixa ? (
                      <button
                        className="action-dot info"
                        onClick={() => desfazerBaixa(item)}
                        title="Desfazer baixa"
                      >
                        <Undo2 size={18} />
                      </button>
                    ) : (
                      <button
                        className="action-dot edit"
                        onClick={() => setMaquinaBaixa({ id: item.id, nome: item.nome })}
                        title="Dar baixa (venda, sucata, perda)"
                      >
                        <PackageX size={18} />
                      </button>
                    ))}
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
          ) : (
            <>
              <div className="user-cards-grid">
                {(() => {
                  const filteredMachines = machines;

                  if (filteredMachines.length === 0) {
                    return (
                      <div
                        className="user-card-premium"
                        style={{
                          display: 'flex',
                          flexDirection: 'column',
                          alignItems: 'center',
                          justifyContent: 'center',
                          textAlign: 'center',
                          padding: '20px',
                          background: 'hsl(var(--bg-card))',
                          border: '1px solid hsl(var(--border))',
                          borderRadius: '24px',
                          gap: '6px',
                          minHeight: '180px',
                          height: '100%',
                          boxShadow: 'none',
                        }}
                      >
                        <div
                          style={{
                            width: '40px',
                            height: '40px',
                            background: 'rgba(16, 185, 129, 0.1)',
                            color: '#10b981',
                            borderRadius: '12px',
                            display: 'flex',
                            alignItems: 'center',
                            justifyContent: 'center',
                          }}
                        >
                          <Truck size={22} />
                        </div>
                        <h3
                          style={{
                            fontSize: '14px',
                            fontWeight: 800,
                            color: 'hsl(var(--text-main))',
                            margin: 0,
                          }}
                        >
                          Nenhum ativo encontrado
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
                          Não há maquinários que correspondam aos filtros atuais.
                        </p>
                        {podeEscrever && (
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
                            <span>Novo ativo</span>
                          </button>
                        )}
                      </div>
                    );
                  }

                  return filteredMachines.map((m) => (
                    <div
                      key={m.id}
                      className={`user-card-premium ${m.status === 'active' ? 'active' : m.status === 'maintenance' || m.status === 'reforming' ? 'warning-badge' : m.status === 'broken' ? 'danger-badge' : 'inactive-badge'}`}
                    >
                      <div className="card-left-section">
                        <div className="card-avatar">
                          {m.categoria === 'Trator' ? (
                            <Tractor size={32} />
                          ) : m.categoria === 'Caminhão' ? (
                            <Truck size={32} />
                          ) : m.categoria === 'Picape' ? (
                            <Car size={32} />
                          ) : m.categoria === 'Implemento' ? (
                            <Settings size={32} />
                          ) : (
                            <Truck size={32} />
                          )}
                        </div>
                        <div className="card-bottom-actions">
                          <button
                            className="action-icon-btn info"
                            onClick={() => handleViewHistory(m)}
                            title="Dossiê"
                          >
                            <History size={14} />
                          </button>
                          {podeEscrever && (
                            <button
                              className="action-icon-btn edit"
                              onClick={() => handleOpenEdit(m)}
                              title="Editar"
                            >
                              <Edit3 size={14} />
                            </button>
                          )}
                          {podeEscrever &&
                            (m.data_baixa ? (
                              <button
                                className="action-icon-btn info"
                                onClick={() => desfazerBaixa(m)}
                                title="Desfazer baixa"
                              >
                                <Undo2 size={14} />
                              </button>
                            ) : (
                              <button
                                className="action-icon-btn edit"
                                onClick={() => setMaquinaBaixa({ id: m.id, nome: m.nome })}
                                title="Dar baixa (venda, sucata, perda)"
                              >
                                <PackageX size={14} />
                              </button>
                            ))}
                          {podeExcluir && (
                            <button
                              className="action-icon-btn delete"
                              onClick={() => handleDelete(m.id)}
                              title="Excluir"
                            >
                              <Trash2 size={14} />
                            </button>
                          )}
                        </div>
                      </div>

                      <div className="card-main-content">
                        <div className="card-header-info">
                          <div
                            style={{
                              display: 'flex',
                              alignItems: 'center',
                              justifyContent: 'space-between',
                              gap: '8px',
                            }}
                          >
                            <h3 style={{ display: 'flex', alignItems: 'center', gap: '6px' }}>
                              <span
                                style={{
                                  width: '8px',
                                  height: '8px',
                                  borderRadius: '50%',
                                  backgroundColor: m.status === 'active' ? '#10b981' : '#94a3b8',
                                  boxShadow:
                                    m.status === 'active'
                                      ? '0 0 8px rgba(16, 185, 137, 0.6)'
                                      : 'none',
                                }}
                                title={infoStatusMaquina(m.status).rotulo}
                              />
                              {m.nome}
                            </h3>
                          </div>
                          <span className="card-role-badge">{m.categoria || 'Geral'}</span>
                        </div>

                        <div className="card-meta-grid">
                          <div
                            style={{
                              display: 'flex',
                              justifyContent: 'space-between',
                              gap: '8px',
                              width: '100%',
                            }}
                          >
                            <div className="meta-item">
                              <FileText size={14} className="meta-icon" />
                              <span>{m.placa || m.modelo || 'Sem placa'}</span>
                            </div>
                            <div className="meta-item">
                              <Gauge size={14} className="meta-icon" />
                              <span>{formatarMedidor(medidorAtual(m), unidadeMedidor(m))}</span>
                            </div>
                          </div>
                          <div className="meta-item">
                            <Zap size={14} className="meta-icon" style={{ color: '#8b5cf6' }} />
                            <span>
                              {m.potencia ? `${m.potencia}cv` : 'Potência N/D'} •{' '}
                              {m.peso_operacional
                                ? `${decimal(m.peso_operacional / 1000, 1)}t`
                                : 'N/D'}
                            </span>
                          </div>
                          <div className="meta-item" title={dicaCusto(m)}>
                            <DollarSign
                              size={14}
                              className="meta-icon"
                              style={{ color: '#059669' }}
                            />
                            <span>{textoCusto(m)}</span>
                          </div>
                          <div className="maintenance-countdown-tauze">
                            <div className="countdown-header">
                              <Clock size={12} />
                              <span>Próxima Revisão</span>
                            </div>
                            {(() => {
                              const rev = proximaRevisao(m);
                              const progress = rev.progresso;
                              return (
                                <div className="countdown-progress-wrapper">
                                  <div className="progress-bar-bg">
                                    <motion.div
                                      className="progress-bar-fill"
                                      initial={{ width: 0 }}
                                      animate={{ width: `${progress}%` }}
                                      style={{
                                        backgroundColor:
                                          progress > 85
                                            ? '#ef4444'
                                            : progress > 60
                                              ? '#f59e0b'
                                              : '#10b981',
                                      }}
                                    />
                                  </div>
                                  <span className="countdown-text">
                                    {rev.atrasada
                                      ? `Atrasada ${formatarMedidor(rev.atraso, rev.unidade)}`
                                      : `${formatarMedidor(rev.restante, rev.unidade)} restantes`}
                                  </span>
                                </div>
                              );
                            })()}
                          </div>
                        </div>
                      </div>
                    </div>
                  ));
                })()}
              </div>
              <ModernTable
                onlyPagination
                data={machines}
                columns={[]}
                totalCount={totalCount}
                currentPage={page}
                onPageChange={setPage}
                itemsPerPage={pageSize}
                loading={loading}
              />
            </>
          )}
        </div>
      </div>

      <style>{`
        .view-mode-toggle {
          display: flex;
          background: hsl(var(--bg-main));
          padding: 4px;
          border-radius: 12px;
          gap: 4px;
          margin: 0 16px;
          border: 1px solid hsl(var(--border));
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
          background: #0f172a;
          color: white;
          border-radius: 18px;
          display: flex;
          align-items: center;
          justify-content: center;
          font-size: 24px;
          font-weight: 900;
          margin-bottom: 8px;
          box-shadow: 0 10px 20px rgba(15, 23, 42, 0.2);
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
          color: #16a34a;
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
          background: #0f172a;
          color: white;
          transform: scale(1.1);
        }

        .action-icon-btn.delete:hover {
          background: #ef4444;
          border-color: #ef4444;
          color: white;
        }

        .maintenance-countdown-tauze {
          margin-top: 6px;
          padding: 6px 12px;
          background: hsl(var(--bg-main));
          border-radius: 10px;
          border: 1px solid hsl(var(--border));
        }

        .countdown-header {
          display: flex;
          align-items: center;
          gap: 6px;
          font-size: 9px;
          font-weight: 800;
          color: hsl(var(--text-muted));
          margin-bottom: 4px;
        }

        .countdown-progress-wrapper {
          display: flex;
          flex-direction: column;
          gap: 4px;
        }

        .progress-bar-bg {
          height: 6px;
          background: hsl(var(--border));
          border-radius: 3px;
          overflow: hidden;
        }

        .progress-bar-fill {
          height: 100%;
          border-radius: 3px;
        }

        .countdown-text {
          font-size: 11px;
          font-weight: 800;
          color: hsl(var(--text-main));
        }
      `}</style>

      {maquinaBaixa && (
        <BaixaMaquinaModal
          maquina={maquinaBaixa}
          onClose={() => setMaquinaBaixa(null)}
          onDone={() => {
            setMaquinaBaixa(null);
            atualizarMaquinas();
          }}
        />
      )}

      <MachineForm
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        actionId={formActionId}
        onSubmit={handleSubmit}
        initialData={selectedMachine}
      />

      <HistoryModal
        isOpen={isHistoryModalOpen}
        onClose={() => setIsHistoryModalOpen(false)}
        title={historyTitle}
        subtitle={
          historyVerTudo || historyItems.length <= LIMITE_DOSSIE
            ? historyItems.length === 1 && historyItems[0].id === '0'
              ? 'Manutenções e abastecimentos da máquina'
              : `${historyItems.length === 1 ? 'O único evento' : `Todos os ${historyItems.length} eventos`} da máquina: manutenções e abastecimentos`
            : `Os ${LIMITE_DOSSIE} mais recentes de ${historyItems.length} eventos da máquina`
        }
        items={historyVerTudo ? historyItems : historyItems.slice(0, LIMITE_DOSSIE)}
        loading={historyLoading}
        rodape={
          !historyVerTudo && historyItems.length > LIMITE_DOSSIE ? (
            <button
              type="button"
              className="secondary-btn"
              style={{ margin: '16px auto 0', display: 'block' }}
              onClick={() => setHistoryVerTudo(true)}
            >
              Ver todos os {historyItems.length} eventos
            </button>
          ) : null
        }
      />
    </div>
  );
};
