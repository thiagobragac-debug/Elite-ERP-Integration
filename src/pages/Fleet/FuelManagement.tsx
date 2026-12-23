import React, { useState, useEffect, useMemo } from 'react';
import { confirmar } from '../../lib/dialogos';
import { usePersistentState } from '../../hooks/usePersistentState';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';

import { useSearchParams } from 'react-router-dom';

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
import {
  Check,
  Fuel,
  Plus,
  Search,
  Filter,
  TrendingUp,
  TrendingDown,
  BarChart3,
  Calendar,
  ChevronRight,
  MoreVertical,
  Truck,
  Droplets,
  DollarSign,
  History,
  Trash2,
  Edit3,
  Zap,
  Gauge,
  Activity,
  FileText,
  X,
  Package,
} from 'lucide-react';
import { SidePanel } from '../../components/Layout/SidePanel';
import { motion, AnimatePresence } from 'framer-motion';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { FuelForm } from '../../components/Forms/FuelForm';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { FuelFilterModal } from './components/FuelFilterModal';
import { FuelAnalysisView } from './components/FuelAnalysisView';
import {
  analisarFrota,
  classePillConsumo,
  descreverConsumo,
  ROTULO_STATUS_CONSUMO,
  trechoPorAbastecimento,
  type StatusConsumo,
  estimativasPorAbastecimento,
} from './utils/consumo';
import './FuelManagement.css';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useConfirm } from '../../contexts/ConfirmContext';
import { hasDraftForKey } from '../../hooks/useFormDraft';
import { formatDateBR } from '../../utils/date';
import { traduzErroEstoque } from '../../lib/estoqueErros';
import { ResumoTitulo } from '../../components/Forms/ContaPagarCampos';
import { usePermissions } from '../../hooks/usePermissions';
import { PendenciasAparelho } from './components/PendenciasAparelho';
import { useFilaPendencias } from './hooks/useFilaPendencias';
import { criarFilaOffline, deveGuardarNaFila, lancarSeErro, novoId } from './utils/filaOffline';

const newActionId = () => Date.now();

/**
 * Abastecimento guardado no aparelho (PCT-28 · FRO-09). O id nasce no aparelho: se o envio chegou ao
 * servidor mas a resposta se perdeu, o reenvio responde "já gravado" e não baixa o tanque de novo.
 */
interface AbastecimentoGuardado {
  id: string;
  rpc: 'registrar_abastecimento' | 'registrar_abastecimento_com_titulo';
  payload: Record<string, any>;
  maquina_nome: string;
}
const filaAbastecimento = criarFilaOffline<AbastecimentoGuardado>('frota_abastecimento_fila');

/** Filtro "Alta eficiência / Alto consumo": a mesma situação do trecho mostrada na coluna. */
const passaFiltroConsumo = (status: StatusConsumo | undefined, filtro: string) => {
  if (filtro === 'all') {
    return true;
  }
  if (!status || status === 'SEM_BASE') {
    return false;
  }
  return filtro === 'efficient' ? status === 'NORMAL' || status === 'BAIXO' : status === 'ALTO';
};

/** Corrige um abastecimento guardado no aparelho e recusado (data, leitura e litros por item) e reenvia com o mesmo id. */
const CorrigirAbastecimentoGuardado: React.FC<{
  item: { registro: AbastecimentoGuardado; ultimoErro?: string | null } | null;
  onClose: () => void;
  onSalvar: (registro: AbastecimentoGuardado) => Promise<void>;
}> = ({ item, onClose, onSalvar }) => {
  const p = item?.registro.payload;
  const [data, setData] = useState<string>(p?.data || '');
  const [medidor, setMedidor] = useState<string>(
    p?.valor_medidor != null ? String(p.valor_medidor) : ''
  );
  const [qtds, setQtds] = useState<string[]>(
    (p?.itens || []).map((i: any) => String(i.quantidade))
  );
  const [salvando, setSalvando] = useState(false);
  if (!item || !p) {
    return null;
  }
  const enviar = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!data || qtds.some((q) => !(Number(q) > 0))) {
      toast.error('Informe a data e a quantidade (maior que zero) de cada item.');
      return;
    }
    setSalvando(true);
    try {
      await onSalvar({
        ...item.registro,
        payload: {
          ...p,
          data,
          valor_medidor: medidor === '' ? null : medidor,
          itens: (p.itens || []).map((i: any, n: number) => ({
            ...i,
            quantidade: Number(qtds[n]),
          })),
        },
      });
    } finally {
      setSalvando(false);
    }
  };
  return (
    <SidePanel
      isOpen
      onClose={onClose}
      onSubmit={enviar}
      title="Corrigir abastecimento guardado"
      subtitle={item.registro.maquina_nome}
      icon={Fuel}
      loading={salvando}
      submitLabel="Corrigir e reenviar"
      iconSubmit={Check}
    >
      <section className="tauze-form-section" style={{ marginBottom: 0 }}>
        {item.ultimoErro && (
          <div
            style={{ color: '#b91c1c', fontWeight: 600, fontSize: '13px', marginBottom: '12px' }}
          >
            Motivo da recusa: {item.ultimoErro}
          </div>
        )}
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label">Data</label>
            <input
              className="tauze-input"
              type="date"
              value={data}
              onChange={(e) => setData(e.target.value)}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Leitura do medidor</label>
            <input
              className="tauze-input"
              type="number"
              min="0"
              step="0.1"
              value={medidor}
              onChange={(e) => setMedidor(e.target.value)}
            />
          </div>
          {qtds.map((q, n) => (
            <div className="tauze-field-group" key={n}>
              <label className="tauze-label">Quantidade (item {n + 1})</label>
              <input
                className="tauze-input"
                type="number"
                min="0"
                step="0.1"
                value={q}
                onChange={(e) => setQtds((l) => l.map((x, i) => (i === n ? e.target.value : x)))}
              />
            </div>
          ))}
        </div>
      </section>
    </SidePanel>
  );
};

export const FuelManagement: React.FC = () => {
  const { confirm } = useConfirm();
  const { can } = usePermissions();
  const podeEscrever = can('frota_abastecimento', 'write');
  const podeExcluir = can('frota_abastecimento', 'delete');
  const { activeFarm, isGlobalMode, activeFarmId, activeTenantId, applyFarmFilter } =
    useFarmFilter();
  const [searchTerm, setSearchTerm] = useState('');
  const queryClient = useQueryClient();
  const { data: nomesMaquinas = [] } = useQuery({
    queryKey: ['frota_maquinas_nomes', activeTenantId],
    queryFn: async () => {
      const { data } = await supabase
        .from('maquinas')
        .select('id, nome')
        .eq('tenant_id', activeTenantId);
      return (data || []) as { id: string; nome: string }[];
    },
    enabled: !!activeTenantId,
  });
  const invalidarAbastecimentos = () => {
    queryClient.invalidateQueries({ queryKey: ['fuel_logs'] });
    queryClient.invalidateQueries({ queryKey: ['fleet_dashboard'] });
    queryClient.invalidateQueries({ queryKey: ['inventory_products'] });
    queryClient.invalidateQueries({ queryKey: ['movements'] });
    queryClient.invalidateQueries({ queryKey: ['report', 'contas-pagar'] });
  };
  const fila = useFilaPendencias({
    fila: filaAbastecimento,
    tenantId: activeTenantId,
    rotulo: 'abastecimentos',
    enviar: async (g) => {
      const res = await supabase.rpc(g.rpc, { payload: g.payload });
      try {
        lancarSeErro(res);
        if (res.data && res.data.success === false) {
          throw Object.assign(new Error(res.data.error || 'Erro ao registrar abastecimento'), {
            code: 'P0001',
          });
        }
      } catch (err: any) {
        err.message = traduzErroEstoque(err.message);
        throw err;
      }
    },
    aoEntregar: invalidarAbastecimentos,
  });
  const [corrigindoId, setCorrigindoId] = useState<string | null>(null);
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [formActionId, setFormActionId] = useState<number>(0);
  const [searchParams, setSearchParams] = useSearchParams();
  const activeTab = (searchParams.get('tab') as 'LOG' | 'ANALYSIS') || 'LOG';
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
  const [selectedLog, setSelectedLog] = useState<any>(null);
  const [isAnalysisOpen, setIsAnalysisOpen] = usePersistentState(
    'FuelManagement_isAnalysisOpen',
    false
  );
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'FuelManagement_showAdvancedFilters',
    false
  );
  const [filterValues, setFilterValues] = useState({
    status: 'all',
    fuelTypes: [] as string[],
    minLiters: 0,
    maxLiters: 1000,
    dateStart: '',
    dateEnd: '',
  });

  // Auto-reabrir: restaura formulário se existe rascunho (usuário navegou sem cancelar)
  useEffect(() => {
    if (!activeTenantId || isModalOpen) {
      return;
    }
    if (hasDraftForKey(`fuel_form_${activeTenantId}`)) {
      queueMicrotask(() => setIsModalOpen(true));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId]);

  const {
    data: logs = [],
    isLoading: loading,
    error,
  } = useQuery({
    queryKey: ['fuel_logs', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      let query = supabase
        .from('abastecimentos')
        .select(
          '*, maquinas:maquina_id(nome, consumo_estimado, tipo_medidor, consumo_alerta_atencao_pct, consumo_alerta_alto_pct), contas_pagar:conta_pagar_id(status, valor_total, data_vencimento)'
        )
        .eq('tenant_id', activeTenantId)
        .order('data', { ascending: false })
        .limit(1000);

      query = applyFarmFilter(query);
      const { data, error } = await query;
      if (error) {
        throw error;
      }
      return data || [];
    },
    enabled: isGlobalMode ? !!activeTenantId : !!activeFarmId,
  });

  const { data: kpiData } = useQuery({
    queryKey: ['fleet_fuel_kpis', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('get_fleet_fuel_kpis', {
        p_tenant_id: activeTenantId,
        p_fazenda_id: isGlobalMode ? null : activeFarmId,
      });
      if (error) {
        throw error;
      }
      return (
        data?.[0] || { total_litros: 0, gasto_total: 0, preco_medio: 0, total_abastecimentos: 0 }
      );
    },
    enabled: !!activeTenantId,
  });

  // Consumo: uma regra só (tanque cheio a tanque cheio, ver utils/consumo.ts) para a coluna, o
  // filtro, a exportação, a aba de análise e o painel de autonomia.
  const analisesConsumo = useMemo(() => analisarFrota(logs), [logs]);
  const estimativas = useMemo(() => estimativasPorAbastecimento(logs), [logs]);

  const logsWithPerformance = useMemo(() => {
    const trechos = trechoPorAbastecimento(analisesConsumo);
    return [...logs]
      .map((log: any) => ({ ...log, trecho: trechos.get(log.id) }))
      .sort((a: any, b: any) => new Date(b.data).getTime() - new Date(a.data).getTime());
  }, [logs, analisesConsumo]);

  const stats = useMemo(() => {
    if (!kpiData) {
      return [
        {
          label: 'Litros abastecidos',
          value: '0 L',
          icon: Droplets,
          color: '#10b981',
          progress: 0,
          change: 'Sem dados',
          sparkline: [],
        },
        {
          label: 'Custo de Operação',
          value: 'R$ 0,00',
          icon: DollarSign,
          color: '#ef4444',
          progress: 0,
          change: 'Sem dados',
          sparkline: [],
        },
        {
          label: 'Eficiência de Frota',
          value: '---',
          icon: Gauge,
          color: '#3b82f6',
          progress: 0,
          change: 'Sem dados',
          sparkline: [],
        },
        {
          label: 'Preço Médio (L)',
          value: 'R$ 0,00',
          icon: BarChart3,
          color: '#f59e0b',
          progress: 0,
          change: 'Sem dados',
          sparkline: [],
        },
      ];
    }
    const totalLitros = Number(kpiData.total_litros) || 0;
    const gastoTotal = Number(kpiData.gasto_total) || 0;
    const precoMedio = Number(kpiData.preco_medio) || 0;

    return [
      {
        label: 'Litros abastecidos',
        value: totalLitros > 0 ? `${totalLitros.toLocaleString()} L` : '0 L',
        icon: Droplets,
        color: '#10b981',
        progress: totalLitros > 0 ? 100 : 0,
        change: totalLitros > 0 ? 'Total acumulado' : 'Sem abastecimentos',
        sparkline: buildSparkline(logs, 'data', 'litros'),
      },
      {
        label: 'Custo de Operação',
        value:
          gastoTotal > 0
            ? gastoTotal.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })
            : 'R$ 0,00',
        icon: DollarSign,
        color: '#ef4444',
        progress: gastoTotal > 0 ? Math.min(100, (gastoTotal / 50000) * 100) : 0,
        trend: gastoTotal > 0 ? ('up' as const) : undefined,
        change: gastoTotal > 0 ? 'Gasto Total' : 'Sem gastos',
        sparkline: buildSparkline(logs, 'data', 'valor_total'),
      },
      {
        label: 'Máquinas Abastecidas',
        value: (() => {
          const total = new Set(logs.map((l: any) => l.maquina_id).filter(Boolean)).size;
          return total > 0 ? String(total) : '---';
        })(),
        icon: Gauge,
        color: '#3b82f6',
        progress: 0,
        change: logs.length > 0 ? `${logs.length} abastecimento(s) no período` : 'Sem dados',
        sparkline: buildSparkline(logs, 'data', 'litros'),
      },
      {
        label: 'Preço Médio (L)',
        value:
          precoMedio > 0
            ? precoMedio.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })
            : 'R$ 0,00',
        icon: BarChart3,
        color: '#f59e0b',
        progress: precoMedio > 0 ? Math.min(100, (precoMedio / 10) * 100) : 0,
        change: precoMedio > 0 ? 'Custo/Litro' : 'Sem dados',
        sparkline: buildSparkline(logs, 'data', 'valor_total'),
      },
    ];
  }, [kpiData, logs]);

  const handleOpenCreate = () => {
    setSelectedLog(null);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  const handleOpenEdit = (log: any) => {
    setSelectedLog(log);
    setFormActionId(newActionId());
    setIsModalOpen(true);
  };

  const saveMutation = useMutation({
    mutationFn: async (formData: any) => {
      // Edição: só os dados que não mexem no estoque (responsável, medidor, recibo, tanque cheio).
      // Litros, combustível e data definem a baixa do tanque; para corrigi-los exclui-se o
      // lançamento (o combustível volta ao tanque) e lança-se de novo.
      if (selectedLog) {
        const { error } = await supabase
          .from('abastecimentos')
          .update({
            valor_medidor: formData.meter_value === '' ? null : parseFloat(formData.meter_value),
            responsavel: formData.responsible || null,
            numero_recibo: formData.numero_recibo || null,
            tanque_cheio: !!formData.tanque_cheio,
            fornecedor_id: formData.fornecedor_id || null,
          })
          .eq('id', selectedLog.id)
          .eq('tenant_id', activeTenantId);
        if (error) {
          throw error;
        }
        return;
      }

      if (!formData.machine_id) {
        throw new Error('Selecione a máquina ou veículo abastecido.');
      }
      const itens = (formData.items || [])
        .filter((i: any) => i.produto_id)
        .map((i: any) => ({
          produto_id: i.produto_id,
          deposito_id: i.deposito_id || null,
          quantidade: Number(i.quantidade) || 0,
          custo_unitario: Number(i.custo_medio) || 0,
        }));
      if (itens.length === 0 || itens.some((i: any) => i.quantidade <= 0)) {
        throw new Error('Informe o combustível e a quantidade abastecida (maior que zero).');
      }
      // PCT-36 (FRO-20): a fazenda do abastecimento (centro de custo) é a da máquina; na Visão
      // Global não há fazenda ativa e o registro não pode ser abandonado em silêncio.
      const { data: maqFazenda } = await supabase
        .from('maquinas')
        .select('fazenda_id')
        .eq('id', formData.machine_id)
        .eq('tenant_id', activeTenantId)
        .maybeSingle();
      const fazendaDoRegistro = maqFazenda?.fazenda_id || activeFarm?.id;
      if (!fazendaDoRegistro) {
        throw new Error('Não foi possível identificar a fazenda da máquina escolhida.');
      }
      const interno = formData.is_interno !== false;
      if (interno && itens.some((i: any) => !i.deposito_id)) {
        throw new Error('Informe o tanque de onde sai o combustível.');
      }
      if (!interno && itens.every((i: any) => !(i.custo_unitario > 0))) {
        throw new Error('Informe o preço do litro no posto (valor do abastecimento externo).');
      }

      // Posto: o título nasce junto com o abastecimento, a prazo ou já pago na conta/caixa escolhida.
      const comTitulo = !interno && !!formData.conta_pagar;
      const aVista = comTitulo && !!formData.conta_pagar.a_vista;
      if (comTitulo && !formData.fornecedor_id) {
        throw new Error('Informe o posto (fornecedor) para o valor entrar no Financeiro.');
      }
      if (aVista && !formData.conta_pagar.conta_bancaria_id) {
        throw new Error('Escolha a conta bancária ou o caixa de onde saiu o pagamento.');
      }
      if (comTitulo && !aVista && !formData.conta_pagar.vencimento) {
        throw new Error('Informe a data de vencimento da conta a pagar.');
      }

      // Abastecimento, baixa do tanque e conta a pagar são uma operação só no servidor (tudo ou nada).
      const idAbastecimento = novoId();
      const rpc = comTitulo ? 'registrar_abastecimento_com_titulo' : 'registrar_abastecimento';
      const payloadAbastecimento = {
        ...(comTitulo ? { conta_pagar: formData.conta_pagar } : {}),
        id: idAbastecimento,
        tenant_id: activeTenantId,
        fazenda_id: fazendaDoRegistro,
        maquina_id: formData.machine_id,
        data: formData.date,
        valor_medidor: formData.meter_value === '' ? null : formData.meter_value,
        responsavel: formData.responsible,
        is_interno: interno,
        fornecedor_id: formData.fornecedor_id || null,
        numero_recibo: formData.numero_recibo || null,
        tanque_cheio: !!formData.tanque_cheio,
        itens,
      };
      let { data, error, status } = await supabase.rpc(rpc, { payload: payloadAbastecimento });
      // PCT-36 (FRO-11): combustível diferente do cadastro da máquina pede confirmação
      if (error && String(error.message).includes('COMBUSTIVEL_DIVERGENTE')) {
        const aviso = String(error.message).replace(/^.*COMBUSTIVEL_DIVERGENTE:\s*/, '');
        if (!(await confirmar(aviso))) {
          throw new Error('Abastecimento não registrado: confira o combustível.');
        }
        ({ data, error, status } = await supabase.rpc(rpc, {
          payload: { ...payloadAbastecimento, confirmar_combustivel: true },
        }));
      }
      if (error) {
        // Sem sinal, sessão vencida ou servidor fora: guarda no aparelho com o mesmo id (reenvio seguro).
        if (activeTenantId && deveGuardarNaFila(Object.assign(error, { status }))) {
          fila.guardar({
            id: idAbastecimento,
            rpc,
            payload: payloadAbastecimento,
            maquina_nome:
              nomesMaquinas.find((m) => m.id === formData.machine_id)?.nome || 'Máquina',
          });
          return 'guardado' as const;
        }
        throw error;
      }
      if (data && data.success === false) {
        throw new Error(data.error || 'Erro ao registrar abastecimento');
      }
      return 'enviado' as const;
    },
    onSuccess: (_res: unknown, formData: any) => {
      queryClient.invalidateQueries({
        queryKey: ['fuel_logs', activeFarmId, activeTenantId, isGlobalMode],
      });
      queryClient.invalidateQueries({ queryKey: ['fleet_dashboard'] });
      queryClient.invalidateQueries({ queryKey: ['inventory_products'] });
      queryClient.invalidateQueries({ queryKey: ['movements'] });
      queryClient.invalidateQueries({ queryKey: ['report', 'contas-pagar'] });
      setIsModalOpen(false);
      if (_res === 'guardado') {
        toast(
          'Sem conexão: abastecimento guardado no aparelho. Será enviado quando o sinal voltar e o combustível baixa do tanque nessa hora.',
          { icon: '📶', duration: 7000 }
        );
        return;
      }
      toast.success(
        selectedLog
          ? 'Dados do abastecimento atualizados. Para corrigir litros ou combustível, exclua e lance de novo.'
          : formData?.is_interno !== false
            ? 'Abastecimento registrado e combustível baixado do tanque!'
            : formData?.conta_pagar
              ? formData.conta_pagar.a_vista
                ? 'Abastecimento registrado e pagamento lançado no Financeiro.'
                : 'Abastecimento registrado e conta a pagar do posto gerada no Financeiro.'
              : 'Abastecimento em posto registrado.'
      );
    },
    onError: (err: any) => {
      toast.error(`Não foi possível salvar o abastecimento: ${traduzErroEstoque(err.message)}`);
    },
  });

  const handleSubmit = async (formData: any) => {
    saveMutation.mutate(formData);
  };

  const handleExport = (format: 'csv' | 'excel' | 'pdf') => {
    const filteredData = logsWithPerformance.filter((l: any) => {
      const matchesSearch =
        (l.maquinas?.nome || '').toLowerCase().includes(searchTerm.toLowerCase()) ||
        (l.responsavel || '').toLowerCase().includes(searchTerm.toLowerCase());
      const matchesTab = activeTab === 'LOG' ? true : l.tipo_combustivel === 'Especial';

      const matchesStatus = passaFiltroConsumo(l.trecho?.status, filterValues.status);

      const matchesFuel =
        filterValues.fuelTypes.length === 0 || filterValues.fuelTypes.includes(l.tipo_combustivel);
      const matchesLiters = filterValues.maxLiters >= 1000 || l.litros <= filterValues.maxLiters;
      const matchesDate =
        (!filterValues.dateStart || new Date(l.data) >= new Date(filterValues.dateStart)) &&
        (!filterValues.dateEnd || new Date(l.data) <= new Date(filterValues.dateEnd));

      return (
        matchesSearch && matchesTab && matchesStatus && matchesFuel && matchesLiters && matchesDate
      );
    });

    const exportData = filteredData.map((item: any) => {
      const unidade = analisesConsumo.get(item.maquina_id)?.unidade || '';
      return {
        Data: item.data ? formatDateBR(item.data) : 'N/A',
        Maquina: item.maquinas?.nome || 'Ativo',
        Litros: item.litros,
        Tipo_Combustivel: item.tipo_combustivel,
        Valor_Total: item.valor_total,
        Responsavel: item.responsavel || '-',
        Medidor: item.valor_medidor || '-',
        Consumo: item.trecho
          ? `${item.trecho.consumo.toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} ${unidade}`
          : '',
        Situacao_Consumo: item.trecho
          ? ROTULO_STATUS_CONSUMO[item.trecho.status as StatusConsumo]
          : '',
      };
    });

    if (format === 'csv') {
      exportToCSV(exportData, 'log_abastecimento');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'log_abastecimento');
    } else if (format === 'pdf') {
      exportToPDF(exportData, 'log_abastecimento', 'Relatório de Abastecimento de Frota');
    }
  };

  const deleteMutation = useMutation({
    mutationFn: async (id: string) => {
      // O servidor devolve ao tanque o combustível que o abastecimento interno baixou.
      const { error } = await supabase.rpc('excluir_abastecimento', {
        p_id: id,
        p_tenant_id: activeTenantId,
      });
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({
        queryKey: ['fuel_logs', activeFarmId, activeTenantId, isGlobalMode],
      });
      queryClient.invalidateQueries({ queryKey: ['fleet_dashboard'] });
      queryClient.invalidateQueries({ queryKey: ['inventory_products'] });
      queryClient.invalidateQueries({ queryKey: ['movements'] });
      toast.success('Abastecimento excluído; o combustível voltou ao tanque.');
    },
    onError: (err: any) => {
      toast.error(`Não foi possível excluir o abastecimento: ${traduzErroEstoque(err.message)}`);
    },
  });

  const handleDelete = async (id: string) => {
    const isConfirmed = await confirm({
      title: 'Atenção',
      description:
        'Excluir este abastecimento? O combustível volta ao tanque e a conta a pagar em aberto é excluída. Não dá para desfazer.',
      confirmText: 'Confirmar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }
    deleteMutation.mutate(id);
  };

  const columns = [
    {
      header: 'Ativo / Equipamento',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span className="main-text" style={{ fontWeight: 800, color: '#1e293b' }}>
            {item.maquinas?.nome || 'Ativo'}
          </span>
          <span
            className="sub-meta"
            style={{ color: '#64748b', fontSize: '10px', fontWeight: 600 }}
          >
            ID: {item.maquina_id?.slice(0, 8).toUpperCase() || 'N/A'}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Data Abastecimento',
      accessor: (item: any) => (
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
          <span>{item.data ? formatDateBR(item.data) : 'N/A'}</span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Combustível',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span
            style={{
              fontSize: '12px',
              fontWeight: 700,
              color: '#475569',
              textTransform: 'uppercase',
            }}
          >
            {item.tipo_combustivel || 'Diesel'}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Volume (Litros)',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            justifyContent: 'center',
            alignItems: 'center',
            gap: '4px',
            fontWeight: 800,
            color: '#0f172a',
          }}
        >
          <Droplets size={14} color="#3b82f6" />
          <span>{item.litros} L</span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Custo Total BRL',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', gap: '4px' }}>
          <span style={{ fontSize: '12px', fontWeight: 900, color: '#059669' }}>
            {Number(item.valor_total).toLocaleString('pt-BR', {
              style: 'currency',
              currency: 'BRL',
            })}
          </span>
          <ResumoTitulo titulo={item.contas_pagar} />
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Desempenho de consumo',
      accessor: (item: any) => {
        const t = item.trecho;
        if (!t) {
          const est = estimativas.get(item.id);
          if (est !== undefined) {
            return (
              <div style={{ display: 'flex', justifyContent: 'center' }}>
                <span
                  className="status-pill pending"
                  title="Estimativa pelo intervalo entre duas leituras; o consumo exato exige tanque cheio."
                >
                  ≈ {est.toLocaleString('pt-BR', { maximumFractionDigits: 1 })}{' '}
                  {analisesConsumo.get(item.maquina_id)?.unidade || ''}
                </span>
              </div>
            );
          }
          return (
            <div style={{ display: 'flex', justifyContent: 'center' }}>
              <span
                className="status-pill pending"
                title="O consumo só é medido de um tanque cheio até o próximo, com a leitura do medidor."
              >
                Sem trecho fechado
              </span>
            </div>
          );
        }
        const unidade = analisesConsumo.get(item.maquina_id)?.unidade || '';
        return (
          <div style={{ display: 'flex', justifyContent: 'center' }}>
            <span
              className={`status-pill ${classePillConsumo(t.status)}`}
              title={descreverConsumo(t.consumo, t.referencia, t.desvio, unidade)}
            >
              {ROTULO_STATUS_CONSUMO[t.status as StatusConsumo]}
            </span>
          </div>
        );
      },
      align: 'center' as const,
    },
  ];

  // Painel de autonomia: média por trechos de tanque cheio a tanque cheio, na unidade da máquina.
  const autonomyAnalysis = useMemo(() => {
    if (!logs || logs.length === 0) {
      return [];
    }
    const grouped: Record<string, any> = {};
    logs.forEach((log: any) => {
      const id = log.maquina_id;
      if (!id) {
        return;
      }
      if (!grouped[id]) {
        const an = analisesConsumo.get(id);
        grouped[id] = {
          nome: log.maquinas?.nome || 'Desconhecido',
          unidade_medida: an?.usaKm ? 'km' : 'horas',
          litrosTotais: 0,
          custoTotal: 0,
          abastecimentos: 0,
          deltaMedidor: an?.distancia || 0,
          consumoReal: an?.media || 0,
        };
      }
      grouped[id].litrosTotais += Number(log.litros || 0);
      grouped[id].custoTotal += Number(log.valor_total || 0);
      grouped[id].abastecimentos += 1;
    });
    return Object.values(grouped).sort((a: any, b: any) => b.custoTotal - a.custoTotal);
  }, [logs, analisesConsumo]);

  return (
    <div className="fuel-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Máquina & Frota', href: '/frota/dashboard' },
              { label: 'Abastecimentos' },
            ]}
          />
          <h1 className="page-title">Abastecimentos</h1>
          <p className="page-subtitle">
            Consumo, análise de autonomia e controle rigoroso de custos energéticos.
          </p>
        </div>
        <div className="page-actions">
          <button className="glass-btn primary" onClick={() => setIsAnalysisOpen(true)}>
            <Zap size={18} />
            Consumo por máquina
          </button>
          {podeEscrever && (
            <button className="primary-btn" onClick={handleOpenCreate}>
              <Plus size={18} />
              NOVO REGISTRO
            </button>
          )}
        </div>
      </header>

      <style>{`
        .next-gen-kpi-grid {
          display: grid !important;
          grid-template-columns: repeat(4, 1fr) !important;
          gap: 20px !important;
          margin-bottom: 32px !important;
        }

        @media (max-width: 1024px) {
          .next-gen-kpi-grid {
            grid-template-columns: repeat(2, 1fr) !important;
          }
        }

        @media (max-width: 640px) {
          .next-gen-kpi-grid {
            grid-template-columns: 1fr !important;
          }
        }
      `}</style>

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
                  icon={Droplets}
                  color=""
                  periodLabel="Frota Ativa"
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
                change={stat.change || '---'}
                trend={stat.trend === 'up' || stat.trend === 'down' ? stat.trend : undefined}
                sparkline={stat.sparkline}
                periodLabel="Frota Ativa"
              />
            ))}
      </div>

      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          <button
            className={`tauze-tab-item ${activeTab === 'LOG' ? 'active' : ''}`}
            onClick={() => setActiveTab('LOG')}
          >
            Abastecimentos
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'ANALYSIS' ? 'active' : ''}`}
            onClick={() => setActiveTab('ANALYSIS')}
          >
            Análise por Ativo
          </button>
        </div>

        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Buscar por máquina, combustível ou responsável..."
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
                const menu = document.getElementById('export-menu-fuel');
                if (menu) {
                  menu.classList.toggle('active');
                }
              }}
            >
              <FileText size={20} />
            </button>
            <div id="export-menu-fuel" className="export-menu">
              <button
                onClick={() => {
                  handleExport('csv');
                  document.getElementById('export-menu-fuel')?.classList.remove('active');
                }}
              >
                Excel (.CSV)
              </button>
              <button
                onClick={() => {
                  handleExport('excel');
                  document.getElementById('export-menu-fuel')?.classList.remove('active');
                }}
              >
                Excel (.xlsx)
              </button>
              <button
                onClick={() => {
                  handleExport('pdf');
                  document.getElementById('export-menu-fuel')?.classList.remove('active');
                }}
              >
                PDF
              </button>
            </div>
          </div>
        </div>
      </div>

      <FuelFilterModal
        isOpen={showAdvancedFilters}
        onClose={() => setShowAdvancedFilters(false)}
        filters={filterValues}
        setFilters={setFilterValues}
      />

      {fila.total > 0 && (
        <PendenciasAparelho
          rotulo="abastecimento(s)"
          linhas={fila.itens.map((i) => ({
            id: i.id,
            titulo: `${i.registro.maquina_nome} · abastecimento`,
            detalhe: `${formatDateBR(String(i.registro.payload.data))} · ${(i.registro.payload.itens || []).reduce((s: number, x: any) => s + Number(x.quantidade || 0), 0).toLocaleString('pt-BR')} L`,
            guardadoEm: i.guardadoEm,
            recusado: i.situacao === 'RECUSADO',
            motivo: i.ultimoErro,
            tentativas: i.tentativas,
          }))}
          onReenviar={(id) => (id ? fila.reenviarUm(id) : fila.enviarTudo())}
          onDescartar={fila.descartar}
          onCorrigir={setCorrigindoId}
        />
      )}

      <div className="management-content">
        {activeTab === 'ANALYSIS' ? (
          <FuelAnalysisView
            logs={logs.filter((l) => {
              const matchesSearch =
                (l.maquinas?.nome || '').toLowerCase().includes(searchTerm.toLowerCase()) ||
                (l.responsavel || '').toLowerCase().includes(searchTerm.toLowerCase());
              return matchesSearch;
            })}
          />
        ) : (
          <ModernTable
            emptyState={
              <EmptyState
                title="Nenhum abastecimento encontrado"
                description="Não há registros de abastecimento que correspondam à sua busca."
                actionLabel={podeEscrever ? 'Novo Registro' : undefined}
                onAction={podeEscrever ? handleOpenCreate : undefined}
                icon={Fuel}
              />
            }
            data={logsWithPerformance.filter((l) => {
              const matchesSearch =
                (l.maquinas?.nome || '').toLowerCase().includes(searchTerm.toLowerCase()) ||
                (l.responsavel || '').toLowerCase().includes(searchTerm.toLowerCase());

              const matchesStatus = passaFiltroConsumo(l.trecho?.status, filterValues.status);

              const matchesFuel =
                filterValues.fuelTypes.length === 0 ||
                filterValues.fuelTypes.includes(l.tipo_combustivel);
              const matchesLiters =
                filterValues.maxLiters >= 1000 || l.litros <= filterValues.maxLiters;
              const matchesDate =
                (!filterValues.dateStart || new Date(l.data) >= new Date(filterValues.dateStart)) &&
                (!filterValues.dateEnd || new Date(l.data) <= new Date(filterValues.dateEnd));

              return matchesSearch && matchesStatus && matchesFuel && matchesLiters && matchesDate;
            })}
            columns={columns}
            loading={loading}
            hideHeader={true}
            searchPlaceholder="Filtrar abastecimentos..."
            actions={(item) => (
              <div className="modern-actions">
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
        )}
      </div>

      <CorrigirAbastecimentoGuardado
        key={corrigindoId || 'nenhum'}
        item={fila.itens.find((i) => i.id === corrigindoId) || null}
        onClose={() => setCorrigindoId(null)}
        onSalvar={async (registro) => {
          fila.guardar(registro);
          await fila.reenviarUm(registro.id);
          setCorrigindoId(null);
        }}
      />

      <FuelForm
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        actionId={formActionId}
        onSubmit={handleSubmit}
        initialData={selectedLog}
      />

      <SidePanel
        size="large"
        isOpen={isAnalysisOpen}
        onClose={() => setIsAnalysisOpen(false)}
        onSubmit={(e) => {
          e.preventDefault();
          setIsAnalysisOpen(false);
        }}
        title="Análise de Autonomia"
        subtitle="Performance energética por ativo da frota"
        icon={TrendingUp}
        submitLabel="Fechar Relatório"
        hideSubmit={true}
      >
        <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
          {autonomyAnalysis.length === 0 ? (
            <EmptyState
              title="Histórico de consumo insuficiente"
              description="Para calcular o consumo real (L/h ou km/L), registre ao menos dois abastecimentos de tanque cheio com a leitura do horímetro ou hodômetro."
              icon={Fuel}
              actionLabel={podeEscrever ? 'Registrar Abastecimento' : undefined}
              onAction={podeEscrever ? handleOpenCreate : undefined}
            />
          ) : (
            <>
              {/* Executive Summary */}
              <div
                style={{
                  display: 'grid',
                  gridTemplateColumns: '1fr 1fr 1fr',
                  gap: '16px',
                  marginBottom: '24px',
                }}
              >
                <div
                  style={{
                    padding: '16px',
                    background: 'hsl(var(--bg-main))',
                    borderRadius: '12px',
                    border: '1px solid hsl(var(--border))',
                  }}
                >
                  <span
                    style={{
                      fontSize: '11px',
                      fontWeight: 700,
                      color: 'hsl(var(--text-muted))',
                      textTransform: 'uppercase',
                      display: 'flex',
                      alignItems: 'center',
                      gap: '4px',
                    }}
                  >
                    <DollarSign size={12} /> Gasto Total Frota
                  </span>
                  <div
                    style={{
                      fontSize: '20px',
                      fontWeight: 800,
                      marginTop: '8px',
                      color: '#ef4444',
                    }}
                  >
                    {autonomyAnalysis
                      .reduce((acc, curr) => acc + curr.custoTotal, 0)
                      .toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}
                  </div>
                </div>
                <div
                  style={{
                    padding: '16px',
                    background: 'hsl(var(--bg-main))',
                    borderRadius: '12px',
                    border: '1px solid hsl(var(--border))',
                  }}
                >
                  <span
                    style={{
                      fontSize: '11px',
                      fontWeight: 700,
                      color: 'hsl(var(--text-muted))',
                      textTransform: 'uppercase',
                      display: 'flex',
                      alignItems: 'center',
                      gap: '4px',
                    }}
                  >
                    <Droplets size={12} /> Volume Queimado
                  </span>
                  <div
                    style={{
                      fontSize: '20px',
                      fontWeight: 800,
                      marginTop: '8px',
                      color: '#3b82f6',
                    }}
                  >
                    {autonomyAnalysis
                      .reduce((acc, curr) => acc + curr.litrosTotais, 0)
                      .toLocaleString()}{' '}
                    L
                  </div>
                </div>
                <div
                  style={{
                    padding: '16px',
                    background: 'rgba(239, 68, 68, 0.05)',
                    borderRadius: '12px',
                    border: '1px solid rgba(239, 68, 68, 0.2)',
                  }}
                >
                  <span
                    style={{
                      fontSize: '11px',
                      fontWeight: 700,
                      color: '#ef4444',
                      textTransform: 'uppercase',
                      display: 'flex',
                      alignItems: 'center',
                      gap: '4px',
                    }}
                  >
                    <TrendingDown size={12} /> Top Despesa
                  </span>
                  <div
                    style={{
                      fontSize: '16px',
                      fontWeight: 800,
                      marginTop: '8px',
                      color: '#1e293b',
                    }}
                  >
                    {autonomyAnalysis[0]?.nome}
                  </div>
                </div>
              </div>

              {/* Ranking Grid */}
              <div style={{ display: 'grid', gridTemplateColumns: '1fr', gap: '16px' }}>
                {autonomyAnalysis.map((m: any, index: number) => {
                  const isGargalo = index < 2 && m.custoTotal > 0;
                  return (
                    <div
                      key={index}
                      style={{
                        background: 'hsl(var(--bg-main)/0.5)',
                        padding: '20px',
                        borderRadius: '16px',
                        border: `1px solid ${isGargalo ? '#ef4444' : 'hsl(var(--border))'}`,
                        position: 'relative',
                        overflow: 'hidden',
                      }}
                    >
                      {isGargalo && (
                        <div
                          style={{
                            position: 'absolute',
                            top: 0,
                            left: 0,
                            width: '4px',
                            height: '100%',
                            background: '#ef4444',
                          }}
                        />
                      )}

                      <div
                        style={{
                          display: 'flex',
                          justifyContent: 'space-between',
                          marginBottom: '16px',
                          paddingLeft: isGargalo ? '12px' : '0',
                        }}
                      >
                        <div>
                          <span
                            style={{
                              fontWeight: 800,
                              fontSize: '16px',
                              display: 'flex',
                              alignItems: 'center',
                              gap: '8px',
                            }}
                          >
                            {m.nome}
                            {isGargalo && (
                              <span
                                style={{
                                  fontSize: '10px',
                                  background: '#ef4444',
                                  color: 'white',
                                  padding: '2px 6px',
                                  borderRadius: '12px',
                                }}
                              >
                                MAIOR GASTO
                              </span>
                            )}
                          </span>
                        </div>
                        <div style={{ textAlign: 'right' }}>
                          <span
                            style={{
                              fontSize: '20px',
                              fontWeight: 900,
                              color: isGargalo ? '#ef4444' : '#1e293b',
                            }}
                          >
                            {m.consumoReal > 0 ? m.consumoReal.toFixed(1) : '---'}{' '}
                            <span
                              style={{
                                fontSize: '12px',
                                fontWeight: 600,
                                color: 'hsl(var(--text-muted))',
                              }}
                            >
                              {m.unidade_medida === 'horas' ? 'L/h' : 'km/L'}
                            </span>
                          </span>
                        </div>
                      </div>

                      <div
                        style={{
                          display: 'grid',
                          gridTemplateColumns: 'repeat(4, 1fr)',
                          gap: '12px',
                          background: 'hsl(var(--bg-main))',
                          padding: '12px',
                          borderRadius: '8px',
                        }}
                      >
                        <div>
                          <label
                            style={{
                              display: 'block',
                              fontSize: '10px',
                              color: 'hsl(var(--text-muted))',
                              fontWeight: 700,
                              textTransform: 'uppercase',
                            }}
                          >
                            Trabalho (Período)
                          </label>
                          <span style={{ fontWeight: 700, color: '#3b82f6' }}>
                            {m.deltaMedidor > 0 ? m.deltaMedidor : '---'}{' '}
                            {m.unidade_medida === 'horas' ? 'h' : 'km'}
                          </span>
                        </div>
                        <div>
                          <label
                            style={{
                              display: 'block',
                              fontSize: '10px',
                              color: 'hsl(var(--text-muted))',
                              fontWeight: 700,
                              textTransform: 'uppercase',
                            }}
                          >
                            Volume
                          </label>
                          <span style={{ fontWeight: 700, color: '#1e293b' }}>
                            {m.litrosTotais.toLocaleString()} L
                          </span>
                        </div>
                        <div>
                          <label
                            style={{
                              display: 'block',
                              fontSize: '10px',
                              color: 'hsl(var(--text-muted))',
                              fontWeight: 700,
                              textTransform: 'uppercase',
                            }}
                          >
                            Custo Total
                          </label>
                          <span style={{ fontWeight: 700, color: '#ef4444' }}>
                            {m.custoTotal.toLocaleString('pt-BR', {
                              style: 'currency',
                              currency: 'BRL',
                            })}
                          </span>
                        </div>
                        <div>
                          <label
                            style={{
                              display: 'block',
                              fontSize: '10px',
                              color: 'hsl(var(--text-muted))',
                              fontWeight: 700,
                              textTransform: 'uppercase',
                            }}
                          >
                            Abastecimentos
                          </label>
                          <span style={{ fontWeight: 700, color: '#1e293b' }}>
                            {m.abastecimentos}
                          </span>
                        </div>
                      </div>
                    </div>
                  );
                })}
              </div>
            </>
          )}
        </div>
      </SidePanel>
    </div>
  );
};
