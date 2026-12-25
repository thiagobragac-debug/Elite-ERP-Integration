import { vendePorArroba } from '../../constants/especies';
import { decimal, quantia } from '../../utils/format';
import { DicaDePrimeiraVisita } from '../../components/Ajuda/DicaDePrimeiraVisita';
import { concordar, quantos } from '../../lib/concordar';
import React, { useState, useEffect, useMemo, useRef } from 'react';
import { usePersistentState } from '../../hooks/usePersistentState';
import { useDebounce } from '../../hooks/useDebounce';

import { useNavigate, useSearchParams } from 'react-router-dom';
import {
  Plus,
  Search,
  Filter,
  Utensils,
  Wheat,
  Scale,
  Trash2,
  Edit3,
  History,
  Package,
  FileText,
  Undo2,
  CalendarClock,
} from 'lucide-react';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { toLocalISODate } from '../../utils/zootecnia';
import { rotuloConsumo } from '../../utils/dietaComposicao';
import { linhasExportacaoTratos, periodoPadraoTratos } from '../../utils/tratosHistorico';
import { DateInput } from '../../components/Form/DateInput';
import {
  enfileirarOuExecutar,
  guardarTratoNutricao,
  type SobraTratoPayload,
} from '../../lib/offlineJobHandlers';
import { cacheGet, cacheSet } from '../../lib/offlineCache';
import { chaveCochoDia, comSobraNoQuadro } from '../../lib/cochoOffline';
import { HistoryModal } from '../../components/Modals/HistoryModal';
import { supabase } from '../../lib/supabase';
import { DietForm } from '../../components/Forms/DietForm';
import { NutricaoParametrosModal } from './components/NutricaoParametrosModal';
import { BatchFeedForm } from '../../components/Forms/BatchFeedForm';
import { usePermissions } from '../../hooks/usePermissions';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { NutritionSimulatorModal } from './components/NutritionSimulatorModal';
import { EstornoTratoModal } from './components/EstornoTratoModal';
import { NutricaoPorLote } from './components/NutricaoPorLote';
import { LeituraCochoPanel } from './components/LeituraCochoPanel';
import { SobraTratoModal, type SobraAlvo } from './components/SobraTratoModal';
import { DataTratoModal, type DataTratoAlvo } from './components/DataTratoModal';
import { traduzErroEstoque } from '../../lib/estoqueErros';
import { eficienciaNoAlvo, eficienciaTrato, type CochoDia } from '../../utils/cocho';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useReportData } from '../../hooks/useReportData';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { NutritionFilterModal } from './components/NutritionFilterModal';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { EmptyState } from '../../components/Feedback/EmptyState';
import toast from 'react-hot-toast';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useConfirm } from '../../contexts/ConfirmContext';

import { classifyError } from '../../lib/offlineJobs';

interface Diet {
  id?: number | string;
  nome?: string;
  tipo?: string;
  status?: string;
  custo_por_kg?: number;
  percMS?: number;
  percentual_ms?: number;
  custoMS?: number;
  custo_medio?: number;
  preco_custo?: number;
  consumo_esperado?: number | null;
  ingredientes?: Array<string | { nome: string }>;
}

/** Traduz as exceções do servidor (trigger de estoque e RPC de trato) para o usuário. */
/** Hash curto e estável (djb2) para amarrar a chave de idempotência ao conteúdo do trato. */
const hashTexto = (s: string): string => {
  let h = 5381;
  for (let i = 0; i < s.length; i++) {
    h = ((h << 5) + h + s.charCodeAt(i)) | 0;
  }
  return (h >>> 0).toString(36);
};

const novoId = (): string =>
  typeof crypto !== 'undefined' && 'randomUUID' in crypto
    ? crypto.randomUUID()
    : `${Date.now().toString(36)}-${Math.random().toString(36).slice(2)}`;

const friendlyFeedError = (err: any): string => {
  const msg: string = err?.message || String(err || '');
  if (msg.includes('NEGATIVE_STOCK_PREVENTION')) {
    const m = msg.match(/Saldo atual:\s*([\d.,-]+).*Quantidade solicitada:\s*([\d.,-]+)/);
    return m
      ? `Estoque insuficiente no depósito selecionado (saldo ${m[1]}, necessário ${m[2]}). Ajuste a quantidade ou escolha outro depósito.`
      : 'Estoque insuficiente no depósito selecionado.';
  }
  // Saldo na data, mês fechado, insumo vencido, depósito em contagem...: tira o código técnico.
  return traduzErroEstoque(msg);
};

export const NutritionManagement: React.FC = () => {
  const { confirm } = useConfirm();
  const { can } = usePermissions();
  // Lançar trato baixa estoque e Nova dieta grava formulação: exigem escrita (igual a Sanidade/Confinamento).
  const podeEscrever = can('bovinocultura_nutricao', 'write');
  const {
    activeFarm,
    activeFarmId,
    activeTenantId,
    especieId,
    applyFarmFilter,
    canCreate,
    insertPayload,
  } = useFarmFilter();
  const queryClient = useQueryClient();
  const navigate = useNavigate();
  const [searchTerm, setSearchTerm] = useState('');

  // ── Lotes enriquecidos para o Simulador Nutricional ──────────────────────
  const [lotesSimulador, setLotesSimulador] = useState<any[]>([]);
  useEffect(() => {
    if (!activeFarm?.id) {
      return;
    }
    const fetchLotes = async () => {
      const [{ data, error }, especies] = await Promise.all([
        applyFarmFilter(
          supabase
            .from('vw_lotes_simulador')
            .select('lote_id, nome, num_animais, peso_medio')
            .eq('tenant_id', activeTenantId)
        ),
        applyFarmFilter(
          supabase.from('lotes').select('id, especie_id').eq('tenant_id', activeTenantId)
        ),
      ]);
      if (!error && data) {
        // o simulador vende em arroba: lote de quem não é vendido assim não entra na lista
        const semArroba = new Set(
          (especies.data ?? [])
            .filter((l: any) => !vendePorArroba(l.especie_id))
            .map((l: any) => l.id)
        );
        const porArroba = data.filter((row: any) => !semArroba.has(row.lote_id));
        setLotesSimulador(
          porArroba.map((row: any) => ({
            id: row.lote_id,
            nome: row.nome,
            num_animais: Number(row.num_animais),
            peso_medio: Number(row.peso_medio),
          }))
        );
      }
    };
    fetchLotes();
  }, [activeFarm?.id]);

  const [searchParams, setSearchParams] = useSearchParams();
  const activeTab =
    (searchParams.get('tab') as 'DIETAS' | 'INSUMOS' | 'TRATOS' | 'COCHO') || 'DIETAS';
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
  const [isModalOpen, setIsModalOpen] = useState(false);
  // ?lancar=1: quem vem do Campo já chega com o lançamento aberto e, ao terminar, volta para lá
  const pediuTrato = searchParams.get('lancar') === '1';
  const [isFeedModalOpen, setIsFeedModalOpen] = useState(pediuTrato);
  const pediuDoCampo = pediuTrato && searchParams.get('de') === 'campo';
  const [veioDoCampo, setVeioDoCampo] = useState(pediuDoCampo);
  // o atalho do menu também vale com esta tela já aberta
  const [pedidoVisto, setPedidoVisto] = useState(pediuTrato);
  if (pediuTrato !== pedidoVisto) {
    setPedidoVisto(pediuTrato);
    if (pediuTrato) {
      setIsFeedModalOpen(true);
      setVeioDoCampo(pediuDoCampo);
    }
  }
  // usado uma vez: fica fora do endereço para recarregar ou voltar não reabrirem o formulário
  useEffect(() => {
    if (searchParams.has('lancar')) {
      const resto = new URLSearchParams(searchParams);
      resto.delete('lancar');
      resto.delete('de');
      setSearchParams(resto, { replace: true });
    }
  }, [searchParams, setSearchParams]);
  const [formActionId, setFormActionId] = useState<number>(0);
  const [selectedDiet, setSelectedDiet] = useState<any>(null);
  const [isHistoryModalOpen, setIsHistoryModalOpen] = useState(false);
  const [historyItems, setHistoryItems] = useState<any[]>([]);
  const [historyLoading, setHistoryLoading] = useState(false);
  const [isSimulatorOpen, setIsSimulatorOpen] = useState(false);
  const [limitesAbertos, setLimitesAbertos] = useState(false);
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'NutritionManagement_showAdvancedFilters',
    false
  );
  const [filterValues, setFilterValues] = useState({
    status: 'all',
    tipo: 'all',
    ingredients: [],
    maxCostMS: 100,
    minMS: 0,
    onlyActive: true,
  });
  const [page, setPage] = useState(1);
  const pageSize = 12;

  const debouncedSearchTerm = useDebounce(searchTerm, 300);

  // Filtros vão para o servidor: filtrar só a página corrente escondia dietas das
  // outras páginas e deixava contador/paginação errados.
  const dietFilters = useMemo(
    () => ({
      search: debouncedSearchTerm,
      status: filterValues.status,
      tipo: filterValues.tipo,
      onlyActive: filterValues.onlyActive,
      minMS: filterValues.minMS,
      maxCostMS: filterValues.maxCostMS,
      ingredients: filterValues.ingredients,
    }),
    [debouncedSearchTerm, filterValues]
  );

  // Mudou o filtro/busca: volta para a 1ª página (senão a página pedida pode nem existir).
  const dietFiltersKey = JSON.stringify(dietFilters);
  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect -- volta à 1ª página quando o filtro muda
    setPage(1);
  }, [dietFiltersKey]);

  const {
    data: rawDiets,
    stats,
    meta: dietsMeta,
    loading,
    error,
    totalCount,
    refresh,
  } = useReportData('dietas', { page, pageSize, filters: dietFilters });

  const diets = (rawDiets || []) as unknown as Diet[];

  const handleOpenCreate = () => {
    setSelectedDiet(null);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  const handleOpenEdit = (diet: any) => {
    setSelectedDiet(diet);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  const saveDietMutation = useMutation({
    mutationFn: async (dados: any) => {
      const gravar = async (payload: any) => {
        if (selectedDiet) {
          const { error } = await supabase
            .from('dietas')
            .update(payload)
            .eq('id', selectedDiet.id)
            .eq('tenant_id', activeTenantId);
          if (error) {
            throw error;
          }
        } else {
          const { error } = await supabase
            .from('dietas')
            .insert([{ ...payload, ...insertPayload }]);
          if (error) {
            throw error;
          }
        }
      };
      try {
        await gravar(dados);
      } catch (e: any) {
        // Banco ainda sem a coluna `nutricao`: grava o restante, como antes.
        if (!('nutricao' in dados) || !/nutricao/i.test(String(e?.message))) {
          throw e;
        }
        const { nutricao, ...semExtras } = dados;
        await gravar(semExtras);
        if (nutricao) {
          toast('Dieta salva sem o alvo e a adaptação: atualização do banco pendente.');
        }
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['report'] });
      setIsModalOpen(false);
      toast.success(selectedDiet ? 'Dieta atualizada!' : 'Dieta formulada!');
    },
    onError: (err: any) => {
      toast.error(`Erro ao salvar dieta: ${err.message}`);
    },
  });

  // O trato mexe em histórico, cocho, estoque de insumos e KPIs: sem invalidar, as abas ficavam
  // com dados de até 10 min atrás (staleTime).
  const atualizarTratos = () => {
    ['tratosHistory', 'cochoDia', 'insumosList', 'report'].forEach((k) =>
      queryClient.invalidateQueries({ queryKey: [k] })
    );
  };

  // Chave de idempotência da tentativa de lançamento: o servidor aplica uma chave
  // uma só vez (clique duplo, reenvio após queda de rede). Fica amarrada ao
  // CONTEÚDO do trato: se o usuário editar após uma falha, é outra chave.
  const feedAttemptRef = useRef<string | null>(null);
  const fecharTrato = () => {
    feedAttemptRef.current = null;
    setIsFeedModalOpen(false);
    if (veioDoCampo) {
      setVeioDoCampo(false);
      navigate('/rebanho/campo', { replace: true });
    }
  };

  const saveFeedMutation = useMutation({
    mutationFn: async (payloads: any[]) => {
      if (!feedAttemptRef.current) {
        feedAttemptRef.current = novoId();
      }
      const idempotencyKey = `${feedAttemptRef.current}:${hashTexto(JSON.stringify(payloads))}`;

      const guardar = async (sentOnce: boolean, motivo: string) => {
        await guardarTratoNutricao(payloads, {
          tenantId: activeTenantId as string,
          fazendaId: (activeFarmId as string | null) ?? null,
          chave: idempotencyKey,
          sentOnce,
          motivo,
        });
        return { queued: true } as {
          duplicado?: boolean;
          tratos?: string[];
          queued?: boolean;
          aviso_duplicado?: { lote_id: string; numero_trato: number }[];
        };
      };

      // Aparelho sabidamente sem rede: guarda direto, sem esperar o envio falhar.
      if (typeof navigator !== 'undefined' && !navigator.onLine) {
        return guardar(false, 'Sem conexão');
      }

      // RPC transacional (ACID): tudo ou nada.
      const enviar = (itens: any[]) =>
        (supabase as any).rpc('apply_nutrition_feed', {
          p_payload: itens,
          p_tenant_id: activeTenantId,
          p_fazenda_id: activeFarmId,
          p_idempotency_key: idempotencyKey,
        });
      let { data, error, status } = await enviar(payloads);

      // BOV-B-16: o servidor barra consumo implausível (% do peso vivo); com confirmação, grava o desvio.
      if (error && String(error.message).includes('confirme o desvio')) {
        const ok = await confirm({
          title: 'Trato fora do esperado',
          description: error.message,
          confirmText: 'Lançar mesmo assim',
        });
        if (ok) {
          ({ data, error, status } = await enviar(
            payloads.map((p) => ({ ...p, confirmar_desvio: true, confirmar_ms: true }))
          ));
        }
      }

      if (error) {
        // Rede ou sessão: não perde o trato; a chave de idempotência impede baixar o estoque 2x.
        if (classifyError(error, status) !== 'rejected') {
          return guardar(true, 'Sem conexão com o servidor');
        }
        throw error;
      }
      return data as {
        duplicado?: boolean;
        tratos?: string[];
        queued?: boolean;
        aviso_duplicado?: { lote_id: string; numero_trato: number }[];
      } | null;
    },
    onSuccess: (result) => {
      fecharTrato();
      if (result?.queued) {
        toast('Sem conexão: trato guardado neste aparelho. Será enviado quando o sinal voltar.', {
          duration: 8000,
        });
        return;
      }
      toast.success(
        result?.duplicado
          ? 'Este trato já havia sido lançado. O envio repetido foi ignorado e o estoque não baixou de novo.'
          : 'Trato lançado com sucesso!'
      );
      if (!result?.duplicado && result?.aviso_duplicado?.length) {
        toast(
          concordar(
            `${result.aviso_duplicado.length} lote(s) já tinham esse número de trato no dia. Se foi engano, estorne no Histórico de Tratos.`
          ),
          { duration: 9000 }
        );
      }
      atualizarTratos();
    },
    onError: (err: any) => {
      toast.error(`Erro ao lançar trato: ${friendlyFeedError(err)}`);
    },
  });

  // Devolve a promise: o formulário só libera o botão quando o servidor responde
  // (antes liberava na hora e um clique duplo baixava o estoque duas vezes).
  // O erro já é exibido no onError; aqui só evitamos o "unhandled rejection".
  const handleFeedSubmit = async (payloads: any[]) => {
    if (saveFeedMutation.isPending) {
      return;
    }
    try {
      await saveFeedMutation.mutateAsync(payloads);
    } catch {
      /* tratado em onError */
    }
  };

  const handleSubmit = async (data: any) => {
    const payload = {
      nome: data.nome,
      tipo: data.tipo,
      ingredientes: data.ingredientes,
      custo_por_kg: parseFloat(data.custo_por_kg),
      percentual_ms: parseFloat(data.percentual_ms),
      descricao: data.descricao,
      status: data.status,
      data_vigencia: data.data_vigencia || null,
      vigencia_bloqueante: data.vigencia_bloqueante ?? false,
      pb: data.pb ? parseFloat(data.pb) : null,
      ndt: data.ndt ? parseFloat(data.ndt) : null,
      consumo_esperado: data.consumo_esperado ? parseFloat(data.consumo_esperado) : null,
      consumo_unidade: data.consumo_unidade || 'PCT_PV',
      // só vai quando há dado, ou na edição (para poder limpar)
      ...(data.nutricao || (selectedDiet && data.nutricao === null)
        ? { nutricao: data.nutricao }
        : {}),
    };
    saveDietMutation.mutate(payload);
  };

  const archiveDietMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('dietas')
        .update({ status: 'archived' })
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['report'] });
      toast.success('Dieta arquivada. Histórico de tratos preservado.');
    },
    onError: (err: any) => toast.error(`Erro ao arquivar dieta: ${err.message}`),
  });

  const deleteDietMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.rpc('rpc_soft_delete_dieta', {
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
      toast.error(`Erro ao excluir dieta: ${err.message}`);
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['report'] });
      toast.success('Dieta excluída (arquivada para histórico).');
    },
  });

  const handleDelete = async (id: string) => {
    // 1. Verificar se a dieta tem tratos registrados (dependências)
    // Tratos ficam em nutricao_animais (histórico) e custos_animal (apropriação de
    // custo; é onde a RPC antiga gravava). Conta nas duas para não deixar excluir
    // uma dieta que já foi usada.
    const [{ count: tratosNutricao }, { count: tratosCusto }] = await Promise.all([
      supabase
        .from('nutricao_animais')
        .select('id', { count: 'exact', head: true })
        .eq('tenant_id', activeTenantId)
        .eq('dieta_id', id),
      supabase
        .from('custos_animal')
        .select('id', { count: 'exact', head: true })
        .eq('tenant_id', activeTenantId)
        .eq('dieta_id', id),
    ]);
    const tratoCount = Math.max(tratosNutricao || 0, tratosCusto || 0);

    if (tratoCount > 0) {
      // Dieta em uso — oferecer Arquivar como alternativa segura
      const shouldArchive = await confirm({
        title: 'Dieta em uso',
        description: concordar(
          `Esta dieta possui lançamentos de trato vinculados (${tratoCount} registro(s)). Excluí-la quebraria o histórico nutricional. Deseja arquivá-la (fica inativa mas preserva o histórico)?`
        ),
        confirmText: 'Arquivar dieta',
        cancelText: 'Cancelar',
        variant: 'danger',
      });
      if (shouldArchive) {
        archiveDietMutation.mutate(id);
      }
      return;
    }

    // 2. Sem dependências — excluir com confirmação padrão
    const isConfirmed = await confirm({
      title: 'Excluir dieta',
      description: 'Nenhum trato vinculado encontrado. Deseja excluir esta dieta permanentemente?',
      confirmText: 'Excluir',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }
    deleteDietMutation.mutate(id);
  };

  const [insumosPage, setInsumosPage] = useState(1);
  const insumosPageSize = 12;

  // NUT-08: histórico com período (padrão: últimos 7 dias), lote, dieta e paginação no servidor.
  const hojeISO = toLocalISODate(new Date());
  const [tratosIni, setTratosIni] = useState(() => periodoPadraoTratos(hojeISO).ini);
  const [tratosFim, setTratosFim] = useState(hojeISO);
  const [tratosLote, setTratosLote] = useState('');
  const [tratosDieta, setTratosDieta] = useState('');
  const [tratosPage, setTratosPage] = useState(1);
  const tratosPageSize = 20;
  const tratosFiltroKey = [debouncedSearchTerm, tratosIni, tratosFim, tratosLote, tratosDieta].join(
    '|'
  );
  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect -- volta à 1ª página quando o filtro muda
    setTratosPage(1);

    setInsumosPage(1);
  }, [tratosFiltroKey]);

  const { data: dietasOpcoes } = useQuery({
    queryKey: ['dietasOpcoes', activeTenantId],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('dietas')
        .select('id, nome')
        .eq('tenant_id', activeTenantId)
        .is('deleted_at', null)
        .order('nome');
      if (error) {
        throw error;
      }
      return (data || []) as { id: string; nome: string }[];
    },
    enabled: activeTab === 'TRATOS' && !!activeTenantId,
    staleTime: 10 * 60 * 1000,
    refetchOnWindowFocus: false,
  });

  /** Uma página do histórico (a exportação pede todas as páginas do mesmo filtro). */
  const buscarPaginaTratos = async (offset: number, limit: number) => {
    const { data: resumo, error: rpcError } = await (supabase as any).rpc('get_tratos_resumo', {
      p_tenant_id: activeTenantId,
      p_fazenda_id: activeFarmId || null,
      p_dieta_id: tratosDieta || null,
      p_limit: limit,
      p_busca: debouncedSearchTerm || null,
      p_data_ini: tratosIni || null,
      p_data_fim: tratosFim || null,
      p_lote_id: tratosLote || null,
      p_offset: offset,
    });
    if (rpcError) {
      return { error: rpcError, rows: [] as any[], total: 0 };
    }
    const rows = (resumo || []).map((r: any) => ({
      id: r.trato_id || `${r.created_at}|${r.dieta_id}|${r.lote_id || r.animal_id}`,
      trato_id: r.trato_id || null,
      data_consumo: r.data_consumo,
      created_at: r.created_at,
      quantidade_kg: r.quantidade_kg,
      valor_total_consumido: r.valor_total,
      animais_count: Number(r.animais) || 1,
      dietas: r.dieta_nome ? { nome: r.dieta_nome } : null,
      lotes: r.lote_id ? { nome: r.lote_nome } : null,
      animais: r.animal_id ? { brinco: r.brinco, raca: r.raca } : null,
      depositos: r.deposito_nome ? { nome: r.deposito_nome } : null,
      numero_trato: r.numero_trato ?? null,
      horario: r.horario ? String(r.horario).slice(0, 5) : null,
      previsto_kg: r.previsto_kg == null ? null : Number(r.previsto_kg),
      sobra_kg: r.sobra_kg == null ? null : Number(r.sobra_kg),
    }));
    return { error: null, rows, total: Number(resumo?.[0]?.total_count ?? rows.length) };
  };

  // ── Histórico de Tratos: 1 linha por trato (RPC agrega o registro por animal) ──
  // Ordem de tentativa: RPC get_tratos_resumo (migração 20260906120000) →
  // consulta direta sem o embed de depósito (coluna só existe após a migração).
  const {
    data: tratosHistory,
    isLoading: isLoadingTratos,
    error: tratosError,
  } = useQuery({
    queryKey: [
      'tratosHistory',
      activeFarmId,
      activeTenantId,
      debouncedSearchTerm,
      tratosIni,
      tratosFim,
      tratosLote,
      tratosDieta,
      tratosPage,
    ],
    queryFn: async (): Promise<{ rows: any[]; total: number }> => {
      // Busca (dieta, lote ou brinco), período, lote e dieta são feitos no servidor, sobre todo o histórico.
      const pagina = await buscarPaginaTratos((tratosPage - 1) * tratosPageSize, tratosPageSize);
      if (!pagina.error) {
        return { rows: pagina.rows, total: pagina.total };
      }

      // Fallback: RPC ainda não aplicada no banco.
      let q = supabase
        .from('nutricao_animais')
        .select(
          `
          id,
          data_consumo,
          quantidade_kg,
          valor_total_consumido,
          created_at,
          dietas ( nome ),
          lotes ( nome ),
          animais ( brinco, raca )
        `
        )
        .eq('tenant_id', activeTenantId)
        .order('created_at', { ascending: false })
        .limit(200);

      q = applyFarmFilter(q);
      const { data, error } = await q;
      if (error) {
        throw error;
      }
      return { rows: data || [], total: (data || []).length };
    },
    enabled: activeTab === 'TRATOS',
    staleTime: 10 * 60 * 1000,
    refetchOnWindowFocus: false,
  });

  // ── Insumos: filtrados por tipo MATERIA_PRIMA com paginação server-side ──
  const { data: insumosData, isLoading: isLoadingInsumos } = useQuery({
    queryKey: ['insumosList', activeFarmId, activeTenantId, insumosPage, debouncedSearchTerm],
    queryFn: async () => {
      const from = (insumosPage - 1) * insumosPageSize;
      const to = from + insumosPageSize - 1;
      let q = supabase
        .from('produtos')
        .select('*', { count: 'exact' })
        .eq('tenant_id', activeTenantId)
        // produtos.tipo só aceita 'produto' | 'servico' (CHECK no banco): o filtro
        // antigo por 'MATERIA_PRIMA' nunca encontrava nada. Insumo de nutrição é o
        // produto marcado com is_nutrition_feed.
        .eq('is_nutrition_feed', true)
        .is('deleted_at', null)
        .order('nome')
        .order('id')
        .range(from, to);

      // A busca vale também nesta aba (antes ela ignorava o que o usuário digitava).
      const termo = debouncedSearchTerm.replace(/[%,()]/g, ' ').trim();
      if (termo) {
        q = q.ilike('nome', `%${termo}%`);
      }

      q = applyFarmFilter(q as any) as any;
      const { data, error, count } = (await q) as any;
      if (error) {
        throw error;
      }
      return { list: data || [], total: count || 0 };
    },
    enabled: activeTab === 'INSUMOS',
    staleTime: 10 * 60 * 1000,
    refetchOnWindowFocus: false,
  });
  const insumosList = insumosData?.list || [];
  const insumosTotal = insumosData?.total || 0;

  const handleViewHistory = async (dietId: string) => {
    setIsHistoryModalOpen(true);
    setHistoryLoading(true);
    try {
      const { data, error } = await supabase
        .from('nutricao_animais')
        .select(
          `
          id,
          data_consumo,
          quantidade_kg,
          valor_total_consumido,
          lotes:lote_id ( nome )
        `
        )
        .eq('tenant_id', activeTenantId)
        .eq('dieta_id', dietId)
        .order('data_consumo', { ascending: false })
        .limit(1000);

      if (error) {
        throw error;
      }

      // Group by data_consumo and lote_id
      const grouped = (data || []).reduce((acc: any, row: any) => {
        const key = `${row.data_consumo}_${row.lotes?.nome || 'Sem Lote'}`;
        if (!acc[key]) {
          acc[key] = {
            id: key,
            date: row.data_consumo,
            title: `Trato: ${row.lotes?.nome || 'Sem Lote'}`,
            totalKg: 0,
            totalValue: 0,
            status: 'success',
          };
        }
        acc[key].totalKg += Number(row.quantidade_kg);
        acc[key].totalValue += Number(row.valor_total_consumido);
        return acc;
      }, {});

      const formatted = Object.values(grouped).map((g: any) => ({
        id: g.id,
        date: g.date,
        title: g.title,
        subtitle: `Consumo Total: ${decimal(g.totalKg, 1)} kg`,
        value: `R$ ${decimal(g.totalValue, 2)}`,
        status: g.status,
      }));

      setHistoryItems(formatted);
    } catch (err: any) {
      console.error('Erro ao buscar histórico:', err);
      toast.error('Erro ao carregar histórico nutricional.');
    } finally {
      setHistoryLoading(false);
    }
  };

  const handleExport = async (format: 'csv' | 'excel' | 'pdf') => {
    if (activeTab === 'TRATOS') {
      // Todas as páginas do filtro (período, lote, dieta e busca), não só a que está na tela.
      const todas: any[] = [];
      const passo = 1000;
      for (let offset = 0; offset < 200000; offset += passo) {
        const pg = await buscarPaginaTratos(offset, passo);
        if (pg.error) {
          toast.error('Não foi possível exportar o histórico de tratos. Tente novamente.');
          return;
        }
        todas.push(...pg.rows);
        if (pg.rows.length < passo) {
          break;
        }
      }
      const linhas = linhasExportacaoTratos(todas);
      const nome = `tratos_${tratosIni || 'inicio'}_a_${tratosFim || 'hoje'}`;
      if (format === 'csv') {
        exportToCSV(linhas, nome);
      } else if (format === 'excel') {
        exportToExcel(linhas, nome);
      } else {
        exportToPDF(linhas, nome, 'Relatório Nutricional - Histórico de Tratos');
      }
      return;
    }
    const exportData = ((diets || []) as unknown as Diet[]).map((item) => ({
      Nome: item.nome,
      Tipo: item.tipo,
      Custo_kg_Natural: `R$ ${decimal(item.custo_por_kg, 2)}`,
      Percentual_MS: `${item.percMS}%`,
      Custo_kg_MS: `R$ ${decimal(item.custoMS || 0, 2)}`,
      Ingredientes: item.ingredientes
        ? item.ingredientes.map((ing: any) => (typeof ing === 'string' ? ing : ing.nome)).join(', ')
        : 'N/A',
      Status: item.status === 'active' ? 'Liberada' : 'Bloqueada',
    }));

    if (format === 'csv') {
      exportToCSV(exportData, 'dietas_nutricao');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'dietas_nutricao');
    } else if (format === 'pdf') {
      exportToPDF(exportData, 'dietas_nutricao', 'Relatório Nutricional - Formulações');
    }
  };

  // Busca e filtros já chegam aplicados do servidor (handler `dietas` e RPC de tratos).
  const filteredDiets = diets;
  const filteredTratos = tratosHistory?.rows || [];
  const tratosTotal = tratosHistory?.total || 0;

  // Ingredientes de TODAS as dietas (o handler devolve a lista completa, não só a página).
  const availableIngredients: string[] = (dietsMeta?.ingredientes as string[] | undefined) || [];

  // ── Estorno de trato ──
  const [estornoAlvo, setEstornoAlvo] = useState<any>(null);
  const estornarMutation = useMutation({
    mutationFn: async ({ tratoId, motivo }: { tratoId: string; motivo: string }) => {
      const { data, error } = await (supabase as any).rpc('estornar_trato', {
        p_tenant_id: activeTenantId,
        p_trato_id: tratoId,
        p_motivo: motivo,
      });
      if (error) {
        throw error;
      }
      return data;
    },
    onSuccess: () => {
      setEstornoAlvo(null);
      toast.success('Trato estornado: o estoque foi devolvido e o histórico atualizado.');
      atualizarTratos();
    },
    onError: (err: any) => {
      toast.error(`Não foi possível estornar: ${friendlyFeedError(err)}`);
    },
  });

  // ── Sobra de cocho ──
  const [sobraAlvo, setSobraAlvo] = useState<SobraAlvo | null>(null);
  const sobraMutation = useMutation({
    mutationFn: async ({ tratoId, sobraKg }: { tratoId: string; sobraKg: number | null }) => {
      const quando = new Date().toISOString();
      const payload: SobraTratoPayload = {
        chave: `sobra:${tratoId}:${quando}`,
        tenantId: activeTenantId as string,
        tratoId,
        sobraKg,
      };
      // Sem sinal a sobra fica guardada no aparelho e sobe sozinha (a última lançada vale).
      return enfileirarOuExecutar('sobra_trato', {
        tenantId: payload.tenantId,
        chave: payload.chave,
        label: 'Sobra de cocho',
        payload,
      });
    },
    onSuccess: async (r, v) => {
      setSobraAlvo(null);
      if (r === 'queued') {
        // Mostra a sobra no quadro do cocho guardado e avisa que ainda não foi enviada.
        queryClient.setQueriesData<CochoDia & { doCache?: string }>(
          { queryKey: ['cochoDia', activeTenantId] },
          (old) =>
            old ? { ...comSobraNoQuadro(old, v.tratoId, v.sobraKg), doCache: old.doCache } : old
        );
        const chave = chaveCochoDia(
          activeTenantId as string,
          (activeFarmId as string) ?? null,
          hojeISO
        );
        const guardado = await cacheGet<CochoDia>(chave);
        if (guardado) {
          void cacheSet(chave, comSobraNoQuadro(guardado.data, v.tratoId, v.sobraKg));
        }
        toast('Sem sinal: a sobra ficou guardada neste aparelho e será enviada depois.', {
          icon: '📴',
        });
        return;
      }
      toast.success(v.sobraKg == null ? 'Sobra removida.' : 'Sobra registrada.');
      atualizarTratos();
    },
    onError: (err: any) =>
      toast.error(`Não foi possível salvar a sobra: ${friendlyFeedError(err)}`),
  });

  // ── Data do trato (leva a saída de estoque e o custo para a nova data) ──
  const [dataAlvo, setDataAlvo] = useState<DataTratoAlvo | null>(null);
  const dataMutation = useMutation({
    mutationFn: async ({ tratoId, novaData }: { tratoId: string; novaData: string }) => {
      const { data, error } = await (supabase as any).rpc('alterar_data_trato', {
        p_tenant_id: activeTenantId,
        p_trato_id: tratoId,
        p_nova_data: novaData,
      });
      if (error) {
        throw error;
      }
      return data as { valor_anterior?: number; valor_total?: number } | null;
    },
    onSuccess: (r) => {
      setDataAlvo(null);
      const brl = (v?: number) =>
        Number(v || 0).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
      toast.success(
        `Data alterada. Custo do trato: ${brl(r?.valor_anterior)} → ${brl(r?.valor_total)}.`,
        { duration: 7000 }
      );
      atualizarTratos();
    },
    onError: (err: any) => toast.error(`Não foi possível mudar a data: ${friendlyFeedError(err)}`),
  });

  const tableColumns = [
    {
      header: 'Dieta / Identificação',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span className="main-text" style={{ fontWeight: 800 }}>
            {item.nome}
          </span>
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: '4px',
              fontWeight: 700,
              fontSize: '9px',
              color: '#64748b',
            }}
          >
            <Wheat size={12} color="#10b981" />
            Fórmula / Dieta
          </div>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'M.S. / Custo kg MS',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '3px', alignItems: 'center' }}>
          <span
            style={{
              padding: '2px 8px',
              borderRadius: '6px',
              fontSize: '11px',
              fontWeight: 800,
              background: 'hsl(var(--bg-main))',
              color: 'hsl(var(--text-main))',
              border: '1px solid #e2e8f0',
            }}
          >
            {item.percMS || item.percentual_ms || 0}% MS
          </span>
          <span style={{ fontSize: '12px', fontWeight: 900, color: '#059669' }}>
            R$ {decimal(item.custoMS || 0, 2)}/kg MS
          </span>
          <span style={{ fontSize: '10px', fontWeight: 600, color: '#94a3b8' }}>
            R$ {decimal(item.custo_por_kg || 0, 2)}/kg MN
          </span>
          {item.custo_cadastro_kg != null &&
            Math.abs(Number(item.custo_cadastro_kg) - Number(item.custo_por_kg || 0)) >= 0.005 && (
              <span
                style={{ fontSize: '10px', color: '#94a3b8' }}
                title="Custo médio de hoje dos insumos; o do cadastro da dieta fica como referência"
              >
                no cadastro: R$ {decimal(item.custo_cadastro_kg, 2)}/kg
              </span>
            )}
          {Number(item.versao) > 1 && (
            <span style={{ fontSize: '10px', fontWeight: 700, color: '#6366f1' }}>
              fórmula v{item.versao}
            </span>
          )}
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Consumo Esperado',
      accessor: (item: any) => {
        const ce = item.consumo_esperado;
        return (
          <div style={{ display: 'flex', justifyContent: 'center' }}>
            {ce ? (
              <span
                style={{
                  padding: '3px 10px',
                  borderRadius: '8px',
                  fontSize: '11px',
                  fontWeight: 800,
                  background: 'hsl(217 91% 50% / 0.1)',
                  color: 'hsl(217 91% 45%)',
                  border: '1px solid hsl(217 91% 50% / 0.2)',
                }}
              >
                {quantia(ce)} {rotuloConsumo(item)}
              </span>
            ) : (
              <span style={{ fontSize: '10px', color: '#94a3b8', fontStyle: 'italic' }}>
                Não definido
              </span>
            )}
          </div>
        );
      },
      align: 'center' as const,
    },
    {
      header: 'Ingredientes',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span style={{ fontSize: '11px', fontWeight: 700, color: 'hsl(var(--text-muted))' }}>
            {item.ingredientes?.length ?? 0} ingrediente{item.ingredientes?.length !== 1 ? 's' : ''}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Status',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span
            className={`status-pill ${
              item.status === 'active'
                ? 'active'
                : item.status === 'archived'
                  ? 'pending'
                  : 'stopped'
            }`}
          >
            {item.status === 'active'
              ? 'Liberada'
              : item.status === 'archived'
                ? 'Arquivada'
                : 'Bloqueada'}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
  ];

  const tratosColumns = [
    {
      header: 'Data / Hora',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column' }}>
          <span style={{ fontWeight: 700, color: 'hsl(var(--text-main))' }}>
            {new Date(`${item.data_consumo}T12:00:00Z`).toLocaleDateString('pt-BR')}
          </span>
          <span style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
            {item.numero_trato ? `Trato ${item.numero_trato} · ` : ''}
            {item.horario ||
              new Date(item.created_at).toLocaleTimeString('pt-BR', {
                hour: '2-digit',
                minute: '2-digit',
              })}
          </span>
        </div>
      ),
    },
    {
      header: 'Dieta',
      accessor: (item: any) => (
        <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
          <div
            style={{
              width: '30px',
              height: '30px',
              background: 'hsl(217 91% 50% / 0.1)',
              color: 'hsl(217 91% 50%)',
              borderRadius: '8px',
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
              flexShrink: 0,
            }}
          >
            <Wheat size={15} />
          </div>
          <span style={{ fontWeight: 600, color: 'hsl(var(--text-main))' }}>
            {item.dietas?.nome || 'Sem dieta'}
          </span>
        </div>
      ),
    },
    {
      header: 'Destino',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '1px' }}>
          <span style={{ fontWeight: 700, color: 'hsl(var(--text-main))' }}>
            {item.lotes ? item.lotes.nome : item.animais ? item.animais.brinco : 'Não especificado'}
          </span>
          <span style={{ fontSize: '10px', color: 'hsl(var(--text-muted))', fontWeight: 600 }}>
            {item.lotes
              ? `Lote${item.animais_count > 1 ? ` · ${quantos(item.animais_count, 'animal', 'animais')}` : ''}`
              : item.animais
                ? `${item.animais.raca || 'Animal'}`
                : ''}
          </span>
        </div>
      ),
    },
    {
      header: 'Depósito de Origem',
      accessor: (item: any) => (
        <span style={{ fontSize: '12px', fontWeight: 600, color: 'hsl(var(--text-muted))' }}>
          {item.depositos?.nome || '—'}
        </span>
      ),
      align: 'center' as const,
    },
    {
      header: 'Qtd. (kg)',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column' }}>
          <span style={{ fontWeight: 800, color: '#059669' }}>
            {decimal(item.quantidade_kg, 2)} kg
          </span>
          {item.sobra_kg != null && (
            <span
              style={{ fontSize: '11px', color: 'hsl(var(--text-muted))', whiteSpace: 'nowrap' }}
            >
              sobra {Number(item.sobra_kg).toLocaleString('pt-BR', { maximumFractionDigits: 1 })} kg
            </span>
          )}
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Do Previsto',
      accessor: (item: any) => {
        const ef = eficienciaTrato(item.quantidade_kg, item.previsto_kg);
        return ef == null ? (
          '—'
        ) : (
          <div style={{ display: 'flex', flexDirection: 'column' }}>
            <span style={{ fontWeight: 700, color: eficienciaNoAlvo(ef) ? '#15803d' : '#b45309' }}>
              {ef.toFixed(0)}%
            </span>
            <span style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
              de {decimal(item.previsto_kg, 1)} kg
            </span>
          </div>
        );
      },
      align: 'center' as const,
    },
    {
      header: 'Custo Gerado',
      accessor: (item: any) => (
        <span style={{ fontWeight: 700, color: 'hsl(var(--text-main))' }}>
          {Number(item.valor_total_consumido).toLocaleString('pt-BR', {
            style: 'currency',
            currency: 'BRL',
          })}
        </span>
      ),
      align: 'right' as const,
    },
  ];

  const insumosColumns = [
    {
      header: 'Insumo / Matéria Prima',
      accessor: (item: any) => (
        <div style={{ display: 'flex', alignItems: 'center', gap: '12px' }}>
          <div
            className="icon-wrapper"
            style={{
              background: 'rgba(16, 185, 129, 0.1)',
              color: '#10b981',
              padding: '8px',
              borderRadius: '8px',
            }}
          >
            <Package size={18} />
          </div>
          <div style={{ display: 'flex', flexDirection: 'column' }}>
            <span style={{ fontWeight: 600, color: 'hsl(var(--text-main))' }}>{item.nome}</span>
            <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
              Estoque: {quantia(item.estoque_atual)} {item.unidade_medida || 'kg'}
            </span>
          </div>
        </div>
      ),
    },
    {
      header: 'Custo Médio',
      accessor: (item: any) => (
        <span style={{ fontWeight: 600, color: 'hsl(var(--text-main))' }}>
          {Number(item.custo_medio || item.preco_custo || 0).toLocaleString('pt-BR', {
            style: 'currency',
            currency: 'BRL',
          })}{' '}
          / {item.unidade_medida || 'kg'}
        </span>
      ),
      align: 'right' as const,
    },
  ];

  return (
    <div className="nutrition-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[{ label: 'Rebanho', href: '/rebanho/dashboard' }, { label: 'Nutrição' }]}
          />
          <h1 className="page-title">Nutrição</h1>
          <p className="page-subtitle">
            Formulações de precisão, controle de custos e monitoramento de conversão alimentar em
            tempo real.
          </p>
        </div>
        <div className="page-actions">
          {podeEscrever && (
            <button className="glass-btn secondary" onClick={() => setLimitesAbertos(true)}>
              Limites
            </button>
          )}
          <button className="glass-btn secondary" onClick={() => setIsSimulatorOpen(true)}>
            <Scale size={18} />
            Simulador
          </button>

          {podeEscrever && (
            <button className="glass-btn secondary" onClick={() => setIsFeedModalOpen(true)}>
              <Wheat size={18} />
              Lançar trato
            </button>
          )}
          {podeEscrever && (
            <button className="primary-btn" onClick={handleOpenCreate}>
              <Plus size={18} />
              Nova dieta
            </button>
          )}
        </div>
      </header>

      <DicaDePrimeiraVisita tela="trato">
        Lance os quilos fornecidos por lote: o estoque dos ingredientes baixa junto e o custo vai
        para os animais.
      </DicaDePrimeiraVisita>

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
            className={`tauze-tab-item ${activeTab === 'DIETAS' ? 'active' : ''}`}
            onClick={() => setActiveTab('DIETAS')}
          >
            Dietas Ativas
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'INSUMOS' ? 'active' : ''}`}
            onClick={() => setActiveTab('INSUMOS')}
          >
            Matérias Primas
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'TRATOS' ? 'active' : ''}`}
            onClick={() => setActiveTab('TRATOS')}
          >
            Histórico de Tratos
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'COCHO' ? 'active' : ''}`}
            onClick={() => setActiveTab('COCHO')}
          >
            Leitura de Cocho
          </button>
        </div>

        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder={
              activeTab === 'TRATOS'
                ? 'Buscar por dieta, lote ou brinco...'
                : activeTab === 'INSUMOS'
                  ? 'Buscar matéria-prima pelo nome...'
                  : 'Buscar formulação pelo nome...'
            }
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
                const menu = document.getElementById('export-menu-nutrition');
                if (menu) {
                  menu.classList.toggle('active');
                }
              }}
            >
              <FileText size={20} />
            </button>
            <div id="export-menu-nutrition" className="export-menu">
              <button
                onClick={() => {
                  handleExport('csv');
                  document.getElementById('export-menu-nutrition')?.classList.remove('active');
                }}
              >
                Excel (.CSV)
              </button>
              <button
                onClick={() => {
                  handleExport('excel');
                  document.getElementById('export-menu-nutrition')?.classList.remove('active');
                }}
              >
                Excel (.xlsx)
              </button>
              <button
                onClick={() => {
                  handleExport('pdf');
                  document.getElementById('export-menu-nutrition')?.classList.remove('active');
                }}
              >
                PDF
              </button>
            </div>
          </div>
        </div>
      </div>

      <NutritionFilterModal
        isOpen={showAdvancedFilters}
        onClose={() => setShowAdvancedFilters(false)}
        filters={filterValues}
        setFilters={setFilterValues}
        availableIngredients={availableIngredients}
      />

      <div className="management-content">
        {activeTab === 'DIETAS' ? (
          <ModernTable
            mobileCards
            emptyState={
              error ? (
                <EmptyState
                  title="Não foi possível carregar as dietas"
                  description={`${error} Suas dietas não foram apagadas: tente novamente.`}
                  actionLabel="Tentar novamente"
                  onAction={refresh}
                  icon={Utensils}
                />
              ) : (
                <EmptyState
                  title="Nenhuma dieta formulada"
                  description="Não há formulações registradas para esta unidade."
                  actionLabel={podeEscrever ? 'Nova Dieta' : undefined}
                  onAction={podeEscrever ? handleOpenCreate : undefined}
                  icon={Utensils}
                />
              )
            }
            data={filteredDiets}
            columns={tableColumns}
            loading={loading}
            hideHeader={true}
            totalCount={totalCount}
            currentPage={page}
            onPageChange={setPage}
            itemsPerPage={pageSize}
            searchPlaceholder="Buscar formulação pelo nome..."
            actions={(item) => (
              <div className="modern-actions">
                <button
                  className="action-dot info"
                  onClick={() => handleViewHistory(item.id)}
                  title="Histórico"
                >
                  <History size={18} />
                </button>
                {can('bovinocultura_nutricao', 'write') && (
                  <button
                    className="action-dot edit"
                    onClick={() => handleOpenEdit(item)}
                    title="Editar"
                  >
                    <Edit3 size={18} />
                  </button>
                )}
                {can('bovinocultura_nutricao', 'delete') && (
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
        ) : activeTab === 'COCHO' ? (
          <LeituraCochoPanel
            tenantId={activeTenantId as string | null}
            fazendaId={(activeFarmId as string | null) ?? null}
            podeEscrever={podeEscrever}
            onSobra={setSobraAlvo}
            onLancarTrato={() => setIsFeedModalOpen(true)}
          />
        ) : activeTab === 'INSUMOS' ? (
          <ModernTable
            mobileCards
            emptyState={
              <EmptyState
                title="Nenhuma matéria prima cadastrada"
                description="Cadastre insumos nutricionais no módulo de Estoque para visualizá-los aqui."
                actionLabel={can('logistica_armazens', 'read') ? 'Ir para Estoque' : undefined}
                onAction={
                  can('logistica_armazens', 'read') ? () => navigate('/estoque/insumo') : undefined
                }
                icon={Package}
              />
            }
            data={insumosList}
            columns={insumosColumns}
            loading={isLoadingInsumos}
            hideHeader={true}
            totalCount={insumosTotal}
            currentPage={insumosPage}
            onPageChange={setInsumosPage}
            itemsPerPage={insumosPageSize}
          />
        ) : (
          <>
            <NutricaoPorLote
              tenantId={activeTenantId as string | null}
              fazendaId={(activeFarmId as string | null) ?? null}
              especieId={especieId}
            />
            <div className="tauze-controls-row">
              <label className="barra-campo">
                De
                <DateInput
                  className="tauze-input"
                  value={tratosIni}
                  max={tratosFim || hojeISO}
                  onChange={(e) => setTratosIni(e.target.value)}
                  style={{ width: '150px' }}
                />
              </label>
              <label className="barra-campo">
                Até
                <DateInput
                  className="tauze-input"
                  value={tratosFim}
                  min={tratosIni || undefined}
                  max={hojeISO}
                  onChange={(e) => setTratosFim(e.target.value)}
                  style={{ width: '150px' }}
                />
              </label>
              <label className="barra-campo">
                Lote
                <select
                  className="tauze-input"
                  value={tratosLote}
                  onChange={(e) => setTratosLote(e.target.value)}
                  style={{ minWidth: '170px' }}
                >
                  <option value="">Todos os lotes</option>
                  {lotesSimulador.map((l: any) => (
                    <option key={l.id} value={l.id}>
                      {l.nome}
                    </option>
                  ))}
                </select>
              </label>
              <label className="barra-campo">
                Dieta
                <select
                  className="tauze-input"
                  value={tratosDieta}
                  onChange={(e) => setTratosDieta(e.target.value)}
                  style={{ minWidth: '170px' }}
                >
                  <option value="">Todas as dietas</option>
                  {(dietasOpcoes || []).map((d) => (
                    <option key={d.id} value={d.id}>
                      {d.nome}
                    </option>
                  ))}
                </select>
              </label>
              <button
                type="button"
                className="icon-btn-secondary com-numero"
                onClick={() => {
                  setTratosIni(periodoPadraoTratos(hojeISO).ini);
                  setTratosFim(hojeISO);
                  setTratosLote('');
                  setTratosDieta('');
                  setSearchTerm('');
                }}
              >
                Últimos 7 dias
              </button>
              <span className="barra-texto">
                {concordar(`${tratosTotal.toLocaleString('pt-BR')} trato(s) no período`)}
              </span>
            </div>
            <ModernTable
              mobileCards
              emptyState={
                <EmptyState
                  title={
                    tratosError ? 'Não foi possível carregar os tratos' : 'Nenhum trato registrado'
                  }
                  description={
                    tratosError
                      ? `Erro ao consultar o histórico: ${(tratosError as any)?.message || 'tente novamente.'}`
                      : 'Você ainda não possui histórico de tratos e consumos para esta unidade.'
                  }
                  actionLabel={podeEscrever ? 'Lançar Trato' : undefined}
                  onAction={podeEscrever ? () => setIsFeedModalOpen(true) : undefined}
                  icon={Wheat}
                />
              }
              data={filteredTratos}
              columns={tratosColumns}
              loading={isLoadingTratos}
              hideHeader={true}
              totalCount={tratosTotal}
              currentPage={tratosPage}
              onPageChange={setTratosPage}
              itemsPerPage={tratosPageSize}
              actions={(item: any) =>
                !item.trato_id ? (
                  <span
                    style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}
                    title="Lançado antes de o sistema ligar o trato à saída do estoque. Para corrigir o saldo, faça um ajuste de inventário."
                  >
                    Trato antigo
                  </span>
                ) : (
                  <div className="modern-actions">
                    {podeEscrever && (
                      <button
                        className="action-dot info"
                        onClick={() =>
                          setSobraAlvo({
                            trato_id: item.trato_id,
                            destino: item.lotes?.nome || item.animais?.brinco || '—',
                            data: String(item.data_consumo).split('-').reverse().join('/'),
                            numero: item.numero_trato,
                            fornecido_kg: Number(item.quantidade_kg) || 0,
                            sobra_kg: item.sobra_kg,
                          })
                        }
                        title="Registrar sobra de cocho"
                      >
                        <Scale size={18} />
                      </button>
                    )}
                    {podeEscrever && (
                      <button
                        className="action-dot edit"
                        onClick={() =>
                          setDataAlvo({
                            trato_id: item.trato_id,
                            dieta: item.dietas?.nome || 'Sem dieta',
                            destino: item.lotes?.nome || item.animais?.brinco || '—',
                            data: item.data_consumo,
                          })
                        }
                        title="Mudar a data do trato"
                      >
                        <CalendarClock size={18} />
                      </button>
                    )}
                    {can('bovinocultura_nutricao', 'delete') && (
                      <button
                        className="action-dot delete"
                        onClick={() =>
                          setEstornoAlvo({
                            trato_id: item.trato_id,
                            dieta: item.dietas?.nome || 'Sem dieta',
                            destino:
                              item.lotes?.nome || item.animais?.brinco || 'Destino não informado',
                            data: new Date(`${item.data_consumo}T12:00:00Z`).toLocaleDateString(
                              'pt-BR'
                            ),
                            kg: Number(item.quantidade_kg) || 0,
                          })
                        }
                        title="Estornar trato (devolve o estoque)"
                      >
                        <Undo2 size={18} />
                      </button>
                    )}
                  </div>
                )
              }
            />
          </>
        )}
      </div>

      <DietForm
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        actionId={formActionId}
        onSubmit={handleSubmit}
        initialData={selectedDiet}
        loading={saveDietMutation.isPending}
      />

      <HistoryModal
        isOpen={isHistoryModalOpen}
        onClose={() => setIsHistoryModalOpen(false)}
        title="Dossiê Nutricional"
        subtitle="Rastreabilidade de consumo e lotes atendidos"
        items={historyItems}
        loading={historyLoading}
      />

      <NutricaoParametrosModal
        aberto={limitesAbertos}
        tenantId={(activeTenantId as string) ?? ''}
        fazendaId={(activeFarmId as string | null) ?? null}
        onClose={() => setLimitesAbertos(false)}
      />
      <NutritionSimulatorModal
        isOpen={isSimulatorOpen}
        onClose={() => setIsSimulatorOpen(false)}
        diets={((dietsMeta?.dietasSimulador as any[] | undefined) || diets) as any}
        lotes={lotesSimulador}
      />

      <BatchFeedForm
        isOpen={isFeedModalOpen && podeEscrever}
        onClose={fecharTrato}
        onSubmit={handleFeedSubmit}
      />

      <SobraTratoModal
        alvo={sobraAlvo}
        ocupado={sobraMutation.isPending}
        onCancel={() => setSobraAlvo(null)}
        onConfirm={(sobraKg) =>
          sobraAlvo && sobraMutation.mutate({ tratoId: sobraAlvo.trato_id, sobraKg })
        }
      />

      <DataTratoModal
        alvo={dataAlvo}
        ocupado={dataMutation.isPending}
        onCancel={() => setDataAlvo(null)}
        onConfirm={(novaData) =>
          dataAlvo && dataMutation.mutate({ tratoId: dataAlvo.trato_id, novaData })
        }
      />

      <EstornoTratoModal
        trato={estornoAlvo}
        loading={estornarMutation.isPending}
        onCancel={() => setEstornoAlvo(null)}
        onConfirm={(motivo) =>
          estornoAlvo && estornarMutation.mutate({ tratoId: estornoAlvo.trato_id, motivo })
        }
      />
    </div>
  );
};
