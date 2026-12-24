import { quantia } from '../../utils/format';
import React, { useState, useEffect } from 'react';
import { usePersistentState } from '../../hooks/usePersistentState';

import { useSearchParams } from 'react-router-dom';
import {
  Plus,
  Search,
  Layout,
  Boxes,
  Edit3,
  Trash2,
  AlertTriangle,
  LayoutGrid,
  List as ListIcon,
  Filter,
  FileText,
  Package,
  Scale,
  Activity,
  DollarSign,
  ShieldAlert,
  Thermometer,
  Zap,
  UserCheck,
  MapPin,
  Warehouse,
} from 'lucide-react';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { atualizarCadastro } from '../../lib/cadastrosAtualizados';
import { supabase } from '../../lib/supabase';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { SidePanel } from '../../components/Layout/SidePanel';
import { WarehouseFilterModal } from './components/WarehouseFilterModal';
import { WarehouseStockModal } from './components/WarehouseStockModal';
import { TemperaturasModal } from './components/TemperaturasModal';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useViewMode } from '../../hooks/useViewMode';
import { EmptyState } from '../../components/Feedback/EmptyState';
import toast from 'react-hot-toast';
import { saldoNaUnidade } from '../../utils/unidades';
import { validaDepositoTerceiros } from '../../lib/estoqueConsultas';
import { traduzErroEstoque } from '../../lib/estoqueErros';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useServerPagination } from '../../hooks/useServerPagination';
import { useConfirm } from '../../contexts/ConfirmContext';
import { usePermissions } from '../../hooks/usePermissions';
import { lerTudo } from '../../utils/supabasePaging';
import { formatarNumeroCampo, numeroBr } from '../../utils/numeroDigitado';
export const WarehouseManagement: React.FC = () => {
  const { page, pageSize, totalCount, setTotalCount, setPage, getRange } = useServerPagination(20);
  const { confirm } = useConfirm();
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
  const queryClient = useQueryClient();
  const [searchTerm, setSearchTerm] = useState('');
  // A matriz de perfis chama o módulo de "Estoque & Armazéns" de `logistica`:
  // criar/editar depósito exige `write`; excluir exige `delete`.
  const { can } = usePermissions();
  const podeEscrever = can('logistica', 'write');
  const podeExcluir = can('logistica', 'delete');
  const [isModalOpenRaw, setIsModalOpenRaw] = usePersistentState(
    'WarehouseManagement_isModalOpen',
    false
  );
  // Todo ponto que ABRE o painel passa por aqui; fechar sempre é permitido.
  const setIsModalOpen = (aberto: boolean) => {
    if (aberto && !podeEscrever) {
      toast.error('Seu perfil não tem permissão para criar ou editar depósitos.');
      return;
    }
    setIsModalOpenRaw(aberto);
  };
  // Rascunho aberto persistido de uma sessão anterior não deve aparecer para quem só lê.
  const isModalOpen = isModalOpenRaw && podeEscrever;
  const [selectedWarehouse, setSelectedWarehouse] = useState<any>(null);
  const [depositoTemperatura, setDepositoTemperatura] = useState<any>(null);
  const [viewMode, setViewMode] = useViewMode('inventory-warehouse-management', 'grid');
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'WarehouseManagement_showAdvancedFilters',
    false
  );
  const [searchParams, setSearchParams] = useSearchParams();
  const activeTab = searchParams.get('tab') || 'Todos';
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
  const [filterValues, setFilterValues] = useState({
    status: 'all',
    occupation: 'all',
    types: [] as string[],
  });

  const [isStockModalOpen, setIsStockModalOpen] = usePersistentState(
    'WarehouseManagement_isStockModalOpen',
    false
  );
  const [stockModalWarehouseId, setStockModalWarehouseId] = useState<string | null>(null);
  const [stockModalWarehouseName, setStockModalWarehouseName] = useState<string | null>(null);

  // Track selected structure type to show dynamic fields
  const [selectedType, setSelectedType] = useState<string>('Galpão');
  const [selectedUnit, setSelectedUnit] = useState<string>('m²');
  // Categorias que o depósito aceita (vazio = qualquer). O servidor recusa entrada de outra categoria.
  const [selectedCats, setSelectedCats] = useState<string[]>([]);
  // EST-29: depósito que guarda estoque de terceiros (custo zero, fora do patrimônio).
  const [deTerceiros, setDeTerceiros] = useState(false);

  useEffect(() => {
    queueMicrotask(() => {
      if (selectedWarehouse) {
        setSelectedType(selectedWarehouse.tipo || 'Galpão');
        setSelectedUnit(selectedWarehouse.unidade_capacidade || 'un');
        setSelectedCats(selectedWarehouse.categorias_permitidas || []);
        setDeTerceiros(!!selectedWarehouse.de_terceiros);
      } else {
        setDeTerceiros(false);
        setSelectedType('Galpão');
        setSelectedUnit('m²');
        setSelectedCats([]);
      }
    });
  }, [selectedWarehouse]);

  useEffect(() => {
    if (!selectedWarehouse) {
      queueMicrotask(() => {
        if (selectedType === 'Silo') {
          setSelectedUnit('ton');
        } else if (selectedType === 'Tanque') {
          setSelectedUnit('L');
        } else if (selectedType === 'Câmara Fria') {
          setSelectedUnit('m³');
        } else if (selectedType === 'Galpão') {
          setSelectedUnit('m²');
        } else {
          setSelectedUnit('un');
        }
      });
    }
  }, [selectedType, selectedWarehouse]);

  const isReady = isGlobalMode ? !!activeTenantId : !!activeFarmId;

  // Query 1: Warehouses
  const { data: warehouses = [], isLoading: loading } = useQuery({
    queryKey: ['warehouses', activeFarmId, activeTenantId, isGlobalMode, page],
    queryFn: async () => {
      let query = supabase
        .from('depositos')
        .select(
          `
          *,
          saldos_estoque (
            quantidade,
            valor_total,
            produtos ( unidade )
          )
        `,
          { count: 'exact' }
        )
        .is('deleted_at', null)
        .order('nome', { ascending: true })
        .order('id');
      query = applyFarmFilter(query);
      const range = getRange();
      const { data, count, error } = await query.range(range.from, range.to);
      if (count !== null && count !== totalCount) {
        setTimeout(() => setTotalCount(count), 0);
      }
      if (error) {
        throw error;
      }

      return (data || []).map((w: any) => {
        let valorTotal = 0;
        (w.saldos_estoque || []).forEach((s: any) => {
          valorTotal += Number(s.valor_total || 0);
        });
        // A ocupação compara com a capacidade, que tem unidade própria: somar mL com doses
        // com kg dava 432% numa farmácia de 500 L. Converte para a unidade da capacidade
        // (mesma tabela do servidor); o que não converte fica fora e é contado à parte.
        const { total, semConversao } = saldoNaUnidade(
          (w.saldos_estoque || []).map((s: any) => ({
            quantidade: s.quantidade,
            unidade: s.produtos?.unidade,
          })),
          w.unidade_capacidade
        );

        return {
          ...w,
          saldo_atual: Math.round(total * 1000) / 1000,
          itens_sem_conversao: semConversao,
          valor_total: valorTotal,
        };
      }) as any[];
    },
    enabled: isReady,
  });

  // Query 2: Farms
  const { data: farms = [] } = useQuery({
    queryKey: ['warehouse_farms', activeTenantId],
    queryFn: async () => {
      let query = supabase.from('fazendas').select('id, nome').eq('tenant_id', activeTenantId);
      query = applyTenantFilter(query);
      // Sem .range(): a paginação dos depósitos não vale para a lista auxiliar de fazendas (EST-24).
      const { data, error } = await query;
      if (error) {
        throw error;
      }
      return (data || []) as any[];
    },
    enabled: !!activeTenantId,
  });

  // Categorias de estoque (nível principal) para a regra de categorias aceitas
  const { data: categoriasEstoque = [] } = useQuery({
    queryKey: ['warehouse_categorias', activeTenantId],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('categorias_sistema')
        .select('id, nome')
        .eq('tenant_id', activeTenantId)
        .eq('modulo', 'estoque')
        .eq('is_active', true)
        .is('parent_id', null)
        .order('nome');
      if (error) {
        throw error;
      }
      return (data || []) as { id: string; nome: string }[];
    },
    enabled: !!activeTenantId,
  });

  // Query 3: Unidades
  const { data: unidades = [] } = useQuery({
    queryKey: ['warehouse_unidades', activeTenantId],
    queryFn: async () => {
      let query = supabase
        .from('categorias_sistema')
        .select('*')
        .eq('tenant_id', activeTenantId)
        .eq('modulo', 'unidades')
        .eq('is_active', true)
        .order('nome');
      query = applyTenantFilter(query);
      const { data, error } = await query;
      if (error) {
        throw error;
      }
      return (data || []) as any[];
    },
    enabled: !!activeTenantId,
  });

  const saveWarehouseMutation = useMutation({
    mutationFn: async (payload: any) => {
      if (selectedWarehouse) {
        const { error } = await supabase
          .from('depositos')
          .update(payload)
          .eq('id', selectedWarehouse.id)
          .eq('tenant_id', activeTenantId);
        if (error) {
          throw error;
        }
      } else {
        const { error } = await supabase
          .from('depositos')
          .insert([{ ...payload, ...insertPayload }]);
        if (error) {
          throw error;
        }
      }
    },
    onSuccess: () => {
      atualizarCadastro(queryClient, 'depositos');
      setIsModalOpen(false);
      toast.success(selectedWarehouse ? 'Depósito atualizado!' : 'Depósito cadastrado!');
    },
    onError: (err: any) => {
      toast.error(`Não foi possível salvar o depósito: ${traduzErroEstoque(err.message)}`);
    },
  });

  const deleteWarehouseMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('depositos')
        .update({ deleted_at: new Date().toISOString() })
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      atualizarCadastro(queryClient, 'depositos');
      toast.success('Depósito excluído!');
    },
    onError: (err: any) => {
      toast.error(`Não foi possível excluir o depósito: ${traduzErroEstoque(err.message)}`);
    },
  });

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para criar ou editar depósitos.');
      return;
    }
    if (!canCreate && !selectedWarehouse) {
      toast.error(
        '⚠️ Selecione uma unidade específica para criar um novo depósito. Em “Todas as fazendas”, o cadastro requer uma fazenda definida.'
      );
      return;
    }
    // O botão "Salvar" do SidePanel é type="button" e chama este handler no clique:
    // `currentTarget` é o botão, não o <form> (FormData lançava TypeError e o
    // depósito nunca salvava, sem nenhuma mensagem). Resolve o formulário pelo DOM.
    const origem = (e.currentTarget || e.target) as HTMLElement;
    const formEl =
      origem instanceof HTMLFormElement
        ? origem
        : (origem.closest('form') as HTMLFormElement | null);
    if (!formEl) {
      toast.error('Não foi possível ler o formulário. Recarregue a página e tente de novo.');
      return;
    }
    const formData = new FormData(formEl);
    // O botão do painel não aplica o `required` do HTML: sem estas checagens o depósito era
    // salvo sem nome, com capacidade negativa e com nome repetido.
    const nome = String(formData.get('nome') || '').trim();
    if (!nome) {
      toast.error('Informe o nome do depósito.');
      return;
    }
    const capacidade = numeroBr(String(formData.get('capacidade_maxima') || 0));
    if (!Number.isFinite(capacidade) || capacidade < 0) {
      toast.error('Confira a capacidade máxima: informe um número a partir de zero.');
      return;
    }
    const tipo = String(formData.get('tipo') || 'Galpão');
    const responsavelTecnico = String(formData.get('responsavel_tecnico') || '').trim();
    if (tipo === 'Defensivos' && !responsavelTecnico) {
      toast.error('Depósito de defensivos exige o responsável técnico (nome e CREA).');
      return;
    }
    const proprietario = String(formData.get('proprietario_nome') || '').trim();
    const erroTerceiros = validaDepositoTerceiros(deTerceiros, proprietario);
    if (erroTerceiros) {
      toast.error(erroTerceiros);
      return;
    }
    const custoOperacional = numeroBr(String(formData.get('custo_operacional') || 0));
    if (!Number.isFinite(custoOperacional) || custoOperacional < 0) {
      toast.error('Confira o custo operacional: informe um número a partir de zero.');
      return;
    }
    const fazendaDoDeposito = String(formData.get('fazenda_id') || activeFarmId || '');
    {
      let dup = supabase
        .from('depositos')
        .select('id')
        .eq('tenant_id', activeTenantId)
        .is('deleted_at', null)
        .ilike(
          'nome',
          nome.replace(/[%_]/g, (c) => `\\${c}`)
        )
        .limit(1);
      if (fazendaDoDeposito) {
        dup = dup.eq('fazenda_id', fazendaDoDeposito);
      }
      if (selectedWarehouse) {
        dup = dup.neq('id', selectedWarehouse.id);
      }
      const { data: repetido } = await dup;
      if (repetido && repetido.length > 0) {
        toast.error(`Já existe um depósito chamado "${nome}" nesta fazenda.`);
        return;
      }
    }
    const payload: Record<string, any> = {
      nome,
      status: formData.get('status'),
      fazenda_id: fazendaDoDeposito,
      capacidade_maxima: capacidade,
      unidade_capacidade: formData.get('unidade_capacidade') || 'un',
      tipo,
      localizacao_tecnica: formData.get('localizacao_tecnica'),
      categorias_permitidas: selectedCats.length > 0 ? selectedCats : null,
      responsavel_tecnico:
        tipo === 'Defensivos' || tipo === 'Farmácia veterinária' ? responsavelTecnico : null,
      possui_termometria:
        tipo === 'Silo' || tipo === 'Câmara Fria' || tipo === 'Farmácia veterinária'
          ? formData.get('possui_termometria') === 'on'
          : false,
      custo_operacional: tipo === 'Silo' || tipo === 'Câmara Fria' ? custoOperacional : null,
      de_terceiros: deTerceiros,
      proprietario_nome: deTerceiros ? proprietario : null,
      tenant_id: activeTenantId,
    };

    // EST-24: na edição, a fazenda só segue no envio quando mudou (o servidor recusa a troca de depósito com histórico).
    if (selectedWarehouse && selectedWarehouse.fazenda_id === fazendaDoDeposito) {
      delete payload.fazenda_id;
    }

    // Check if inactivating and verify balance
    if (selectedWarehouse && payload.status === 'inativo' && selectedWarehouse.status === 'ativo') {
      const { data: balanceData, error: balanceError } = await lerTudo<any>(
        supabase
          .from('saldos_estoque')
          .select('quantidade')
          .eq('tenant_id', activeTenantId)
          .eq('deposito_id', selectedWarehouse.id)
          .order('produto_id')
          .order('id')
      );

      if (!balanceError && balanceData) {
        const totalBalance = balanceData.reduce(
          (acc, curr) => acc + Number(curr.quantidade || 0),
          0
        );

        if (totalBalance > 0) {
          toast.error(
            `Não é possível inativar o depósito "${selectedWarehouse.nome}" pois ele possui um saldo atual de ${totalBalance} itens em estoque. Zere o estoque antes de inativar.`
          );
          return;
        }
      }
    }

    saveWarehouseMutation.mutate(payload);
  };

  const handleDelete = async (id: string) => {
    if (!podeExcluir) {
      toast.error('Seu perfil não tem permissão para excluir depósitos.');
      return;
    }
    const isConfirmed = await confirm({
      title: 'Atenção',
      description: 'Tem certeza que deseja excluir este depósito?',
      confirmText: 'Confirmar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }
    deleteWarehouseMutation.mutate(id);
  };

  const handleExport = (format: 'csv' | 'excel' | 'pdf') => {
    const exportData = filteredWarehouses.map((item) => ({
      Nome: item.nome,
      Tipo: item.tipo,
      Status: item.status,
      Capacidade_Maxima: item.capacidade_maxima,
      Saldo_Atual: item.saldo_atual,
      Unidade: item.unidade_capacidade,
      Valor_Total: item.valor_total,
      Localizacao: item.localizacao_tecnica,
    }));

    if (format === 'csv') {
      exportToCSV(exportData, 'log_depositos');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'log_depositos');
    } else if (format === 'pdf') {
      exportToPDF(exportData, 'log_depositos', 'Relatório de Depósitos');
    }
  };

  const filteredWarehouses = warehouses.filter((w) => {
    const matchesSearch =
      (w.nome || '').toLowerCase().includes(searchTerm.toLowerCase()) ||
      (w.descricao || '').toLowerCase().includes(searchTerm.toLowerCase());
    const matchesTab = activeTab === 'Todos' || w.tipo === activeTab;

    const matchesStatus = filterValues.status === 'all' || w.status === filterValues.status;

    const perc = w.capacidade_maxima > 0 ? (w.saldo_atual / w.capacidade_maxima) * 100 : 0;
    let matchesOccupation = true;
    if (filterValues.occupation === 'critical') {
      matchesOccupation = perc > 90;
    } else if (filterValues.occupation === 'high') {
      matchesOccupation = perc > 70;
    } else if (filterValues.occupation === 'low') {
      matchesOccupation = perc < 20;
    }

    const matchesTypes = filterValues.types.length === 0 || filterValues.types.includes(w.tipo);

    return matchesSearch && matchesTab && matchesStatus && matchesOccupation && matchesTypes;
  });

  const columns = [
    {
      header: 'Depósito / Estrutura',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span className="main-text" style={{ fontWeight: 800, color: 'hsl(var(--text-main))' }}>
            {item.nome}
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
      header: 'Tipo & Localização',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span style={{ fontSize: '12px', fontWeight: 600, color: 'hsl(var(--text-main))' }}>
            {item.tipo}
          </span>
          {item.de_terceiros && (
            <span style={{ fontSize: '10px', fontWeight: 800, color: '#c2410c' }}>
              DE TERCEIROS · {item.proprietario_nome}
            </span>
          )}
          <span
            className="sub-meta"
            style={{
              color: '#94a3b8',
              fontSize: '9px',
              fontWeight: 700,
            }}
          >
            Local: {item.localizacao_tecnica || 'Sede'}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Capacidade Máxima',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span style={{ fontSize: '12px', fontWeight: 700, color: 'hsl(var(--text-muted))' }}>
            {Number(item.capacidade_maxima || 0).toLocaleString('pt-BR')} {item.unidade_capacidade}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Ocupação Real',
      accessor: (item: any) => {
        const perc =
          item.capacidade_maxima > 0 ? (item.saldo_atual / item.capacidade_maxima) * 100 : 0;
        const isOvercrowded = perc > 90;
        return (
          <div
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: '4px',
              minWidth: '130px',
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
              <span>Ocupação</span>
              <span style={{ color: isOvercrowded ? '#f43f5e' : '#6366f1' }}>
                {Math.round(perc)}%
              </span>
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
                  backgroundColor: isOvercrowded ? '#f43f5e' : perc > 70 ? '#f59e0b' : '#6366f1',
                  width: `${Math.min(perc, 100)}%`,
                }}
              />
            </div>
            <span style={{ fontSize: '9px', fontWeight: 700, color: '#94a3b8', marginTop: '2px' }}>
              Saldo: {Number(item.saldo_atual || 0).toLocaleString('pt-BR')}{' '}
              {item.unidade_capacidade}
            </span>
          </div>
        );
      },
      align: 'left' as const,
    },
    {
      header: 'Patrimônio Armazenado',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            gap: '4px',
            fontWeight: 800,
            color: 'hsl(var(--text-main))',
          }}
        >
          <DollarSign size={14} className="text-emerald-500" />
          <span>R$ {Number(item.valor_total || 0).toLocaleString('pt-BR')}</span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Status Operacional',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span className={`status-pill ${item.status === 'ativo' ? 'active' : ''}`}>
            {item.status === 'ativo' ? 'Operacional' : 'Inativo'}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
  ];

  const totalStockValue = warehouses.reduce((acc, w) => acc + (w.valor_total || 0), 0);

  return (
    <div className="inventory-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Estoque & Insumos', href: '/estoque/dashboard' },
              { label: 'Depósitos' },
            ]}
          />
          <h1 className="page-title">Depósitos</h1>
          <p className="page-subtitle">
            Configuração de almoxarifados, silos e centros de distribuição vinculados à unidade.
          </p>
        </div>
        {podeEscrever && (
          <div className="page-actions">
            <button
              className="primary-btn"
              onClick={() => {
                setSelectedWarehouse(null);
                setIsModalOpen(true);
              }}
            >
              <Plus size={18} />
              Novo depósito
            </button>
          </div>
        )}
      </header>

      <div className="next-gen-kpi-grid">
        <TauzeStatCard
          label="Depósitos Ativos"
          value={warehouses.filter((w) => w.status === 'ativo').length}
          icon={Layout}
          color="hsl(var(--brand))"
          progress={100}
          change="Unidades de Armazenagem"
          periodLabel="Estrutura Atual"
          sparkline={[]}
        />
        <TauzeStatCard
          label="Capacidade Utilizada"
          value={`${(warehouses.reduce((acc, w) => acc + (w.capacidade_maxima > 0 ? w.saldo_atual / w.capacidade_maxima : 0), 0) / (warehouses.filter((w) => w.capacidade_maxima > 0).length || 1)) * 100 > 0 ? Math.round((warehouses.reduce((acc, w) => acc + (w.capacidade_maxima > 0 ? w.saldo_atual / w.capacidade_maxima : 0), 0) / (warehouses.filter((w) => w.capacidade_maxima > 0).length || 1)) * 100) : 0}%`}
          icon={Boxes}
          color="#3b82f6"
          progress={
            (warehouses.reduce(
              (acc, w) => acc + (w.capacidade_maxima > 0 ? w.saldo_atual / w.capacidade_maxima : 0),
              0
            ) /
              (warehouses.filter((w) => w.capacidade_maxima > 0).length || 1)) *
            100
          }
          change="Média Global"
          periodLabel="Ocupação Real"
        />
        <TauzeStatCard
          label="Alertas de Manutenção"
          value={
            warehouses.filter((w) => w.status !== 'ativo').length > 0
              ? warehouses.filter((w) => w.status !== 'ativo').length
              : warehouses.length === 0
                ? '---'
                : '0'
          }
          icon={AlertTriangle}
          color="#f59e0b"
          progress={
            warehouses.length > 0
              ? (warehouses.filter((w) => w.status !== 'ativo').length / warehouses.length) * 100
              : 0
          }
          change={
            warehouses.filter((w) => w.status !== 'ativo').length > 0
              ? 'Depósitos Inativos'
              : 'Todos Operacionais'
          }
          periodLabel="Pendentes"
          sparkline={[]}
        />
        <TauzeStatCard
          label="Valor Total em Estoque"
          value={`R$ ${Number(totalStockValue).toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`}
          icon={Package}
          color="#10b981"
          progress={totalStockValue > 0 ? 100 : 0}
          change="Patrimônio Armazenado"
          periodLabel="Real-Time"
          sparkline={[]}
        />
      </div>

      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          {[
            'Todos',
            'Galpão',
            'Silo',
            'Tanque',
            'Câmara Fria',
            'Defensivos',
            'Farmácia veterinária',
          ].map((type) => (
            <button
              key={type}
              className={`tauze-tab-item ${activeTab === type ? 'active' : ''}`}
              onClick={() => setActiveTab(type)}
            >
              {type === 'Todos' ? 'Consolidado' : type}
            </button>
          ))}
        </div>

        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Pesquisar depósitos por nome ou descrição..."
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
                const menu = document.getElementById('export-menu-warehouse');
                if (menu) {
                  menu.classList.toggle('active');
                }
              }}
            >
              <FileText size={20} />
            </button>
            <div id="export-menu-warehouse" className="export-menu">
              <button
                onClick={() => {
                  handleExport('csv');
                  document.getElementById('export-menu-warehouse')?.classList.remove('active');
                }}
              >
                Excel (.CSV)
              </button>
              <button
                onClick={() => {
                  handleExport('excel');
                  document.getElementById('export-menu-warehouse')?.classList.remove('active');
                }}
              >
                Excel (.xlsx)
              </button>
              <button
                onClick={() => {
                  handleExport('pdf');
                  document.getElementById('export-menu-warehouse')?.classList.remove('active');
                }}
              >
                PDF
              </button>
            </div>
          </div>
          <WarehouseFilterModal
            isOpen={showAdvancedFilters}
            onClose={() => setShowAdvancedFilters(false)}
            filters={filterValues}
            setFilters={setFilterValues}
          />
        </div>
      </div>

      <div className="management-content">
        {viewMode === 'list' ? (
          <ModernTable
            mobileCards
            emptyState={
              warehouses.length === 0 ? (
                <EmptyState
                  title="Nenhum depósito cadastrado"
                  description="Não há áreas de armazenagem registradas nesta unidade. Comece cadastrando o primeiro depósito."
                  actionLabel={podeEscrever ? 'Novo Depósito' : undefined}
                  onAction={
                    podeEscrever
                      ? () => {
                          setSelectedWarehouse(null);
                          setIsModalOpen(true);
                        }
                      : undefined
                  }
                  icon={Boxes}
                />
              ) : (
                <EmptyState
                  title="Nenhum registro encontrado"
                  description="Sua busca não retornou resultados."
                  icon={Search}
                />
              )
            }
            data={filteredWarehouses}
            columns={columns}
            loading={loading}
            hideHeader={true}
            actions={(item) => (
              <div className="modern-actions">
                {podeEscrever && (
                  <button
                    className="action-dot edit"
                    onClick={() => {
                      setSelectedWarehouse(item);
                      setIsModalOpen(true);
                    }}
                  >
                    <Edit3 size={18} />
                  </button>
                )}
                {(item.tipo === 'Câmara Fria' ||
                  item.tipo === 'Farmácia veterinária' ||
                  item.possui_termometria) && (
                  <button
                    className="action-dot info"
                    title="Temperatura"
                    onClick={() => setDepositoTemperatura(item)}
                  >
                    <Thermometer size={18} />
                  </button>
                )}
                {podeExcluir && (
                  <button className="action-dot delete" onClick={() => handleDelete(item.id)}>
                    <Trash2 size={18} />
                  </button>
                )}
              </div>
            )}
          />
        ) : (
          <div className="warehouse-cards-grid animate-fade-in">
            {filteredWarehouses.length === 0 ? (
              <div
                className="warehouse-card-premium"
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
                  {warehouses.length === 0 ? <Boxes size={22} /> : <Search size={22} />}
                </div>
                <h3
                  style={{
                    fontSize: '14px',
                    fontWeight: 800,
                    color: 'hsl(var(--text-main))',
                    margin: 0,
                  }}
                >
                  {warehouses.length === 0
                    ? 'Nenhum depósito cadastrado'
                    : 'Nenhum registro encontrado'}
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
                  {warehouses.length === 0
                    ? 'Não há áreas de armazenagem registradas nesta unidade.'
                    : 'Sua busca não retornou resultados.'}
                </p>
                {warehouses.length === 0 && podeEscrever && (
                  <button
                    className="primary-btn"
                    onClick={() => {
                      setSelectedWarehouse(null);
                      setIsModalOpen(true);
                    }}
                    style={{
                      fontSize: '10.5px',
                      padding: '6px 12px',
                      height: '30px',
                      marginTop: '4px',
                      minHeight: 'auto',
                    }}
                  >
                    <Plus size={12} />
                    <span>Novo depósito</span>
                  </button>
                )}
              </div>
            ) : (
              filteredWarehouses.map((w) => (
                <div
                  key={w.id}
                  className={`warehouse-card-premium ${w.status === 'ativo' ? 'active' : ''}`}
                >
                  <div className="card-left-section">
                    <div className="card-avatar">
                      {w.tipo?.includes('Silo') ? <Boxes size={28} /> : <Layout size={28} />}
                    </div>
                    <div className="card-bottom-actions">
                      <button
                        className="action-icon-btn edit"
                        onClick={() => {
                          setStockModalWarehouseId(w.id);
                          setStockModalWarehouseName(w.nome || w.name);
                          setIsStockModalOpen(true);
                        }}
                        title="Ver Detalhes"
                      >
                        <ListIcon size={14} />
                      </button>
                      {podeEscrever && (
                        <button
                          className="action-icon-btn edit"
                          onClick={() => {
                            setSelectedWarehouse(w);
                            setIsModalOpen(true);
                          }}
                          title="Editar"
                        >
                          <Edit3 size={14} />
                        </button>
                      )}
                      {podeExcluir && (
                        <button
                          className="action-icon-btn delete"
                          onClick={() => handleDelete(w.id)}
                          title="Excluir"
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
                      <div
                        className="title-row"
                        style={{ width: '100%', cursor: 'pointer' }}
                        onClick={() => {
                          setStockModalWarehouseId(w.id);
                          setStockModalWarehouseName(w.nome || w.name);
                          setIsStockModalOpen(true);
                        }}
                      >
                        <h3
                          style={{
                            fontSize: '16px',
                            fontWeight: 800,
                            color: '#3b82f6',
                            width: '100%',
                          }}
                        >
                          {w.name || w.nome}
                        </h3>
                      </div>
                      <div
                        className="meta-row"
                        style={{ display: 'flex', alignItems: 'center', gap: '8px' }}
                      >
                        <span
                          className={`status-pill mini ${w.status === 'ativo' ? 'active' : ''}`}
                        >
                          {w.status === 'ativo' ? 'ATIVO' : 'INATIVO'}
                        </span>
                        <div className="card-type-meta">{w.tipo || 'Depósito geral'}</div>
                        {w.de_terceiros && (
                          <span
                            title={`Estoque de ${w.proprietario_nome || 'terceiros'}: custo zero, fora do patrimônio`}
                            style={{ fontSize: 10, fontWeight: 800, color: '#c2410c' }}
                          >
                            Terceiros
                          </span>
                        )}
                      </div>
                    </div>

                    <div className="card-occupation-section">
                      <div className="occ-header">
                        <span>Ocupação atual</span>
                        <span
                          className={
                            w.capacidade_maxima > 0 && w.saldo_atual / w.capacidade_maxima > 0.9
                              ? 'critical'
                              : ''
                          }
                        >
                          {w.capacidade_maxima > 0
                            ? Math.round((w.saldo_atual / w.capacidade_maxima) * 100)
                            : 0}
                          %
                        </span>
                      </div>
                      <div className="occ-bar-container">
                        <div
                          className={`occ-bar-fill ${w.capacidade_maxima > 0 && w.saldo_atual / w.capacidade_maxima > 0.9 ? 'critical' : w.saldo_atual / w.capacidade_maxima > 0.7 ? 'warning' : ''}`}
                          style={{
                            width: `${Math.min(w.capacidade_maxima > 0 ? (w.saldo_atual / w.capacidade_maxima) * 100 : 0, 100)}%`,
                          }}
                        />
                      </div>
                      <div className="occ-footer">
                        <span className="balance-text">
                          {quantia(w.saldo_atual)} /{' '}
                          {w.capacidade_maxima ? quantia(w.capacidade_maxima) : '∞'}{' '}
                          {w.unidade_capacidade || 'un'}
                        </span>
                      </div>
                    </div>

                    <div
                      className="card-footer-meta"
                      style={{
                        display: 'flex',
                        justifyContent: 'space-between',
                        alignItems: 'center',
                      }}
                    >
                      <div style={{ display: 'flex', gap: '12px', alignItems: 'center' }}>
                        <div className="meta-item">
                          <Boxes size={12} />
                          <span>{w.localizacao_tecnica || 'Sede'}</span>
                        </div>
                        <div className="meta-item">
                          <Activity size={12} />
                          <span className="card-farm-meta">
                            {isGlobalMode ? 'Multi-Fazenda' : activeFarm?.name || 'Unidade'}
                          </span>
                        </div>
                      </div>
                    </div>
                  </div>
                </div>
              ))
            )}
            {podeEscrever && (
              <button
                className="add-warehouse-card-premium"
                onClick={() => {
                  setSelectedWarehouse(null);
                  setIsModalOpen(true);
                }}
              >
                <Plus size={32} />
                <span>Novo depósito</span>
              </button>
            )}
          </div>
        )}
      </div>

      <WarehouseStockModal
        isOpen={isStockModalOpen}
        onClose={() => setIsStockModalOpen(false)}
        warehouseId={stockModalWarehouseId}
        warehouseName={stockModalWarehouseName}
      />

      <style>{`
        .warehouse-cards-grid {
          display: grid;
          grid-template-columns: repeat(3, 1fr);
          gap: 24px;
          padding: 8px;
        }

        @media (max-width: 1400px) {
          .warehouse-cards-grid { grid-template-columns: repeat(2, 1fr); }
        }

        @media (max-width: 900px) {
          .warehouse-cards-grid { grid-template-columns: 1fr; }
        }

        .warehouse-card-premium {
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

        .warehouse-card-premium::before {
          content: '';
          position: absolute;
          left: 0;
          top: 0;
          bottom: 0;
          width: 6px;
          background: #94a3b8;
          transition: 0.3s;
        }

        .warehouse-card-premium.active::before {
          background: #10b981;
          box-shadow: 4px 0 15px rgba(16, 185, 129, 0.3);
        }

        .warehouse-card-premium:hover {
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

        .warehouse-card-premium .card-header-info .title-row {
          display: flex;
          justify-content: flex-start;
          align-items: center;
          margin-bottom: 2px;
          gap: 8px;
          min-width: 0;
        }

        .warehouse-card-premium .card-header-info h3 {
          font-size: 16px;
          font-weight: 900;
          color: #0f172a;
          letter-spacing: -0.02em;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
          min-width: 0;
          flex: 0 1 auto;
        }

        .warehouse-card-premium .status-pill.mini {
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
        }

        .card-occupation-section {
          margin: 4px 0;
        }

        .occ-header {
          display: flex;
          justify-content: space-between;
          font-size: 10px;
          font-weight: 800;
          margin-bottom: 4px;
          color: #64748b;
        }

        .occ-header .critical { color: #ef4444; }

        .occ-bar-container {
          height: 6px;
          background: hsl(var(--bg-main));
          border-radius: 3px;
          overflow: hidden;
          margin-bottom: 4px;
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

        .card-footer-meta {
          display: flex;
          gap: 12px;
        }

        .meta-item {
          display: flex;
          align-items: center;
          gap: 6px;
          font-size: 11px;
          font-weight: 600;
          color: #64748b;
        }

        .view-mode-toggle {
          display: flex;
          background: hsl(var(--bg-main));
          padding: 4px;
          border-radius: 12px;
          gap: 4px;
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
          color: #94a3b8;
          cursor: pointer;
          transition: 0.2s;
        }

        .view-btn.active {
          background: hsl(var(--bg-card));
          color: #10b981;
          box-shadow: 0 4px 10px rgba(0,0,0,0.05);
          border: 1px solid rgba(16, 185, 129, 0.1);
        }

        .card-farm-meta {
          color: #10b981;
          font-weight: 800;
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

        .add-warehouse-card-premium {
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

        .add-warehouse-card-premium:hover {
          border-color: #10b981;
          color: #10b981;
          background: rgba(16, 185, 129, 0.02);
        }

        .add-warehouse-card-premium span { font-size: 11px; font-weight: 900; letter-spacing: 0.05em; }

      `}</style>

      {depositoTemperatura && (
        <TemperaturasModal
          deposito={depositoTemperatura}
          podeEscrever={podeEscrever}
          onClose={() => setDepositoTemperatura(null)}
        />
      )}

      <SidePanel
        isOpen={isModalOpen}
        onClose={() => {
          setIsModalOpen(false);
          setSelectedWarehouse(null);
        }}
        onSubmit={handleSubmit}
        title={selectedWarehouse ? 'Editar Depósito' : 'Novo Depósito'}
        subtitle="Preencha as informações para registrar um novo local de armazenagem."
        icon={Package}
        submitLabel={selectedWarehouse ? 'Salvar Alterações' : 'Salvar Depósito'}
        size="medium"
      >
        <div className="form-grid">
          <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
            <label className="tauze-label">
              <Warehouse size={14} className="text-muted" /> Nome do depósito
            </label>
            <input
              name="nome"
              type="text"
              className="tauze-input"
              placeholder="Ex: Almoxarifado Central"
              defaultValue={selectedWarehouse?.nome}
              required
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Layout size={14} className="text-muted" /> Tipo de estrutura
            </label>
            <select
              name="tipo"
              className="tauze-input"
              value={selectedType}
              onChange={(e) => setSelectedType(e.target.value)}
            >
              <option value="Galpão">Galpão Geral</option>
              <option value="Silo">Silo de Grãos/Sementes</option>
              <option value="Câmara Fria">Câmara Fria</option>
              <option value="Tanque">Tanque de Líquidos</option>
              <option value="Defensivos">Defensivos (Controlado)</option>
              <option value="Farmácia veterinária">Farmácia veterinária</option>
            </select>
          </div>

          {(selectedType === 'Defensivos' || selectedType === 'Farmácia veterinária') && (
            <div
              style={{
                gridColumn: 'span 2',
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
                <ShieldAlert size={16} />{' '}
                {selectedType === 'Defensivos'
                  ? 'Compliance Agrícola (NR-31)'
                  : 'Guarda de medicamentos'}
              </div>
              <p style={{ fontSize: '11px', color: '#7f1d1d', margin: 0, lineHeight: '1.4' }}>
                {selectedType === 'Defensivos'
                  ? 'Atenção: Áreas de armazenamento de defensivos exigem distanciamento de alojamentos, ventilação cruzada, piso impermeável e bacia de contenção.'
                  : 'Mantenha trancado, longe de defensivos e ração. Vacinas ficam na geladeira, de 2 a 8 °C. Produtos que exigem receita precisam do médico-veterinário responsável.'}
              </p>
              <div className="tauze-field-group">
                <label className="tauze-label" style={{ color: '#991b1b' }}>
                  <UserCheck size={14} />{' '}
                  {selectedType === 'Defensivos'
                    ? 'Responsável Técnico (CREA)'
                    : 'Médico-veterinário responsável (CRMV), opcional'}
                </label>
                <input
                  name="responsavel_tecnico"
                  type="text"
                  className="tauze-input"
                  placeholder={
                    selectedType === 'Defensivos' ? 'Nome do Agrônomo / CREA...' : 'Nome e CRMV'
                  }
                  style={{ borderColor: '#fca5a5' }}
                  defaultValue={selectedWarehouse?.responsavel_tecnico || ''}
                  required={selectedType === 'Defensivos'}
                />
              </div>
            </div>
          )}

          {(selectedType === 'Silo' ||
            selectedType === 'Câmara Fria' ||
            selectedType === 'Farmácia veterinária') && (
            <div
              style={{
                gridColumn: 'span 2',
                padding: '16px',
                background: 'hsl(var(--bg-main))',
                border: '1px solid hsl(var(--border))',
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
                  color: 'hsl(var(--brand))',
                  fontWeight: 800,
                  fontSize: '12px',
                }}
              >
                <Zap size={16} /> Infraestrutura Ativa
              </div>
              <p
                style={{
                  fontSize: '11px',
                  color: 'hsl(var(--text-muted))',
                  margin: 0,
                  lineHeight: '1.4',
                }}
              >
                Estruturas termorreguladas geram custo contábil de armazenagem para a fazenda.
              </p>

              <div className="tauze-input-grid grid-col-2">
                <div
                  className="tauze-field-group"
                  style={{
                    display: 'flex',
                    flexDirection: 'row',
                    alignItems: 'center',
                    gap: '8px',
                  }}
                >
                  <input
                    type="checkbox"
                    name="possui_termometria"
                    id="termometria"
                    defaultChecked={!!selectedWarehouse?.possui_termometria}
                    style={{ width: '20px', height: '20px', accentColor: 'hsl(var(--brand))' }}
                  />
                  <label
                    htmlFor="termometria"
                    style={{
                      fontSize: '12px',
                      fontWeight: 700,
                      color: 'hsl(var(--text-main))',
                      cursor: 'pointer',
                    }}
                  >
                    Possui Termometria / Aeração?
                  </label>
                </div>

                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <DollarSign size={14} /> Custo Operacional (R$/mês)
                  </label>
                  <input
                    name="custo_operacional"
                    type="text"
                    inputMode="decimal"
                    defaultValue={formatarNumeroCampo(selectedWarehouse?.custo_operacional, 2, 2)}
                    className="tauze-input"
                    placeholder="Estimativa de gasto energético/manutenção..."
                  />
                </div>
              </div>
            </div>
          )}

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Scale size={14} className="text-muted" /> Capacidade máxima
            </label>
            <div style={{ display: 'flex', gap: '8px' }}>
              <input
                name="capacidade_maxima"
                type="text"
                inputMode="decimal"
                className="tauze-input"
                style={{ flex: 1 }}
                placeholder="0,00"
                defaultValue={formatarNumeroCampo(selectedWarehouse?.capacidade_maxima, 4, 0)}
              />
              <select
                name="unidade_capacidade"
                className="tauze-input"
                style={{ width: '75px' }}
                value={selectedUnit}
                onChange={(e) => setSelectedUnit(e.target.value)}
              >
                {unidades.length > 0 ? (
                  unidades.map((u) => (
                    <option key={u.id} value={u.nome}>
                      {u.nome}
                    </option>
                  ))
                ) : (
                  <>
                    <option value="un">un</option>
                    <option value="kg">kg</option>
                    <option value="ton">ton</option>
                    <option value="L">L</option>
                    <option value="m³">m³</option>
                  </>
                )}
              </select>
            </div>
          </div>

          <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
            <label className="tauze-label">
              <Boxes size={14} className="text-muted" /> Categorias aceitas
            </label>
            <div style={{ display: 'flex', flexWrap: 'wrap', gap: '6px' }}>
              {categoriasEstoque.map((c) => {
                const marcada = selectedCats.includes(c.id);
                return (
                  <button
                    key={c.id}
                    type="button"
                    onClick={() =>
                      setSelectedCats((atual) =>
                        atual.includes(c.id) ? atual.filter((x) => x !== c.id) : [...atual, c.id]
                      )
                    }
                    aria-pressed={marcada}
                    style={{
                      padding: '4px 10px',
                      borderRadius: '999px',
                      fontSize: '12px',
                      fontWeight: 600,
                      cursor: 'pointer',
                      border: marcada ? '1px solid #16a34a' : '1px solid #cbd5e1',
                      background: marcada ? '#dcfce7' : '#fff',
                      color: marcada ? '#166534' : '#475569',
                    }}
                  >
                    {c.nome}
                  </button>
                );
              })}
              {categoriasEstoque.length === 0 && (
                <span style={{ fontSize: '12px', color: '#64748b' }}>
                  Nenhuma categoria de estoque cadastrada.
                </span>
              )}
            </div>
            <span style={{ fontSize: '11px', color: '#64748b' }}>
              {selectedCats.length === 0
                ? 'Sem seleção: o depósito aceita qualquer categoria.'
                : 'O sistema recusa a entrada de itens de outras categorias neste depósito.'}
            </span>
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Layout size={14} className="text-muted" /> Fazenda vinculada
            </label>
            {activeFarm ? (
              <>
                <input
                  type="text"
                  className="tauze-input"
                  value={(activeFarm as any).nome ?? (activeFarm as any).name ?? ''}
                  disabled
                  style={{
                    backgroundColor: 'var(--bg-muted, #f1f5f9)',
                    color: 'var(--text-muted, #64748b)',
                  }}
                />
                <input type="hidden" name="fazenda_id" value={activeFarm.id} />
              </>
            ) : (
              <select
                name="fazenda_id"
                className="tauze-input"
                defaultValue={selectedWarehouse?.fazenda_id || activeFarmId}
                required
              >
                <option value="">Selecione...</option>
                {farms.map((f) => (
                  <option key={f.id} value={f.id}>
                    {f.nome}
                  </option>
                ))}
              </select>
            )}
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Activity size={14} className="text-muted" /> Status do ativo
            </label>
            <select
              name="status"
              className="tauze-input tauze-select"
              defaultValue={selectedWarehouse?.status || 'ativo'}
              required
            >
              <option value="ativo">Ativo (Operacional)</option>
              <option value="inativo">Inativo (Bloqueado)</option>
            </select>
          </div>

          <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
            <label
              className="tauze-label"
              style={{ display: 'flex', gap: 8, alignItems: 'center' }}
            >
              <input
                type="checkbox"
                checked={deTerceiros}
                onChange={(e) => setDeTerceiros(e.target.checked)}
              />
              DEPÓSITO DE TERCEIROS (guarda estoque que não é nosso)
            </label>
            {deTerceiros && (
              <>
                <input
                  name="proprietario_nome"
                  type="text"
                  className="tauze-input"
                  placeholder="Dono do estoque (ex.: João da Silva)"
                  defaultValue={selectedWarehouse?.proprietario_nome || ''}
                />
                <p style={{ margin: '6px 0 0', fontSize: 12, color: 'hsl(var(--text-muted))' }}>
                  Entra com custo zero, fora do patrimônio e do custo médio. Toda entrada e saída
                  precisa dizer a remessa (nota ou guia). A marca não muda depois que o depósito tem
                  movimentação.
                </p>
              </>
            )}
          </div>

          <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
            <label className="tauze-label">
              <MapPin size={14} className="text-muted" /> LOCALIZAÇÃO TÉCNICA / GPS
            </label>
            <input
              name="localizacao_tecnica"
              type="text"
              className="tauze-input"
              placeholder="Ex: Setor Norte, Lote 14..."
              defaultValue={selectedWarehouse?.localizacao_tecnica}
            />
          </div>
        </div>
      </SidePanel>
    </div>
  );
};
