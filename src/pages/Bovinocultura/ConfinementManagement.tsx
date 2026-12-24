import { mensagemErro } from '../../lib/mensagemErro';
import { concordar, quantos } from '../../lib/concordar';
import React, { useState, useMemo, useEffect } from 'react';
import { usePersistentState } from '../../hooks/usePersistentState';
import { useDebounce } from '../../hooks/useDebounce';

import { useSearchParams } from 'react-router-dom';
import {
  Building2,
  Plus,
  Search,
  Filter,
  TrendingUp,
  Beef,
  Scale,
  Activity,
  History,
  Edit3,
  Trash2,
  FileText,
  LayoutGrid,
  List as ListIcon,
  Calendar,
  LogOut,
} from 'lucide-react';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { HistoryModal } from '../../components/Modals/HistoryModal';
import { supabase } from '../../lib/supabase';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useParametrosPecuaria } from '../../hooks/useParametrosPecuaria';
import { planoParaServidor } from '../../components/Forms/ConfinementExtras';
import { useReportData } from '../../hooks/useReportData';
import { ConfinementForm } from '../../components/Forms/ConfinementForm';
import { usePermissions } from '../../hooks/usePermissions';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { CheckOutModal } from './components/CheckOutModal';
import { ConfinementFilterModal } from './components/ConfinementFilterModal';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { useViewMode } from '../../hooks/useViewMode';
import toast from 'react-hot-toast';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useConfirm } from '../../contexts/ConfirmContext';
import { useCepea } from '../../contexts/CepeaContext';
import { useFonteMercado } from '../../hooks/useMercado';
import { hasDraftForKey } from '../../hooks/useFormDraft';
import { parseLocalDate } from '../../utils/zootecnia';
import { fetchAllRows } from '../../utils/supabasePaging';
import { fichaParaItens, type FichaCiclo } from './utils/fichaCiclo';

// Datas 'YYYY-MM-DD' como dia local: new Date('YYYY-MM-DD') é UTC e exibia 1 dia a menos em GMT-3.
const fmtData = (value?: string | null) =>
  parseLocalDate(value)?.toLocaleDateString('pt-BR') ?? 'N/A';

// Fase operacional única (tabela, cards, filtro e exportação usavam regras diferentes).
// Encerrado vence tudo; depois adaptação (primeiros 15 dias), terminação (> 90% do DOF)
// e engorda.
// CONF-05: os limites (15 dias / 90%) são os padrões; a fazenda ajusta em Configurações > Bovinocultura.
const faseDoCurral = (
  p: { status?: string; dof?: number; progress?: number | null },
  limites: { diasAdaptacao: number; pctTerminacao: number } = {
    diasAdaptacao: 15,
    pctTerminacao: 90,
  }
) => {
  if (p.status === 'archived') {
    return { label: 'Encerrado', pill: 'stopped', border: 'danger-badge' };
  }
  if (p.dof !== undefined && p.dof <= limites.diasAdaptacao) {
    return { label: 'Adaptação', pill: 'pending', border: 'pending' };
  }
  if ((p.progress ?? 0) > limites.pctTerminacao) {
    return { label: 'Terminação', pill: 'warning-badge', border: 'warning-badge' };
  }
  return { label: 'Engorda', pill: 'active', border: 'active' };
};

// Traduz erros crus do Postgres/PostgREST (a tela mostrava "value ... is out of range
// for type integer" e nomes de constraint) para mensagens que o usuário entende.
const traduzirErroBanco = (err: any): string => {
  const msg = mensagemErro(err, '');
  if (err?.code === '22003' || /out of range/i.test(msg)) {
    return 'Algum valor numérico está fora do limite permitido. Confira capacidade, peso e DOF.';
  }
  if (err?.code === '23505' || /duplicate key/i.test(msg)) {
    if (/lote_ativo/.test(msg)) {
      return 'Este lote já está confinado em outro curral ativo.';
    }
    return 'Já existe um curral ativo com este nome nesta fazenda.';
  }
  if (err?.code === '23514' || /check constraint/i.test(msg)) {
    return 'Algum dado está fora dos limites permitidos. Confira os valores informados.';
  }
  if (err?.code === '42501' || /row-level security/i.test(msg)) {
    return 'Você não tem permissão para esta operação.';
  }
  return msg || 'Erro inesperado ao salvar.';
};

// Colunas que podem não existir ainda no banco (migration 20260908100000). Se não
// existirem, o app grava sem elas e avisa, em vez de falhar o ciclo inteiro.
interface ConfinementLot {
  id: string;
  nome_curral: string;
  status: string;
  capacidade_animais?: number;
  /** Animais vivos do lote (ou, sem animal cadastrado, a capacidade informada). */
  animais_base?: number | null;
  animais_reais?: number | null;
  animais_estimados?: boolean;
  data_inicio?: string;
  dof?: number;
  dof_alvo?: number;
  progress?: number;
  projectedWeight?: number;
  cpd?: number;
  cpdOrigem?: 'lote' | 'unidade' | null;
  gmdOrigem?: 'lote' | 'meta' | 'rebanho' | null;
  custoAcumulado?: number | null;
  diasAtraso?: number;
  gmd_realizado?: number | null;
  arrobas_produzidas?: number | null;
  /** CONF-03: entradas, mortes e saídas do ciclo (gravadas no check-in e no encerramento). */
  cabecas_entrada?: number | null;
  cabecas_saida?: number | null;
  mortes?: number | null;
  mortalidade_pct?: number | null;
  lotes?: { nome: string };
  tenant_id?: string;
  fazenda_id?: string;
  [key: string]: unknown;
}

// Cabeças exibidas: animais vivos reais do lote; a capacidade do check-in é só o plano.
const cabecasDe = (p: { animais_base?: number | null; capacidade_animais?: number | null }) =>
  p.animais_base ?? p.capacidade_animais ?? 0;

// CONF-03: texto de cabeças com entradas e mortes quando o ciclo guarda a contagem de entrada.
const cabecasTexto = (p: ConfinementLot): string => {
  const entrada = p.cabecas_entrada;
  // LIVE-28: avisa quando há mais animais vivos do que a capacidade do curral.
  const capacidade = Number(p.capacidade_animais) || 0;
  const excesso =
    p.animais_base !== null &&
    p.animais_base !== undefined &&
    capacidade > 0 &&
    p.animais_base > capacidade
      ? ` · acima da capacidade (${capacidade})`
      : '';
  if (entrada === null || entrada === undefined) {
    return `${cabecasDe(p)} cab.${excesso}`;
  }
  // Ciclo sem contagem de entrada registrada (0) mas com animais vivos: "0 entraram" confundia.
  if (
    Number(entrada) === 0 &&
    cabecasDe(p) > 0 &&
    p.animais_base !== null &&
    p.animais_base !== undefined
  ) {
    return `${cabecasDe(p)} cab. (entrada não registrada)${excesso}`;
  }
  const mortes = Number(p.mortes ?? 0);
  const pct =
    p.mortalidade_pct !== null && p.mortalidade_pct !== undefined
      ? ` (${Number(p.mortalidade_pct).toFixed(1).replace('.', ',')}%)`
      : '';
  const mortesTxt = `${mortes} ${mortes === 1 ? 'morte' : 'mortes'}${pct}`;
  const arquivado = p.animais_base === null || p.animais_base === undefined;
  if (arquivado && p.cabecas_saida !== null && p.cabecas_saida !== undefined) {
    return `${entrada} entraram · ${mortesTxt} · ${p.cabecas_saida} saíram`;
  }
  return `${cabecasDe(p)} cab. (${entrada} entraram · ${mortesTxt})${excesso}`;
};

export const ConfinementManagement: React.FC = () => {
  const { confirm } = useConfirm();
  const { can } = usePermissions();
  const { live: cepea } = useCepea();
  const fonteMercado = useFonteMercado();
  const {
    activeFarm,
    activeFarmId,
    activeTenantId,
    applyFarmFilter,
    canCreate,
    insertPayload,
    isGlobalMode,
  } = useFarmFilter();
  const queryClient = useQueryClient();
  const { diasAdaptacao, pctTerminacao } = useParametrosPecuaria();
  const limitesFase = useMemo(
    () => ({ diasAdaptacao, pctTerminacao }),
    [diasAdaptacao, pctTerminacao]
  );
  const [searchTerm, setSearchTerm] = useState('');

  const [searchParams, setSearchParams] = useSearchParams();
  const activeTab = (searchParams.get('tab') as 'ATIVOS' | 'HISTORICO') || 'ATIVOS';
  const setActiveTab = (tab: string) => {
    setPage(1);
    setSearchParams(
      (prev) => {
        const n = new URLSearchParams(prev);
        n.set('tab', tab);
        return n;
      },
      { replace: true }
    );
  };
  const [isHistoryModalOpen, setIsHistoryModalOpen] = useState(false);
  const [historyItems, setHistoryItems] = useState<any[]>([]);
  const [historyLoading, setHistoryLoading] = useState(false);
  const [viewMode, setViewMode] = useViewMode('pecuaria-confinamento', 'grid');
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [selectedPen, setSelectedPen] = useState<any>(null);
  const [isEditMode, setIsEditMode] = useState(false);
  const [formActionId, setFormActionId] = useState<number>(0);
  const [checkOutPens, setCheckOutPens] = useState<any[]>([]);
  const isCheckOutModalOpen = checkOutPens.length > 0;

  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'ConfinementManagement_showAdvancedFilters',
    false
  );
  const [filterValues, setFilterValues] = useState({
    status: 'all',
    minDOF: 0,
    maxDOF: 180,
    minWeight: 0,
    maxWeight: 800,
    maxCPD: 30,
    onlyActive: true,
  });
  const [page, setPage] = useState(1);
  // CONF-07: página de exibição (12 por vez); a busca, a fase e as faixas valem para TODOS os currais da aba.
  const pageSize = 12;
  const LIMITE_CURRAIS_CARGA = 500;

  // Auto-reabrir: restaura formulário se existe rascunho (usuário navegou sem cancelar)
  useEffect(() => {
    if (!activeTenantId || isModalOpen) {
      return;
    }
    if (hasDraftForKey(`confinement_form_${activeTenantId}`)) {
      // eslint-disable-next-line react-hooks/set-state-in-effect
      setIsModalOpen(true);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId]);

  const debouncedSearchTerm = useDebounce(searchTerm, 300);

  const {
    data: rawConfinements,
    stats,
    loading,
    error,
    refresh,
  } = useReportData('confinamento', {
    page: 1,
    pageSize: LIMITE_CURRAIS_CARGA,
    filters: { tab: activeTab },
  });

  const confinements = (rawConfinements || []) as unknown as ConfinementLot[];

  // Grava (insert ou update) tolerando a ausência das colunas opcionais.
  const gravarCurral = async (payload: any, editId?: string) => {
    const run = (p: any) =>
      editId
        ? supabase.from('confinamento').update(p).eq('id', editId).eq('tenant_id', activeTenantId)
        : supabase.from('confinamento').insert([p]);
    const { error } = await run(payload);
    if (error) {
      throw new Error(traduzirErroBanco(error));
    }
  };

  const fecharFormulario = () => {
    setIsModalOpen(false);
    setSelectedPen(null);
    setIsEditMode(false);
  };

  const handleOpenNew = () => {
    setSelectedPen(null);
    setIsEditMode(false);
    setIsModalOpen(true);
  };

  const addPenMutation = useMutation({
    // CONF-06: ciclo, saída do pasto (com histórico) e zerar o pasto na mesma transação do servidor.
    mutationFn: async ({ payload, removerDoPasto }: { payload: any; removerDoPasto: boolean }) => {
      const { error } = await supabase.rpc('iniciar_ciclo_confinamento', {
        p_tenant_id: activeTenantId,
        p_dados: payload,
        p_remover_do_pasto: removerDoPasto,
      });
      if (error) {
        throw new Error(error.message);
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['report'] });
      fecharFormulario();
      toast.success('✅ Entrada no confinamento registrada!');
    },
    // Sem onError: o formulário já exibe o erro (antes saíam dois toasts, um deles cru).
  });

  const handleAddPen = async (data: any) => {
    // Se o form trouxer a fazenda (herdada do lote), usamos ela. Em edição vale a
    // fazenda do próprio curral; senão usamos o filtro ativo.
    const targetFarmId =
      data.fazenda_id || (isEditMode ? selectedPen?.fazenda_id : null) || activeFarmId;

    // Validate UUID format manually just in case
    const uuidRegex = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
    if (!targetFarmId || !uuidRegex.test(targetFarmId)) {
      throw new Error(
        '⚠️ Você precisa selecionar um Lote ou estar em uma Fazenda específica para realizar o check-in.'
      );
    }

    const nomeCurral = String(data.nome_curral || '').trim();
    // Escapa curingas do ilike (% _ \) para comparar o nome literalmente, sem diferenciar maiúsculas.
    const nomeLike = nomeCurral.replace(/[\\%_]/g, (ch) => `\\${ch}`);
    const editId: string | undefined = isEditMode ? selectedPen?.id : undefined;

    // Duplicidade de nome e de lote ativo, também na edição (ignorando o próprio curral).
    // Excluídos (deleted_at) e encerrados não contam.
    let nomeQuery = supabase
      .from('confinamento')
      .select('id')
      .eq('tenant_id', activeTenantId)
      .eq('fazenda_id', targetFarmId)
      .ilike('nome_curral', nomeLike)
      .neq('status', 'archived')
      .is('deleted_at', null);
    if (editId) {
      nomeQuery = nomeQuery.neq('id', editId);
    }
    const { data: existing, error: checkError } = await nomeQuery.limit(1);
    if (checkError) {
      throw new Error(`Falha na validação: ${checkError.message}`);
    }
    if (existing && existing.length > 0) {
      throw new Error('Já existe um curral ativo com este nome nesta fazenda.');
    }

    if (data.lote_id) {
      let loteQuery = supabase
        .from('confinamento')
        .select('id, nome_curral')
        .eq('tenant_id', activeTenantId)
        .eq('lote_id', data.lote_id)
        .neq('status', 'archived')
        .is('deleted_at', null);
      if (editId) {
        loteQuery = loteQuery.neq('id', editId);
      }
      const { data: activeForLote, error: loteCheckError } = await loteQuery.limit(1);
      if (loteCheckError) {
        throw new Error(`Falha na validação: ${loteCheckError.message}`);
      }
      if (activeForLote && activeForLote.length > 0) {
        throw new Error(`Este lote já está confinado no curral "${activeForLote[0].nome_curral}".`);
      }
    }

    // Animais do lote que estão alocados em PASTO: confinados, deixam de ocupar o pasto (senão
    // a lotação do pasto e o confinamento contam os mesmos animais duas vezes).
    let idsEmPasto: string[] = [];
    if (data.lote_id && !editId) {
      const comPasto = await fetchAllRows<{ id: string }>(
        (from, to) =>
          supabase
            .from('animais')
            .select('id')
            .eq('tenant_id', activeTenantId)
            .eq('lote_id', data.lote_id)
            .is('deleted_at', null)
            .in('status', ['ATIVO', 'QUARENTENA'])
            .not('pasto_id', 'is', null)
            .order('id')
            .range(from, to) as any
      ).catch((e: any) => {
        throw new Error(`Falha ao verificar os animais em pasto: ${e.message}`);
      });
      idsEmPasto = comPasto.map((a) => a.id);
      if (idsEmPasto.length > 0) {
        const ok = await confirm({
          title: 'Animais alocados em pasto',
          description: concordar(
            `${idsEmPasto.length} animal(is) deste lote estão alocados em pasto. Ao confinar, eles serão removidos da lotação do pasto. Continuar?`
          ),
          confirmText: 'Remover do pasto e confinar',
          cancelText: 'Cancelar',
          variant: 'danger',
        });
        if (!ok) {
          throw new Error('Check-in cancelado: os animais continuam alocados em pasto.');
        }
      }
    }

    const gmdProjetado = parseFloat(String(data.gmd_projetado ?? '').replace(',', '.'));
    const payload = {
      nome_curral: nomeCurral,
      capacidade_animais: parseInt(data.capacidade_animais),
      peso_entrada: data.peso_entrada ? parseFloat(data.peso_entrada) : null,
      dof_alvo: parseInt(data.dof_alvo),
      data_inicio: data.data_inicio,
      lote_id: data.lote_id || null,
      categoria: data.categoria || null,
      gmd_projetado: Number.isFinite(gmdProjetado) ? gmdProjetado : null,
      observacoes: String(data.observacoes || '').trim() || null,
      ...(data.curral_id ? { curral_id: data.curral_id } : {}),
      ...(planoParaServidor(data.plano_dietas)
        ? { plano_dietas: planoParaServidor(data.plano_dietas) }
        : {}),
      ...insertPayload,
      fazenda_id: targetFarmId, // Garantindo o targetFarmId validado
      especie_id: 'bovino',
      aptidao_id: 'corte',
    };

    if (editId) {
      await gravarCurral(payload, editId);
      queryClient.invalidateQueries({ queryKey: ['report'] });
      fecharFormulario();
      refresh();
      toast.success('✅ Curral atualizado com sucesso!');
    } else {
      await addPenMutation.mutateAsync({ payload, removerDoPasto: idsEmPasto.length > 0 });
    }
  };

  // Carência de abate vigente no lote (regra ÚNICA do banco: RPC get_animais_em_carencia, a mesma
  // do romaneio). Sem catch silencioso: se a consulta falhar o check-out NÃO prossegue "liberado".
  const verificarCarenciaDoLote = async (loteId: string, dataFim: string) => {
    const rows = await fetchAllRows<{ lote_id: string | null; liberacao: string }>(
      (from, to) =>
        supabase
          .rpc('get_animais_em_carencia', { p_tenant_id: activeTenantId, p_fazenda_id: null })
          .range(from, to) as any
    );
    const doLote = rows.filter((r) => r.lote_id === loteId && r.liberacao >= dataFim);
    const liberacao = doLote.reduce<string | null>(
      (maior, r) => (!maior || r.liberacao > maior ? r.liberacao : maior),
      null
    );
    return { bloqueados: doLote.length, liberacao };
  };

  // Encerramento do ciclo numa transação no servidor (RPC encerrar_ciclo_confinamento):
  // valida data/peso/GTA, BLOQUEIA abate com animal em carência, encerra o curral e, no destino
  // Recria/Pasto, leva o lote (animais vivos) para o pasto escolhido. Não existe mais pesagem "estimada" por
  // animal: o peso médio de saída fica no ciclo e as pesagens individuais vêm da tela de Pesagem.
  const checkOutMutation = useMutation({
    mutationFn: async (data: any) => {
      const { data: res, error } = await supabase.rpc('encerrar_ciclo_confinamento', {
        p_id: data.id,
        p_tenant_id: activeTenantId,
        p_data_fim: data.data_fim,
        p_peso_final: data.peso_final,
        p_destino: data.destino,
        // PCT-15 (CONF-01): GMD, dias, @ e custo do ciclo são calculados no servidor; nada disso é enviado.
        p_gta: data.gta,
        p_liberar_animais: data.destino === 'PASTO',
        // CONF-04: o lote vai inteiro para o pasto escolhido
        ...(data.pasto_id ? { p_pasto_id: data.pasto_id } : {}),
      });
      if (error) {
        throw new Error(traduzirErroBanco(error));
      }
      return { liberados: Number((res as any)?.animais_liberados || 0) };
    },
    // O painel de check-out continua aberto para mostrar a tela de conclusão e é
    // fechado pelo usuário (antes fechava na hora e a tela de sucesso nunca aparecia).
    onSuccess: (r) => {
      queryClient.invalidateQueries({ queryKey: ['report'] });
      toast.success(
        r?.liberados
          ? concordar(
              `✅ Curral encerrado. ${r.liberados} animal(is) no pasto escolhido, no mesmo lote.`
            )
          : '✅ Lote fechado com sucesso!'
      );
    },
    onError: (err: any) => {
      toast.error(`❌ Erro ao realizar check-out: ${mensagemErro(err)}`);
    },
  });

  const handleCheckOut = async (data: any) => {
    return checkOutMutation.mutateAsync(data);
  };

  const handleViewDetails = async (pen: any) => {
    setIsHistoryModalOpen(true);
    setHistoryLoading(true);
    setHistoryItems([]);
    try {
      const { data, error } = await supabase.rpc('get_confinamento_ficha', { p_id: pen.id });
      if (error) {
        throw error;
      }
      setHistoryItems(
        fichaParaItens(data as FichaCiclo, pen, {
          preco: cepea?.valorNum && cepea.valorNum > 0 ? cepea.valorNum : null,
          fonte: fonteMercado.rotuloCurto,
        })
      );
    } catch (err) {
      console.error('Ficha do ciclo', err);
      toast.error('Não foi possível carregar a ficha do ciclo.');
      setIsHistoryModalOpen(false);
    } finally {
      setHistoryLoading(false);
    }
  };

  const handleOpenEdit = (item: any) => {
    setSelectedPen(item);
    setIsEditMode(true);
    setIsModalOpen(true);
  };

  const filteredConfinements = useMemo(() => {
    // Busca por curral OU lote, sempre com o mesmo termo (o debounced). Antes o
    // memo ignorava o debounced nas dependências: a 1ª tecla não filtrava nada e
    // o filtro de lote ficava sempre um termo atrasado.
    const termo = debouncedSearchTerm.trim().toLowerCase();
    return confinements.filter((p) => {
      const matchesSearch =
        !termo ||
        (p.nome_curral || '').toLowerCase().includes(termo) ||
        (p.lotes?.nome || '').toLowerCase().includes(termo);
      const matchesTab = activeTab === 'ATIVOS' ? p.status !== 'archived' : p.status === 'archived';

      // Mesma regra de fase mostrada na tela (faseDoCurral): o filtro e o selo
      // não podem discordar (antes "Adaptação" caía em Engorda e o encerrado
      // contava como "pronto para saída").
      const fase = faseDoCurral(p, limitesFase).label;
      const matchesStatus =
        filterValues.status === 'all' ||
        (filterValues.status === 'ADAPTACAO' && fase === 'Adaptação') ||
        (filterValues.status === 'ENGORDA' && fase === 'Engorda') ||
        (filterValues.status === 'TERMINACAO' && fase === 'Terminação') ||
        (filterValues.status === 'CHECKOUT' && p.status !== 'archived' && (p.progress ?? 0) >= 98);

      // Mínimo sempre vale; o máximo só filtra quando não está no teto do controle
      // (antes, com o máximo no teto, o mínimo era ignorado junto).
      const dof = p.dof ?? 0;
      const matchesDOF =
        dof >= filterValues.minDOF && (filterValues.maxDOF >= 180 || dof <= filterValues.maxDOF);
      const peso = p.projectedWeight || 0;
      const matchesWeight =
        peso >= filterValues.minWeight &&
        (filterValues.maxWeight >= 800 || peso <= filterValues.maxWeight);
      const matchesCPD = filterValues.maxCPD >= 30 || (p.cpd || 0) <= filterValues.maxCPD;
      const matchesActive =
        activeTab === 'HISTORICO' ? true : !filterValues.onlyActive || p.status !== 'archived';

      return (
        matchesSearch &&
        matchesTab &&
        matchesStatus &&
        matchesDOF &&
        matchesWeight &&
        matchesCPD &&
        matchesActive
      );
    });
  }, [confinements, debouncedSearchTerm, activeTab, filterValues, limitesFase]);

  const handleExport = (format: 'csv' | 'excel' | 'pdf') => {
    // Exporta todos os currais que passam pela busca e pelos filtros, não só a página exibida.
    const exportData = filteredConfinements.map((item) => ({
      Curral: item.nome_curral,
      Lote: item.lotes?.nome || 'N/A',
      Data_Inicio: fmtData(item.data_inicio),
      Animais: cabecasDe(item),
      DOF_Atual: item.dof || 0,
      DOF_Alvo: item.dof_alvo || 0,
      Progresso: `${Math.round(item.progress || 0)}%`,
      Peso_Projetado: `${(item.projectedWeight || 0).toFixed(1).replace('.', ',')}kg`,
      CPD: `R$ ${(item.cpd || 0).toFixed(2).replace('.', ',')}`,
      Status: faseDoCurral(item, limitesFase).label,
    }));

    if (format === 'csv') {
      exportToCSV(exportData, 'confinamento_pecuaria');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'confinamento_pecuaria');
    } else if (format === 'pdf') {
      exportToPDF(exportData, 'confinamento_pecuaria', 'Relatório de Performance - Confinamento');
    }
  };

  const totalPaginas = Math.max(1, Math.ceil(filteredConfinements.length / pageSize));
  const paginaAtual = Math.min(page, totalPaginas);
  const confinementsDaPagina = useMemo(
    () => filteredConfinements.slice((paginaAtual - 1) * pageSize, paginaAtual * pageSize),
    [filteredConfinements, paginaAtual]
  );

  const tableColumns = useMemo(
    () => [
      {
        header: 'Curral / Código',
        accessor: (item: any) => (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
            <span className="main-text" style={{ fontWeight: 800, color: 'hsl(var(--text-main))' }}>
              {item.nome_curral}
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
        header: 'Lote Ativo',
        accessor: (item: any) => (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
            <span style={{ fontSize: '12px', fontWeight: 600, color: 'hsl(var(--text-main))' }}>
              {item.lotes?.nome || 'Sem Lote'}
            </span>
            <span
              className="sub-meta"
              style={{
                color: '#94a3b8',
                fontSize: '9px',
                fontWeight: 700,
              }}
            >
              Confinamento
            </span>
          </div>
        ),
        align: 'left' as const,
      },
      {
        header: 'Início do Ciclo',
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
            <span>{fmtData(item.data_inicio)}</span>
          </div>
        ),
        align: 'center' as const,
      },
      {
        header: 'Ocupação Curral',
        accessor: (item: any) => (
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
              gap: '6px',
              color: 'hsl(var(--text-main))',
              fontWeight: 800,
            }}
          >
            <Beef size={14} color="#10b981" />
            <span>{cabecasTexto(item as ConfinementLot)}</span>
          </div>
        ),
        align: 'center' as const,
      },
      {
        header: 'Dias de cocho',
        accessor: (item: any) => (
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
              <span>
                {item.dof} / {quantos(item.dof_alvo, 'dia', 'dias')}
                {item.diasAtraso > 0 && (
                  <span style={{ color: '#ef4444' }}> · +{item.diasAtraso}d acima da meta</span>
                )}
              </span>
              <span style={{ color: item.progress > 90 ? '#f59e0b' : '#10b981' }}>
                {Math.round(item.progress)}%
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
                  backgroundColor: item.progress > 90 ? '#f59e0b' : '#10b981',
                  width: `${item.progress}%`,
                }}
              />
            </div>
          </div>
        ),
        align: 'left' as const,
      },
      {
        header: 'Status Operacional',
        accessor: (item: any) => {
          const fase = faseDoCurral(item, limitesFase);

          return (
            <div style={{ display: 'flex', justifyContent: 'center' }}>
              <span className={`status-pill ${fase.pill}`}>{fase.label}</span>
            </div>
          );
        },
        align: 'center' as const,
      },
    ],
    [limitesFase]
  );

  const deleteConfinementMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.rpc('rpc_soft_delete_confinamento', {
        p_id: id,
        p_tenant_id: activeTenantId,
      });
      if (error) {
        throw error;
      }
    },
    onMutate: async (deletedId) => {
      await queryClient.cancelQueries({ queryKey: ['report'] });
      const previousData = queryClient.getQueryData(['report']);
      queryClient.setQueryData(['report'], (old: any) => {
        if (!old) {
          return old;
        }
        return {
          ...old,
          data: old.data ? old.data.filter((item: any) => item.id !== deletedId) : [],
        };
      });
      return { previousData };
    },
    onError: (err: any, deletedId, context: any) => {
      if (context?.previousData) {
        queryClient.setQueryData(['report'], context.previousData);
      }
      toast.error(`❌ Erro ao excluir curral: ${mensagemErro(err)}`);
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['report'] });
      toast.success('✅ Curral inativado para manter histórico.');
    },
  });

  const handleDelete = async (id: string) => {
    const pen = confinements.find((p) => p.id === id);
    if (pen?.status === 'archived' || (pen?.dof || 0) > 0) {
      toast.error(
        '❌ Não é possível excluir um curral que já possui histórico. Use o Check-out ou edite os dados.'
      );
      return;
    }

    const isConfirmed = await confirm({
      title: 'Atenção',
      description: 'Deseja excluir este curral?',
      confirmText: 'Confirmar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }
    deleteConfinementMutation.mutate(id);
  };

  return (
    <div className="confinement-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Bovinocultura', href: '/bovinocultura/dashboard' },
              { label: 'Confinamento' },
            ]}
          />
          <h1 className="page-title">Confinamento</h1>
          <p className="page-subtitle">
            Terminação intensiva, controle dos dias de cocho e projeção de performance em tempo
            real.
          </p>
        </div>
        <div className="page-actions">
          {can('bovinocultura_confinamento', 'write') && (
            <>
              <button
                className="glass-btn secondary"
                onClick={() => setCheckOutPens(confinements.filter((p) => p.status !== 'archived'))}
              >
                <Scale size={18} />
                Fechar lote
              </button>
              <button className="primary-btn" onClick={handleOpenNew}>
                <Plus size={18} />
                Novo registro
              </button>
            </>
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
              .map((_, i) => <KPISkeleton key={i} />)
          : stats?.map((stat: any, idx: number) => <TauzeStatCard key={idx} {...stat} />)}
      </div>

      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          <button
            className={`tauze-tab-item ${activeTab === 'ATIVOS' ? 'active' : ''}`}
            onClick={() => setActiveTab('ATIVOS')}
          >
            Currais Ativos
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'HISTORICO' ? 'active' : ''}`}
            onClick={() => setActiveTab('HISTORICO')}
          >
            Histórico de Ciclos
          </button>
        </div>

        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Buscar por curral ou lote..."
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
                const menu = document.getElementById('export-menu-confinement');
                if (menu) {
                  menu.classList.toggle('active');
                }
              }}
            >
              <FileText size={20} />
            </button>
            <div id="export-menu-confinement" className="export-menu">
              <button
                onClick={() => {
                  handleExport('csv');
                  document.getElementById('export-menu-confinement')?.classList.remove('active');
                }}
              >
                Excel (.CSV)
              </button>
              <button
                onClick={() => {
                  handleExport('excel');
                  document.getElementById('export-menu-confinement')?.classList.remove('active');
                }}
              >
                Excel (.xlsx)
              </button>
              <button
                onClick={() => {
                  handleExport('pdf');
                  document.getElementById('export-menu-confinement')?.classList.remove('active');
                }}
              >
                PDF
              </button>
            </div>
          </div>
        </div>
      </div>

      <ConfinementFilterModal
        isOpen={showAdvancedFilters}
        onClose={() => setShowAdvancedFilters(false)}
        filters={filterValues}
        setFilters={setFilterValues}
      />

      <div className="management-content">
        {viewMode === 'list' ? (
          <ModernTable
            emptyState={
              confinements.length === 0 ? (
                <EmptyState
                  title="Nenhum ciclo de confinamento"
                  description="Não há currais ativos para esta unidade. Inicie a terminação intensiva realizando o primeiro check-in."
                  actionLabel={
                    can('bovinocultura_confinamento', 'write') ? 'Nova entrada' : undefined
                  }
                  onAction={can('bovinocultura_confinamento', 'write') ? handleOpenNew : undefined}
                  icon={Building2}
                />
              ) : (
                <EmptyState
                  title="Nenhum registro encontrado"
                  description="Sua busca não retornou resultados."
                  icon={Search}
                />
              )
            }
            data={confinementsDaPagina}
            columns={tableColumns}
            loading={loading}
            hideHeader={true}
            // Com aba/busca/filtro ativos o total do servidor não vale para as linhas exibidas.
            totalCount={filteredConfinements.length}
            currentPage={paginaAtual}
            onPageChange={setPage}
            itemsPerPage={pageSize}
            searchPlaceholder="Filtrar base de currais..."
            actions={(item) => (
              <div className="modern-actions">
                <button
                  className="action-dot info"
                  onClick={() => handleViewDetails(item)}
                  title="Detalhes"
                >
                  <History size={18} />
                </button>
                {can('bovinocultura_confinamento', 'write') && (
                  <button
                    className="action-dot edit"
                    onClick={() => handleOpenEdit(item)}
                    title="Editar"
                  >
                    <Edit3 size={18} />
                  </button>
                )}
                {can('bovinocultura_confinamento', 'write') && item.status !== 'archived' && (
                  <button
                    className="action-dot warning"
                    onClick={() => setCheckOutPens([item])}
                    title="Fechar lote"
                    style={{ backgroundColor: 'hsl(38 92% 50% / 0.1)', color: 'hsl(38 92% 50%)' }}
                  >
                    <LogOut size={18} />
                  </button>
                )}
                {can('bovinocultura_confinamento', 'delete') && item.status !== 'archived' && (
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
          <div className="confinement-cards-grid animate-fade-in">
            {filteredConfinements.length === 0 ? (
              <div
                className="confinement-card-premium"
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
                  {confinements.length === 0 ? <Building2 size={22} /> : <Search size={22} />}
                </div>
                <h3
                  style={{
                    fontSize: '14px',
                    fontWeight: 800,
                    color: 'hsl(var(--text-main))',
                    margin: 0,
                  }}
                >
                  {confinements.length === 0
                    ? 'Nenhum ciclo de confinamento'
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
                  {confinements.length === 0
                    ? 'Não há currais ativos para esta unidade.'
                    : 'Sua busca não retornou resultados.'}
                </p>
                {confinements.length === 0 && can('bovinocultura_confinamento', 'write') && (
                  <button
                    className="primary-btn"
                    onClick={handleOpenNew}
                    style={{
                      fontSize: '10.5px',
                      padding: '6px 12px',
                      height: '30px',
                      marginTop: '4px',
                      minHeight: 'auto',
                    }}
                  >
                    <Plus size={14} /> Nova entrada
                  </button>
                )}
              </div>
            ) : (
              confinementsDaPagina.map((p) => {
                const progress = p.progress || 0;
                const fase = faseDoCurral(p, limitesFase);
                const badgeClass = fase.pill;
                const badgeText = fase.label.toUpperCase();
                const borderClass = fase.border;

                return (
                  <div key={p.id} className={`confinement-card-premium ${borderClass}`}>
                    <div className="card-left-section">
                      <div className="card-avatar">
                        <Building2 size={28} />
                      </div>
                      <div className="card-bottom-actions">
                        <button
                          className="action-icon-btn info"
                          onClick={() => handleViewDetails(p)}
                          title="Histórico"
                        >
                          <History size={14} />
                        </button>
                        {can('bovinocultura_confinamento', 'write') && (
                          <button
                            className="action-icon-btn edit"
                            onClick={() => handleOpenEdit(p)}
                            title="Editar"
                          >
                            <Edit3 size={14} />
                          </button>
                        )}
                        {can('bovinocultura_confinamento', 'write') && p.status !== 'archived' && (
                          <button
                            className="action-icon-btn warning"
                            onClick={() => setCheckOutPens([p])}
                            title="Fechar lote"
                            style={{ color: 'hsl(38 92% 50%)' }}
                          >
                            <LogOut size={14} />
                          </button>
                        )}
                        {can('bovinocultura_confinamento', 'delete') && p.status !== 'archived' && (
                          <button
                            className="action-icon-btn delete"
                            onClick={() => handleDelete(p.id)}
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
                        <div className="title-row" style={{ width: '100%' }}>
                          <h3
                            style={{
                              fontSize: '16px',
                              fontWeight: 800,
                              color: 'hsl(var(--text-main))',
                              width: '100%',
                            }}
                          >
                            {p.nome_curral}
                          </h3>
                        </div>
                        <div
                          className="meta-row"
                          style={{ display: 'flex', alignItems: 'center', gap: '8px' }}
                        >
                          <span className={`status-pill mini ${badgeClass}`}>{badgeText}</span>
                          <div className="card-type-meta">Lote: {p.lotes?.nome || 'Vazio'}</div>
                        </div>
                      </div>

                      <div className="card-occupation-section">
                        <div className="occ-header">
                          <span>Dias de cocho</span>
                          <span className={progress > 90 ? 'critical' : ''}>
                            {Math.round(progress)}%
                          </span>
                        </div>
                        <div className="occ-bar-container">
                          <div
                            className={`occ-bar-fill ${progress > 90 ? 'warning' : ''}`}
                            style={{ width: `${Math.min(progress, 100)}%` }}
                          />
                        </div>
                        <div
                          className="occ-footer"
                          style={(p.diasAtraso ?? 0) > 0 ? { color: '#ef4444' } : undefined}
                        >
                          {p.dof}d / {p.dof_alvo}d de cocho
                          {(p.diasAtraso ?? 0) > 0 && ` · +${p.diasAtraso}d acima da meta`}
                        </div>
                      </div>

                      <div
                        className="card-footer-meta"
                        style={{ flexDirection: 'column', gap: '8px', alignItems: 'stretch' }}
                      >
                        <div
                          style={{
                            display: 'flex',
                            justifyContent: 'space-between',
                            alignItems: 'center',
                          }}
                        >
                          <div className="meta-item">
                            <Activity size={12} />
                            <span>{cabecasTexto(p as ConfinementLot)}</span>
                          </div>
                          <div className="meta-item">
                            <TrendingUp size={12} />
                            <span className="card-farm-meta">
                              {isGlobalMode ? 'Multi-Fazenda' : activeFarm?.name || 'Fazenda 01'}
                            </span>
                          </div>
                        </div>
                        <div
                          style={{
                            display: 'flex',
                            justifyContent: 'space-between',
                            alignItems: 'center',
                            background: 'hsl(var(--bg-main))',
                            padding: '6px 8px',
                            borderRadius: '8px',
                            fontSize: '10px',
                          }}
                        >
                          <div style={{ display: 'flex', flexDirection: 'column', gap: '2px' }}>
                            <span style={{ color: 'hsl(var(--text-muted))' }}>
                              {p.status === 'archived' ? 'Peso Saída' : 'Peso Proj.'}
                            </span>
                            <span
                              style={{ fontWeight: 800, color: 'hsl(var(--brand))' }}
                              title={
                                p.status !== 'archived' && p.gmdOrigem
                                  ? `Projeção com o GMD ${
                                      {
                                        lote: 'medido do lote',
                                        meta: 'da meta do planejamento',
                                        rebanho: 'médio do rebanho',
                                      }[p.gmdOrigem as 'lote' | 'meta' | 'rebanho']
                                    }`
                                  : undefined
                              }
                            >
                              {p.projectedWeight
                                ? `${p.projectedWeight.toFixed(1).replace('.', ',')} kg`
                                : '---'}
                            </span>
                          </div>
                          {p.status === 'archived' ? (
                            <div
                              style={{
                                display: 'flex',
                                flexDirection: 'column',
                                gap: '2px',
                                textAlign: 'right',
                              }}
                            >
                              <span style={{ color: 'hsl(var(--text-muted))' }}>GMD Realizado</span>
                              <span style={{ fontWeight: 800, color: 'hsl(var(--success))' }}>
                                {p.gmd_realizado != null
                                  ? `${Number(p.gmd_realizado).toFixed(2).replace('.', ',')} kg/d`
                                  : '---'}
                                {p.arrobas_produzidas != null &&
                                  ` · +${Number(p.arrobas_produzidas).toFixed(1).replace('.', ',')} @`}
                              </span>
                            </div>
                          ) : (
                            <div
                              style={{
                                display: 'flex',
                                flexDirection: 'column',
                                gap: '2px',
                                textAlign: 'right',
                              }}
                            >
                              <span style={{ color: 'hsl(var(--text-muted))' }}>
                                Diária (R$/cab)
                              </span>
                              <span style={{ fontWeight: 800, color: 'hsl(var(--warning))' }}>
                                {p.cpd ? `R$ ${p.cpd.toFixed(2).replace('.', ',')}` : '---'}
                              </span>
                            </div>
                          )}
                        </div>
                      </div>
                    </div>
                  </div>
                );
              })
            )}
            {can('bovinocultura_confinamento', 'write') && (
              <button className="add-confinement-card-premium" onClick={handleOpenNew}>
                <Plus size={32} />
                <span>Nova entrada</span>
              </button>
            )}
          </div>
        )}
        {viewMode !== 'list' && totalPaginas > 1 && (
          <div
            style={{
              display: 'flex',
              justifyContent: 'center',
              alignItems: 'center',
              gap: '12px',
              padding: '16px 0',
              fontSize: '12px',
              color: 'hsl(var(--text-muted))',
            }}
          >
            <button
              className="action-icon-btn"
              disabled={paginaAtual <= 1}
              onClick={() => setPage(paginaAtual - 1)}
              aria-label="Página anterior"
            >
              ‹
            </button>
            <span data-testid="paginacao-currais">
              Página {paginaAtual} de {totalPaginas} · {filteredConfinements.length} currais
            </span>
            <button
              className="action-icon-btn"
              disabled={paginaAtual >= totalPaginas}
              onClick={() => setPage(paginaAtual + 1)}
              aria-label="Próxima página"
            >
              ›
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
          color: #16a34a;
          box-shadow: 0 4px 10px rgba(0,0,0,0.05);
        }

        .user-cards-grid {
          display: grid;
          grid-template-columns: repeat(auto-fill, minmax(380px, 1fr));
          gap: 20px;
          padding: 8px;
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
          background: #f59e0b;
          box-shadow: 4px 0 15px rgba(245, 158, 11, 0.3);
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
          font-size: 24px;
          font-weight: 900;
          margin-bottom: 8px;
          box-shadow: 0 8px 20px rgba(0,0,0,0.1);
          border: 1px solid hsl(var(--border));
        }

        .card-main-content {
          flex: 1;
          padding: 12px 16px;
          display: flex;
          flex-direction: column;
          justify-content: space-between;
          min-width: 0;
        }

        .confinement-card-premium .card-header-info {
          display: flex;
          flex-direction: column;
          align-items: flex-start;
          gap: 6px;
        }

        .confinement-card-premium .title-row {
          display: flex;
          justify-content: flex-start;
          align-items: center;
          margin-bottom: 2px;
          gap: 8px;
          min-width: 0;
        }

        .confinement-card-premium .card-header-info h3 {
          font-size: 16px;
          font-weight: 900;
          letter-spacing: -0.02em;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
          min-width: 0;
          flex: 0 1 auto;
        }

        .card-role-badge {
          display: inline-block;
          font-size: 9px;
          font-weight: 800;
          color: #16a34a;
          background: hsl(var(--brand) / 0.1);
          padding: 3px 8px;
          border-radius: 8px;
          text-transform: uppercase;
          letter-spacing: 0.05em;
        }

        .card-meta-grid {
          display: grid;
          grid-template-columns: 1fr;
          gap: 6px;
          margin-top: 4px;
        }

        .meta-item {
          display: flex;
          align-items: center;
          gap: 6px;
          color: hsl(var(--text-muted));
          font-size: 11px;
          font-weight: 600;
        }

        .meta-icon {
          color: #16a34a;
        }

        .card-footer-meta {
          display: flex;
          justify-content: space-between;
          align-items: center;
          margin-top: auto;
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

        .confinement-cards-grid {
          display: grid;
          grid-template-columns: repeat(3, 1fr);
          gap: 24px;
          padding: 8px;
        }

        @media (max-width: 1400px) {
          .confinement-cards-grid { grid-template-columns: repeat(2, 1fr); }
        }

        @media (max-width: 900px) {
          .confinement-cards-grid { grid-template-columns: 1fr; }
        }

        .confinement-card-premium {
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

        .confinement-card-premium::before {
          content: '';
          position: absolute;
          left: 0;
          top: 0;
          bottom: 0;
          width: 6px;
          background: #94a3b8;
          transition: 0.3s;
        }

        .confinement-card-premium.active::before {
          background: #10b981;
          box-shadow: 4px 0 15px rgba(16, 185, 129, 0.3);
        }

        .confinement-card-premium.info-badge::before {
          background: #3b82f6;
          box-shadow: 4px 0 15px rgba(59, 130, 246, 0.3);
        }

        .confinement-card-premium.warning-badge::before {
          background: #f59e0b;
          box-shadow: 4px 0 15px rgba(245, 158, 11, 0.3);
        }

        .confinement-card-premium.danger-badge::before {
          background: #ef4444;
          box-shadow: 4px 0 15px rgba(239, 68, 68, 0.3);
        }

        .confinement-card-premium:hover {
          transform: translateY(-6px);
          box-shadow: var(--shadow-lg);
          border-color: hsl(var(--brand) / 0.35);
        }

        .add-confinement-card-premium {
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

        .add-confinement-card-premium:hover {
          border-color: #10b981;
          color: #10b981;
          background: rgba(16, 185, 129, 0.02);
        }

        .add-confinement-card-premium span { font-size: 11px; font-weight: 900; letter-spacing: 0.05em; }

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

        .occ-footer {
          font-size: 10px;
          font-weight: 700;
          color: #94a3b8;
          text-align: right;
        }

        [data-theme='dark'] .confinement-card-premium,
        [data-theme='dark'] .add-confinement-card-premium {
          background: hsl(var(--bg-main)) !important;
          border-color: hsl(var(--border)) !important;
          color: hsl(var(--text-main)) !important;
        }
      `}</style>

      <ConfinementForm
        isOpen={isModalOpen}
        onClose={fecharFormulario}
        initialData={selectedPen}
        isEditMode={isEditMode}
        actionId={formActionId}
        onSubmit={handleAddPen}
        loading={addPenMutation.isPending || checkOutMutation.isPending}
      />

      <HistoryModal
        isOpen={isHistoryModalOpen}
        onClose={() => setIsHistoryModalOpen(false)}
        title="Ficha do ciclo"
        subtitle="Entrada, tratos, pesagens, mortes e movimentações do curral, por data"
        items={historyItems}
        loading={historyLoading}
      />

      <CheckOutModal
        isOpen={isCheckOutModalOpen}
        onClose={() => setCheckOutPens([])}
        activePens={checkOutPens}
        onCheckOut={handleCheckOut}
        onVerificarCarencia={verificarCarenciaDoLote}
        activeFarm={activeFarm}
      />
    </div>
  );
};
