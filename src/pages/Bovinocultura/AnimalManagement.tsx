import { decimal, quantia } from '../../utils/format';
import { concordar, quantos } from '../../lib/concordar';
import React, { useState, useEffect, useMemo, useCallback } from 'react';
import { usePersistentState } from '../../hooks/usePersistentState';
import { useDebounce } from '../../hooks/useDebounce';

import { useNavigate, useSearchParams } from 'react-router-dom';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useReportData } from '../../hooks/useReportData';
import { elegivelAbate, metaAbateKg, projectDaysToTarget } from '../../utils/zootecnia';

/**
 * Projeção de abate da lista: mesma meta do selo "PRONTO" e do dossiê (metaAbateKg), com o GMD
 * de 90 dias do animal. A view antiga usava fazendas.peso_meta_abate (500 kg fixo) e divergia.
 */
const projecaoAbate = (
  item: any,
  pesoBoiGordo: number | null | undefined
): { dias: number; data: string } | null => {
  const peso = Number(item.computedWeight ?? item.computed_weight ?? 0);
  if (!(peso > 0)) {
    return null;
  }
  const dias = projectDaysToTarget(
    peso,
    metaAbateKg(item.raca, item.sexo, pesoBoiGordo),
    Number(item.computed_gmd)
  );
  if (dias == null) {
    return null;
  }
  const d = new Date();
  d.setDate(d.getDate() + dias);
  const p = (n: number) => String(n).padStart(2, '0');
  return { dias, data: `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}` };
};
import { useParametrosPecuaria } from '../../hooks/useParametrosPecuaria';
import { showValidationAlert } from '../../utils/validationAlert';
import {
  Plus,
  Scale,
  Activity,
  Beef,
  TrendingUp,
  Trash2,
  Search,
  Filter,
  Eye,
  FileText,
  Edit3,
  LayoutGrid,
  List as ListIcon,
  Truck,
  Calendar,
  Upload,
  Skull,
  ShieldCheck,
  X,
  ShieldAlert,
} from 'lucide-react';
import {
  calculateIdadeMeses,
  categoriaExibidaDaLinha,
  eraDoAnimal,
  rotuloEra,
  inteiroDeCorte,
  statusDoAnimal,
  animalPodeReceberBaixa,
  complementoDoBrinco,
  mensagemBrincoRepetido,
  totalParaPaginacao,
} from '../../utils/animalUtils';

import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { AnimalForm } from '../../components/Forms/AnimalForm';
import { AnimalFilterModal } from './components/AnimalFilterModal';
import { QuickManejoModal } from './components/QuickManejoModal';
import { AnimalImportModal } from './components/AnimalImportModal';
import {
  enfileirarOuExecutar,
  guardarNoAparelho,
  type PesagemRow,
} from '../../lib/offlineJobHandlers';
import { ImportPesagensModal } from './components/ImportPesagensModal';
import { AnimalBaixaModal } from './components/AnimalBaixaModal';
import { CastracaoDescarteModal, type AcaoCurral } from './components/CastracaoDescarteModal';
import { QuarentenaModal, type AcaoQuarentena } from './components/QuarentenaModal';
import { liberarQuarentenaVencida } from './PurchaseManagement/utils/quarentena';
import { supabase } from '../../lib/supabase';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { VirtualGrid } from '../../components/UI/VirtualGrid';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { useViewMode } from '../../hooks/useViewMode';
import { useTenantCore } from '../../contexts/TenantContext';
import { hasDraftForKey } from '../../hooks/useFormDraft';
import { RomaneioEmbarqueModal } from '../../components/Modals/RomaneioEmbarqueModal';
import toast from 'react-hot-toast';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useConfirm } from '../../contexts/ConfirmContext';
import { usePermissions } from '../../hooks/usePermissions';
import { formatDateBR, getTodayStr } from '../../utils/date';

interface Animal {
  id: string;
  brinco: string;
  raca: string;
  sexo: string;
  status: string;
  lote?: string;
  categoria?: string;
  peso_atual?: number;
  peso_inicial?: number;
  data_nascimento?: string;
  data_nascimento_estimada?: boolean;
  fazenda_nome?: string;
  data_entrada?: string;
  gmd_periodo?: number;
  tenant_id?: string;
  fazenda_id?: string;
  sanidade_ok?: boolean;
  created_at?: string;
  isSanitaryBlocked?: boolean;
  computed_weight?: number;
  computed_age_months?: number;
  computed_gain?: number;
  computed_gmd?: number;
  gmd_data_ini?: string | null;
  gmd_data_fim?: string | null;
  gmd_dias?: number | null;
  castrado?: boolean | null;
  finalidade?: string | null;
  computed_days_on_farm?: number;
  computed_dias_abate?: number;
  data_estimada_abate?: string;
  [key: string]: unknown;
}

const PAGE_SIZES = [25, 50, 100] as const;

// REB-20: grupos de status por aba. "Todos" não filtra por grupo.
const GRUPOS_STATUS: Record<string, string[] | undefined> = {
  NO_REBANHO: ['ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO'],
  QUARENTENA: ['QUARENTENA'],
  EM_MOVIMENTO: ['EM_EMBARQUE', 'EM_TRANSITO'],
  // V-12: comprado que ainda não chegou não é rebanho nem quarentena
  A_CHEGAR: ['A_CHEGAR'],
  SAIDAS: ['VENDIDO', 'ABATIDO', 'MORTO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO'],
  TODOS: undefined,
};
const EXPORT_PAGE_SIZE = 1000;
/** Manejo em massa renderiza um campo por animal: acima disso a tela fica inutilizável. */
const MAX_MANEJO_MASSA = 500;

/** Classe da pílula de status, sem depender de caixa (o banco grava ATIVO; legado tem "Ativo"). */
function statusPillClass(status: unknown): 'active' | 'warning' | 'stopped' | 'neutral' {
  switch (statusDoAnimal(status)) {
    case 'ATIVO':
      return 'active';
    case 'QUARENTENA':
    case 'EM_EMBARQUE':
    case 'EM_TRANSITO':
    case 'A_CHEGAR':
      return 'warning';
    case 'MORTO':
    case 'DESCARTADO':
    case 'EXTRAVIADO':
      return 'stopped';
    default:
      return 'neutral';
  }
}

/** O handler de animais é pesado: só entra no bundle da tela quando a carência/exportação precisam. */
let handlersBovinoPromise: Promise<
  typeof import('../../hooks/report-handlers/bovinocultura')
> | null = null;
const carregarHandlersBovino = () => {
  handlersBovinoPromise ??= import('../../hooks/report-handlers/bovinocultura');
  return handlersBovinoPromise;
};

const statusRotulo = (status: unknown): string =>
  statusDoAnimal(status).replace(/_/g, ' ') || 'N/I';

const fmtDM = (iso?: string | null) => {
  const [, m, d] = String(iso ?? '')
    .slice(0, 10)
    .split('-');
  return d && m ? `${d}/${m}` : '';
};

export const AnimalManagement: React.FC = () => {
  const { confirm, askText } = useConfirm();
  const { can } = usePermissions();
  const podeEscrever = can('bovinocultura_animais', 'write');
  // Quarentena é decisão sanitária: mesma permissão exigida no servidor.
  const podeQuarentena = can('bovinocultura_sanidade', 'write');
  const [quarentena, setQuarentena] = useState<{
    acao: AcaoQuarentena;
    animais: Animal[];
  } | null>(null);
  const [acaoCurral, setAcaoCurral] = useState<{ acao: AcaoCurral; animais: Animal[] } | null>(
    null
  );
  const podeExcluir = can('bovinocultura_animais', 'delete');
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
  const [searchTerm, setSearchTerm] = useState('');
  const debouncedSearchTerm = useDebounce(searchTerm, 500);
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [selectedAnimal, setSelectedAnimal] = useState<any>(null);
  const [formActionId, setFormActionId] = useState<number>(0);
  const [nasceuHoje, setNasceuHoje] = useState(false);
  // sem rede a lista vem vazia: dizer "nenhum animal cadastrado" assustaria quem está no pasto
  const vazio =
    typeof navigator !== 'undefined' && navigator.onLine === false
      ? {
          titulo: 'Sem sinal',
          texto:
            'A lista de animais precisa de conexão. Os lançamentos do Modo Campo continuam funcionando.',
        }
      : {
          titulo: 'Nenhum animal cadastrado',
          texto:
            'Não há animais registrados para esta unidade. Inicie o controle do rebanho cadastrando o primeiro animal.',
        };
  const [isManejoModalOpen, setIsManejoModalOpen] = useState(false);
  const [manejoAnimals, setManejoAnimals] = useState<any[]>([]);
  // Seleção guardada como mapa id → animal: sobrevive à troca de página e alimenta o Manejo/Baixa
  const [selectedMap, setSelectedMap] = useState<Record<string, Animal>>({});
  const selectedAnimalIds = useMemo(() => Object.keys(selectedMap), [selectedMap]);
  const [allFilterSelected, setAllFilterSelected] = useState(false);
  const [selectingAll, setSelectingAll] = useState(false);
  // O assistente de primeiros passos (SAAS-15) abre a tela já com a importação de planilha (?importar=1)
  const [isImportOpen, setIsImportOpen] = useState(
    () => new URLSearchParams(window.location.search).get('importar') === '1'
  );
  const [isImportPesagensOpen, setIsImportPesagensOpen] = useState(false);
  const [baixaAnimals, setBaixaAnimals] = useState<Animal[]>([]);
  const [isBaixaOpen, setIsBaixaOpen] = useState(false);
  // REB-20: a lista abre em "No rebanho" (quem está na fazenda); as saídas ficam em aba própria.
  // Chaves novas (_v2): a preferência antiga era "Todos" + só aptos e escondia animais sem aviso.
  const [activeTab, setActiveTab] = usePersistentState<
    'NO_REBANHO' | 'QUARENTENA' | 'EM_MOVIMENTO' | 'A_CHEGAR' | 'SAIDAS' | 'TODOS'
  >('AnimalManagement_activeTab_v2', 'NO_REBANHO');
  // Aba ou busca sem resultado não é fazenda sem animais
  const vazioDaTela =
    vazio.titulo === 'Nenhum animal cadastrado' &&
    (activeTab !== 'NO_REBANHO' || !!searchTerm.trim())
      ? {
          titulo: 'Nenhum animal aqui',
          texto: searchTerm.trim()
            ? 'Nenhum animal corresponde à busca nesta aba.'
            : 'Não há animais nesta situação agora. Veja as outras abas.',
        }
      : vazio;
  const [showRomaneio, setShowRomaneio] = useState(false);
  const [showAdvancedFilters, setShowAdvancedFilters] = useState(false);
  const [filterValues, setFilterValues] = usePersistentState('AnimalManagement_filterValues_v2', {
    status: 'all',
    sexo: 'all',
    lote: 'all',
    racas: [] as string[],
    minWeight: 0,
    maxWeight: 0,
    idadeMin: 0,
    idadeMax: 0,
    semLote: false,
    semPasto: false,
    semPesagemDias: 0,
    origem: 'all',
    finalidade: 'all',
    sanidadeOk: false,
  });
  const [ordenacao, setOrdenacao] = useState<{ key: string; dir: 'asc' | 'desc' }>({
    key: 'brinco',
    dir: 'asc',
  });

  const [page, setPage] = useState(1);
  const [pageSizeSalvo, setPageSize] = usePersistentState<number>('AnimalManagement_pageSize', 50);
  const pageSize = (PAGE_SIZES as readonly number[]).includes(pageSizeSalvo) ? pageSizeSalvo : 50;
  const [viewMode, setViewMode] = useViewMode('pecuaria-animal-management', 'grid');

  // Ao abrir a tela: animais com quarentena vencida (da compra ou definida à mão) voltam a ATIVO.
  useEffect(() => {
    if (!activeTenantId) {
      return;
    }
    let cancelado = false;
    liberarQuarentenaVencida(activeTenantId).then((n) => {
      if (cancelado || n <= 0) {
        return;
      }
      toast.success(concordar(`${n} animal(is) saíram da quarentena e voltaram a ATIVO.`));
      queryClient.invalidateQueries({ queryKey: ['report'] });
      queryClient.invalidateQueries({ queryKey: ['animal'] });
    });
    return () => {
      cancelado = true;
    };
  }, [activeTenantId, queryClient]);

  // Auto-reabrir: restaura formulário se existe rascunho (usuário navegou sem cancelar)
  useEffect(() => {
    if (!activeTenantId || isModalOpen || !podeEscrever) {
      return;
    }
    if (!hasDraftForKey(`draft_animal_${activeTenantId}_new`)) {
      return;
    }
    let cancelled = false;
    queueMicrotask(() => {
      if (!cancelled) {
        setIsModalOpen(true);
      }
    });
    return () => {
      cancelled = true;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId]);

  // Server-side filters: pass active filters + searchTerm to the handler
  const serverFilters = useMemo(
    () => ({
      ...filterValues,
      searchTerm: debouncedSearchTerm.trim() || undefined,
      // Normalize tab selection into status filter
      status: filterValues.status,
      // Situação escolhida nos filtros avançados substitui o grupo da aba
      statusList: filterValues.status !== 'all' ? undefined : GRUPOS_STATUS[activeTab],
      orderBy: ordenacao,
    }),
    [filterValues, debouncedSearchTerm, activeTab, ordenacao]
  );

  // Reset page when any filter changes (prevents stale pagination).
  // Ajuste de estado durante a renderização (padrão do React): evita buscar com a página antiga.
  const filterKey = `${debouncedSearchTerm}|${activeTab}|${JSON.stringify(filterValues)}|${ordenacao.key}${ordenacao.dir}`;
  const [prevFilterKey, setPrevFilterKey] = useState(filterKey);
  if (prevFilterKey !== filterKey) {
    setPrevFilterKey(filterKey);
    setPage(1);
    // A seleção valia para o filtro anterior
    setSelectedMap({});
    setAllFilterSelected(false);
  }
  const [prevPageSize, setPrevPageSize] = useState(pageSize);
  if (prevPageSize !== pageSize) {
    setPrevPageSize(pageSize);
    setPage(1);
  }

  const {
    data: _rawAnimals = [],
    stats: _rawStats = [],
    loading = false,
    error = null,
    totalCount = 0,
    meta: _reportMeta,
    refresh,
  } = useReportData('animais', { page, pageSize, filters: serverFilters });

  // Limites de boi gordo/vaca configurados na fazenda (Configurações > Bovinocultura)
  const { pesoBoiGordo, pesoVaca, idadeVaca } = useParametrosPecuaria();
  const limitesCategoria = useMemo(
    () => ({ pesoBoiGordo, pesoVaca, idadeVaca }),
    [pesoBoiGordo, pesoVaca, idadeVaca]
  );

  const animals = _rawAnimals as unknown[] as Animal[];
  const stats = _rawStats as unknown[];

  // Página vazia depois da primeira (o filtro encolheu ou o último item saiu): volta uma página.
  if (!loading && animals.length === 0 && page > 1) {
    setPage(page - 1);
  }

  // Quantos animais estão em carência sanitária de abate (mesma regra da lista/romaneio).
  // Com "apenas animais em dia" ligado (padrão) eles ficam FORA da lista: o chip avisa.
  const { data: carenciaCount = 0 } = useQuery({
    queryKey: ['animais-carencia', activeTenantId, activeFarmId],
    enabled: !!activeTenantId,
    staleTime: 60_000,
    queryFn: async () => {
      const { fetchCarenciaAbate } = await carregarHandlersBovino();
      const r = await fetchCarenciaAbate(activeTenantId as string, activeFarmId || undefined);
      return r.animalIds.size;
    },
  });

  const [searchParams] = useSearchParams();

  const { tenant } = useTenantCore();
  // REB-43: vagas do plano vêm do servidor (animais não excluídos do tenant inteiro), não do total do filtro
  const { data: vagasPlano } = useQuery({
    queryKey: ['animais-vagas', activeTenantId],
    enabled: !!activeTenantId,
    staleTime: 30_000,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('fn_animais_vagas', {
        p_tenant_id: activeTenantId as string,
      });
      if (error) {
        throw error;
      }
      return data as { ilimitado?: boolean; limite?: number; usados?: number; vagas?: number };
    },
  });
  const animalsLimit = vagasPlano?.limite
    ? Number(vagasPlano.limite)
    : tenant?.plan_details?.animals_limit || 999999;
  const animaisUsados = Number(vagasPlano?.usados ?? totalCount);
  const isAnimalLimitReached = !vagasPlano?.ilimitado && animaisUsados >= animalsLimit;
  const usoPlanoPct =
    !vagasPlano?.ilimitado && animalsLimit > 0 && animalsLimit < 999999
      ? (animaisUsados / animalsLimit) * 100
      : 0;

  const handleOpenCreate = () => {
    if (!podeEscrever) {
      return;
    }
    if (isAnimalLimitReached) {
      import('react-hot-toast').then(({ toast }) => {
        toast.error(
          `Limite de ${animalsLimit.toLocaleString('pt-BR')} animais atingido no seu Plano. Faça um Upgrade para cadastrar mais.`,
          { duration: 5000 }
        );
      });
      return;
    }
    setSelectedAnimal(null);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  const handleOpenEdit = (animal: any) => {
    if (!podeEscrever) {
      return;
    }
    setSelectedAnimal(animal);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  // Deep Linking: Abre o animal automaticamente se vier com ?id=
  useEffect(() => {
    // Modo Campo > Nasceu: abre o cadastro (origem Nascido é o padrão do formulário)
    if (searchParams.get('novo') === 'nascimento' && podeEscrever) {
      window.history.replaceState({}, '', window.location.pathname);
      queueMicrotask(() => {
        handleOpenCreate();
        setNasceuHoje(true);
      });
      return;
    }
    const id = searchParams.get('id');
    if (!id || !(animals?.length > 0)) {
      return;
    }
    const animal = animals.find((a) => a.id === id);
    if (!animal) {
      return;
    }
    let cancelled = false;
    queueMicrotask(() => {
      if (cancelled) {
        return;
      }
      handleOpenEdit(animal);
      window.history.replaceState({}, '', window.location.pathname);
    });
    return () => {
      cancelled = true;
    };
  }, [searchParams, animals]);

  const saveAnimalMutation = useMutation({
    mutationFn: async ({ _dataPesagem: dataPesagemEntrada, ...payload }: any) => {
      if (selectedAnimal) {
        // Edição não reenvia campos que o formulário não carrega: `valor_venda` (sempre 0 → apagava
        // a receita de animal vendido), `status`, `peso_inicial` e `tenant_id`.
        const {
          valor_venda: _vv,
          status: _st,
          quarentena_ate: _qa,
          peso_inicial: _pi,
          tenant_id: _tn,
          // REB-04: lote, pasto e fazenda não mudam por edição (Remanejar grava o histórico)
          lote_id: _lt,
          pasto_id: _ps,
          fazenda_id: _fz,
          ...camposEditaveis
        } = payload;
        const { error } = await supabase
          .from('animais')
          .update(camposEditaveis)
          .eq('id', selectedAnimal.id)
          .eq('tenant_id', activeTenantId);
        if (error) {
          throw error;
        }
        return { isUpdate: true, payload };
      }
      // REB-45: o id nasce no aparelho e serve de chave: sem sinal o cadastro fica guardado e sobe
      // uma vez só quando a rede volta (a pesagem de entrada, se houver, é lançada pela pesagem em lote).
      const novoId = crypto.randomUUID();
      let resultado: 'saved' | 'queued';
      try {
        resultado = await enfileirarOuExecutar('cadastrar_animal', {
          tenantId: activeTenantId as string,
          chave: novoId,
          label: `Cadastro · brinco ${payload.brinco}`,
          payload: { row: { id: novoId, ...insertPayload, ...payload } },
        });
      } catch (e: any) {
        throw new Error(e?.message ?? 'Erro ao cadastrar o animal.', { cause: e });
      }
      const pesoEntradaOff = Number(payload.peso_inicial);
      const dataEntradaOff = String(payload.data_entrada || '').slice(0, 10);
      if (resultado === 'queued') {
        // A pesagem de entrada vai junto, na fila, logo depois do cadastro (a fila roda em ordem de criação).
        if (Number.isFinite(pesoEntradaOff) && pesoEntradaOff > 0) {
          const d0 = new Date();
          const hoje0 = `${d0.getFullYear()}-${String(d0.getMonth() + 1).padStart(2, '0')}-${String(d0.getDate()).padStart(2, '0')}`;
          const linha: PesagemRow = {
            tenant_id: activeTenantId as string,
            fazenda_id: (payload.fazenda_id ?? insertPayload.fazenda_id) as string,
            animal_id: novoId,
            peso: pesoEntradaOff,
            data_pesagem: dataPesagemEntrada || dataEntradaOff || hoje0,
            observacao: 'Pesagem de entrada — cadastro',
            tipo: 'ENTRADA',
          };
          await guardarNoAparelho('pesagens_insert', {
            tenantId: activeTenantId as string,
            chave: `${novoId}:entrada`,
            label: `Pesagem de entrada · brinco ${payload.brinco}`,
            payload: { rows: [linha], brincos: { [novoId]: String(payload.brinco) } },
            sentOnce: false,
            motivo: 'Cadastro guardado no aparelho',
          });
        }
        return { isUpdate: false, payload, queued: true as const };
      }
      const criado = {
        id: novoId,
        fazenda_id: (payload.fazenda_id ?? insertPayload.fazenda_id) as string,
        peso_inicial: payload.peso_inicial,
      };
      // Pesagem de entrada: sem ela o primeiro período (entrada até a 1ª pesagem) nunca entrava no
      // GMD e o animal aparecia "Sem pesagem". Compra e importação já faziam isso; o cadastro manual não.
      const pesoEntrada = Number(criado?.peso_inicial);
      const dataEntrada = String(payload.data_entrada || '').slice(0, 10);
      if (criado?.id && Number.isFinite(pesoEntrada) && pesoEntrada > 0) {
        const d = new Date();
        const hoje =
          dataEntrada ||
          `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
        const { error: pesErr } = await supabase.from('pesagens').insert([
          {
            tenant_id: activeTenantId,
            fazenda_id: criado.fazenda_id,
            animal_id: criado.id,
            peso: pesoEntrada,
            data_pesagem: dataPesagemEntrada || hoje,
            observacao: 'Pesagem de entrada — cadastro',
            tipo: 'ENTRADA',
          },
        ]);
        if (pesErr) {
          // O animal já foi cadastrado; a pesagem pode ser lançada depois.
          console.warn('[cadastro] pesagem de entrada não gravada:', pesErr.message);
        }
      }
      return { isUpdate: false, payload };
    },
    onSuccess: (result) => {
      queryClient.invalidateQueries({ queryKey: ['report'] });
      queryClient.invalidateQueries({ queryKey: ['animal'] });
      queryClient.invalidateQueries({ queryKey: ['animais-vagas'] });
      setIsModalOpen(false);

      const isUpdate = result?.isUpdate;
      const payload = result?.payload;

      if ((result as any)?.queued) {
        toast.success(
          'Sem sinal: o cadastro ficou guardado no aparelho e sobe quando a rede voltar.'
        );
        return;
      }
      toast.success(isUpdate ? '✅ Animal atualizado!' : '✅ Animal cadastrado!');

      // Track animal registration event (only for new animals)
      if (!isUpdate && payload) {
        import('../../lib/analytics').then(({ analytics }) => {
          analytics.animalRegistered({
            raca: payload.raca,
            peso: payload.peso_inicial || 0,
            sexo: payload.sexo,
          });
        });
      }
    },
    onError: (err: any) => {
      console.error('ERRO AO SALVAR ANIMAL:', err);
      let msg = err.message;
      if (msg?.includes('violates row-level security policy')) {
        msg =
          'Permissão negada. O sistema tentou salvar mas o banco de dados rejeitou. (A fazenda selecionada pertence ao seu tenant?)';
      }
      msg = mensagemBrincoRepetido(msg) ?? msg;
      toast.error(`Erro ao salvar animal: ${msg}`);
    },
  });

  const handleSubmit = async (formData: any) => {
    // RFID bovino = 15 dígitos (o formulário começa com o prefixo "076"): só prefixo ou vazio = sem RFID;
    // parcial = erro (antes todo animal ia para o banco com brinco_eletronico "076").
    const rfidDigitos = String(formData.brinco_eletronico || '').replace(/\D/g, '');
    if (rfidDigitos.length > 3 && rfidDigitos.length < 15) {
      const m = 'Brinco eletrônico incompleto: informe os 15 dígitos ou deixe em branco.';
      showValidationAlert(m);
      throw new Error(m);
    }
    // REB-40: peso de entrada é opcional, mas quando informado precisa ser plausível
    const pesoInformado = parseFloat(String(formData.peso_inicial).replace(',', '.'));
    if (
      Number.isFinite(pesoInformado) &&
      pesoInformado !== 0 &&
      (pesoInformado < 5 || pesoInformado > 1500)
    ) {
      const m = 'O peso de entrada deve ficar entre 5 e 1500 kg (ou deixe em branco).';
      showValidationAlert(m);
      throw new Error(m);
    }
    const idOficial = String(formData.id_oficial || '').replace(/\D/g, '');
    if (
      formData.id_oficial_tipo &&
      formData.id_oficial_tipo !== 'OUTRO' &&
      idOficial.length !== 15
    ) {
      const m = `${formData.id_oficial_tipo} tem 15 dígitos: confira o número.`;
      showValidationAlert(m);
      throw new Error(m);
    }
    // REB-24: troca de chip de animal já cadastrado passa pela RPC (motivo + auditoria)
    let chipTrocado = false;
    if (selectedAnimal) {
      const atual = String(selectedAnimal.brinco_eletronico || '').replace(/\D/g, '');
      const novo = rfidDigitos.length >= 15 ? rfidDigitos : '';
      if (atual !== novo && atual !== '') {
        const motivo =
          (await askText({
            title: 'Troca do brinco eletrônico',
            description:
              'Informe o motivo da troca (ex.: perda, defeito). Fica registrado na auditoria.',
            confirmText: 'Trocar chip',
            input: { label: 'Motivo', placeholder: 'Ex.: brinco perdido', minLength: 3 },
          })) ?? '';
        if (!motivo) {
          const m = 'A troca do brinco eletrônico exige um motivo.';
          showValidationAlert(m);
          throw new Error(m);
        }
        const { data: chipRes, error: chipErr0 } = await supabase.rpc('trocar_brinco_eletronico', {
          p_animal_id: selectedAnimal.id,
          p_novo: novo || null,
          p_motivo: motivo,
          p_tenant_id: activeTenantId,
        });
        const chipErr =
          chipErr0 ?? (chipRes?.success === false ? new Error(String(chipRes.error)) : null);
        if (chipErr) {
          toast.error(`Erro ao trocar o brinco eletrônico: ${chipErr.message}`);
          throw chipErr;
        }
        chipTrocado = true;
      }
    }
    const payload = {
      ...insertPayload,
      tenant_id: activeTenantId,
      fazenda_id: formData.fazenda_id || insertPayload.fazenda_id || activeFarmId || null,
      lote_id: formData.lote_id || null,
      pasto_id: formData.pasto_id || null,
      brinco: String(formData.brinco ?? '').trim(),
      raca: formData.raca,
      sexo: formData.sexo,
      data_nascimento: formData.data_nascimento || null,
      data_entrada: formData.data_entrada || null,
      castrado: formData.sexo === 'M' ? !!formData.castrado : false,
      data_castracao:
        formData.sexo === 'M' && formData.castrado ? formData.data_castracao || null : null,
      categoria_manual: !!formData.categoria_manual,
      // O banco usa o status em MAIÚSCULAS (ATIVO/QUARENTENA); o formulário mostra "Ativo".
      status: String(formData.status || 'ATIVO').toUpperCase(),
      quarentena_ate:
        String(formData.status || '').toUpperCase() === 'QUARENTENA'
          ? formData.quarentena_ate || null
          : null,
      peso_inicial: Number.isFinite(pesoInformado) ? pesoInformado : 0,
      nome: String(formData.nome || '').trim() || null,
      data_nascimento_estimada: !!formData.data_nascimento_estimada && !!formData.data_nascimento,
      fornecedor_id: formData.fornecedor_id || null,
      origem_parceiro_nome: formData.fornecedor || formData.doador || null,
      origem_documento: formData.nota_fiscal || null,
      mae_id: formData.mae_id || null,
      pai_id: formData.pai_id || null,
      pai_nome_externo: formData.pai_id ? null : formData.pai_nome_externo || null,
      id_oficial: formData.id_oficial_tipo ? idOficial || null : null,
      id_oficial_tipo: formData.id_oficial_tipo || null,
      id_oficial_data: formData.id_oficial_tipo ? formData.id_oficial_data || null : null,
      pelagem: formData.pelagem,
      origem: formData.origem,
      mae_brinco: formData.mae_brinco,
      pai_brinco: formData.pai_brinco,
      tipo_parto: formData.tipo_parto || null,
      tipo_concepcao: formData.tipo_concepcao || null,
      valor_compra: parseFloat(formData.valor_compra) || 0,
      valor_venda: parseFloat(formData.valor_venda) || 0,
      categoria: formData.categoria,
      finalidade: formData.finalidade,
      ...(chipTrocado
        ? {}
        : { brinco_eletronico: rfidDigitos.length >= 15 ? formData.brinco_eletronico : null }),
      especie_id: formData.especie_id || 'bovino',
      aptidao_id: formData.aptidao_id || 'corte',
    };

    // A data da pesagem não é coluna de animais: viaja à parte.
    delete (payload as Record<string, unknown>).data_pesagem_entrada;
    await saveAnimalMutation.mutateAsync({
      ...payload,
      _dataPesagem: formData.data_pesagem_entrada || getTodayStr(),
    });
  };

  const isSubmitting = saveAnimalMutation.isPending;

  /**
   * Percorre TODAS as páginas do filtro atual, com o MESMO handler e os mesmos filtros da tela
   * (busca, aba/status, sexo, raças, lote, peso mínimo e "apenas em dia"), já com o nome do lote,
   * o GMD e a carência de abate reais. O handler engole erros e devolve `stats` vazio: tratamos
   * isso como falha, para nunca entregar uma lista truncada como se fosse completa.
   */
  const carregarTodosDoFiltro = async (onProgress?: (n: number) => void): Promise<Animal[]> => {
    const { animais: animaisHandler } = await carregarHandlersBovino();
    const todos: Animal[] = [];
    for (let p = 1; p <= 100; p++) {
      const r = await animaisHandler(
        activeTenantId as string,
        activeFarmId || undefined,
        p,
        EXPORT_PAGE_SIZE,
        serverFilters
      );
      if (!r.stats || r.stats.length === 0) {
        throw new Error(
          'A consulta ao banco falhou no meio do caminho. Nada foi exportado para não entregar dados incompletos.'
        );
      }
      const rows = (r.data ?? []) as unknown as Animal[];
      todos.push(...rows);
      onProgress?.(todos.length);
      if (rows.length < EXPORT_PAGE_SIZE) {
        return todos;
      }
    }
    throw new Error('O filtro tem mais de 100.000 animais: refine os filtros antes de exportar.');
  };

  const handleExport = async (format: 'csv' | 'excel' | 'pdf') => {
    if (!activeTenantId) {
      return;
    }
    toast.loading('Buscando os animais do filtro atual...', { id: 'export-toast' });
    try {
      const todos = await carregarTodosDoFiltro((n) =>
        toast.loading(`Buscando os animais do filtro atual... ${n.toLocaleString('pt-BR')}`, {
          id: 'export-toast',
        })
      );
      if (todos.length === 0) {
        toast.error('Nenhum animal no filtro atual para exportar.', { id: 'export-toast' });
        return;
      }
      if (format === 'pdf' && todos.length > 3000) {
        toast.dismiss('export-toast');
        const ok = await confirm({
          title: 'PDF muito grande',
          description: `O filtro tem ${quantos(todos.length, 'animal', 'animais')}. O PDF pode demorar e ficar pesado: prefira Excel ou CSV. Gerar o PDF mesmo assim?`,
          confirmText: 'Gerar PDF',
          cancelText: 'Cancelar',
          variant: 'danger',
        });
        if (!ok) {
          return;
        }
        toast.loading('Gerando o PDF...', { id: 'export-toast' });
      }

      const exportData = todos.map((item: any) => {
        const pesoAtual = Number(
          item.computed_weight ?? (item.peso_atual || item.peso_inicial || 0)
        );
        const arrobas = pesoAtual > 0 ? Number((pesoAtual / 30).toFixed(2)) : 'Sem pesagem';
        const idadeMeses = Number(
          item.computed_age_months ?? calculateIdadeMeses(item.data_nascimento)
        );
        const gmd = Number(item.computed_gmd);
        return {
          Brinco: item.brinco,
          Brinco_Eletronico: item.brinco_eletronico || '',
          Categoria: categoriaExibidaDaLinha(item, limitesCategoria),
          Era: rotuloEra(eraDoAnimal(idadeMeses)),
          Castrado: item.sexo === 'M' ? (item.castrado ? 'Sim' : 'Não') : '',
          Descarte: String(item.finalidade ?? '').toLowerCase() === 'descarte' ? 'Sim' : '',
          Raca: item.raca,
          Sexo: item.sexo === 'M' ? 'Macho' : item.sexo === 'F' ? 'Fêmea' : 'N/I',
          Idade: item.data_nascimento ? `${idadeMeses} meses` : 'N/I',
          Peso_Atual_kg: pesoAtual > 0 ? pesoAtual : 'Sem pesagem',
          Arrobas_30kg: arrobas,
          GMD_kg_dia: item.gmd_dias ? Number(gmd.toFixed(3)) : 'Sem base',
          GMD_periodo: item.gmd_dias
            ? `${String(item.gmd_data_ini).slice(0, 10)} a ${String(item.gmd_data_fim).slice(0, 10)} (${quantos(item.gmd_dias, 'dia', 'dias')})`
            : '',
          Status: statusRotulo(item.status),
          Lote: item.lote && item.lote !== '---' ? item.lote : 'N/A',
          Data_Nascimento: item.data_nascimento || 'N/I',
          Data_Entrada:
            item.data_entrada || (item.created_at ? String(item.created_at).slice(0, 10) : 'N/I'),
          Carencia_Sanitaria: item.isSanitaryBlocked ? 'Em carência' : 'Liberado',
        };
      });

      if (format === 'csv') {
        exportToCSV(exportData, 'inventario_animais');
      } else if (format === 'excel') {
        exportToExcel(exportData, 'inventario_animais');
      } else if (format === 'pdf') {
        exportToPDF(exportData, 'inventario_animais', 'Inventário de Animais');
      }
      const ocultos =
        serverFilters.sanidadeOk === true && carenciaCount > 0
          ? ` Animais em carência (${carenciaCount.toLocaleString('pt-BR')}) ficaram de fora: desligue "apenas animais em dia" para incluí-los.`
          : '';
      toast.success(
        concordar(
          `Exportação concluída: ${exportData.length.toLocaleString('pt-BR')} animal(is), com os filtros da tela.${ocultos}`
        ),
        { id: 'export-toast', duration: ocultos ? 8000 : 4000 }
      );
    } catch (err: any) {
      toast.error(`Erro ao exportar: ${err.message}`, { id: 'export-toast' });
    }
  };

  const deleteAnimalMutation = useMutation({
    mutationFn: async (id: string) => {
      // Soft-delete via RPC transacional: a assinatura real é (p_id, p_tenant_id)
      const { error } = await supabase.rpc('rpc_soft_delete_animal', {
        p_id: id,
        p_tenant_id: activeTenantId,
      });
      if (error) {
        throw error;
      }
    },
    onMutate: async (deletedId) => {
      // Cancelar qualquer refetch que possa sobrescrever o update otimista
      await queryClient.cancelQueries({ queryKey: ['report'] });

      // Salvar snapshot do estado anterior
      const previousQueries = queryClient.getQueriesData({ queryKey: ['report'] });

      // Atualizar o cache otimisticamente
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
      toast.success('✅ Animal excluído!');
      // Disparar background fetch para garantir que a paginação se reajuste
      queryClient.invalidateQueries({ queryKey: ['report'] });
      queryClient.invalidateQueries({ queryKey: ['animal'] });
    },
    onError: (err: any, deletedId, context: any) => {
      // Reverter se der erro
      if (context?.previousQueries) {
        context.previousQueries.forEach(([queryKey, data]: any) => {
          queryClient.setQueryData(queryKey, data);
        });
      }
      toast.error(`❌ Erro ao excluir animal: ${err.message}`);
    },
  });

  const handleDelete = async (id: string) => {
    if (!podeExcluir) {
      return;
    }
    const brincoExcluir = (animals ?? []).find((a: any) => a.id === id)?.brinco;
    const isConfirmed = await confirm({
      title: 'Atenção',
      description: brincoExcluir
        ? `Tem certeza que deseja excluir o animal #${brincoExcluir}?`
        : 'Tem certeza que deseja excluir este animal?',
      confirmText: 'Confirmar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }
    deleteAnimalMutation.mutate(id);
  };

  // Client-side filter was removed. All filtering is now handled server-side via `serverFilters`
  // passed to useReportData to ensure pagination works correctly.
  const processedAnimals = useMemo(() => {
    const rawList = animals || [];
    return rawList.map((item) => {
      // Usa campos calculados no DB (vw_animais_metricas_dashboard) se disponíveis, com fallback client-side
      const currentWeight = item.computed_weight ?? (item.peso_atual || item.peso_inicial || 0);
      const ageMonths = item.computed_age_months ?? calculateIdadeMeses(item.data_nascimento);
      // Mesma regra da exportação e da busca: respeita categoria_manual, castração e partos
      const categoriaBase = categoriaExibidaDaLinha(item, limitesCategoria);
      const category = inteiroDeCorte(item, categoriaBase, Number(ageMonths))
        ? `${categoriaBase} (inteiro)`
        : categoriaBase;
      const era = rotuloEra(eraDoAnimal(Number(ageMonths)));
      const gain = item.computed_gain ?? currentWeight - (item.peso_inicial || 0);
      const daysOnFarm =
        (item.computed_days_on_farm != null
          ? Math.floor(Number(item.computed_days_on_farm))
          : null) ??
        (item.created_at
          ? Math.floor(
              (new Date().getTime() - new Date(item.created_at).getTime()) / (1000 * 3600 * 24)
            )
          : 0);

      const ageStr = item.data_nascimento ? `${ageMonths} meses` : 'N/I';

      return {
        ...item,
        computedWeight: currentWeight,
        computedAgeMonths: ageMonths,
        computedCategory: category,
        computedEra: era,
        emDescarte: String(item.finalidade ?? '').toLowerCase() === 'descarte',
        computedGain: gain,
        computedAgeStr: ageStr,
        computedDaysOnFarm: daysOnFarm,
      };
    });
  }, [animals, limitesCategoria]);

  const filteredAnimals = processedAnimals;

  // Total para a paginação (o handler devolve o rebanho vivo, não o total do filtro)
  const totalPaginacao = totalParaPaginacao(
    totalCount,
    page,
    pageSize,
    filteredAnimals.length,
    typeof _reportMeta?.filteredCount === 'number' ? _reportMeta.filteredCount : undefined
  );
  const totalPaginas = Math.max(1, Math.ceil(totalPaginacao / pageSize));

  // Seleção: o cabeçalho da tabela devolve a lista de ids; reconstruímos o mapa mantendo
  // o que foi marcado em outras páginas. Clicar no checkbox do cabeçalho SOMA a página.
  const handleSelectionChange = (ids: (string | number)[]) => {
    const novos = ids.map(String);
    const naPagina = new Map(filteredAnimals.map((a) => [String(a.id), a as Animal]));
    setAllFilterSelected(false);
    setSelectedMap((prev) => {
      const next: Record<string, Animal> = {};
      const selecionouPagina =
        novos.length > 0 && novos.length === naPagina.size && novos.every((id) => naPagina.has(id));
      if (selecionouPagina) {
        Object.assign(next, prev);
      }
      novos.forEach((id) => {
        const a = naPagina.get(id) ?? prev[id];
        if (a) {
          next[id] = a;
        }
      });
      return next;
    });
  };

  const toggleAnimalSelecionado = (a: Animal) => {
    setAllFilterSelected(false);
    setSelectedMap((prev) => {
      const next = { ...prev };
      if (next[a.id]) {
        delete next[a.id];
      } else {
        next[a.id] = a;
      }
      return next;
    });
  };

  const limparSelecao = () => {
    setSelectedMap({});
    setAllFilterSelected(false);
  };

  const selecionarTodosDoFiltro = async () => {
    if (!activeTenantId || selectingAll) {
      return;
    }
    setSelectingAll(true);
    toast.loading('Selecionando todos os animais do filtro...', { id: 'select-all-toast' });
    try {
      const todos = await carregarTodosDoFiltro();
      const mapa: Record<string, Animal> = {};
      todos.forEach((a) => {
        mapa[a.id] = a;
      });
      setSelectedMap(mapa);
      setAllFilterSelected(true);
      toast.success(
        concordar(`${todos.length.toLocaleString('pt-BR')} animal(is) selecionado(s).`),
        {
          id: 'select-all-toast',
        }
      );
    } catch (err: any) {
      toast.error(`Não foi possível selecionar todos: ${err.message}`, { id: 'select-all-toast' });
    } finally {
      setSelectingAll(false);
    }
  };

  const abrirManejoEmMassa = () => {
    const todos = Object.values(selectedMap);
    if (todos.length === 0) {
      return;
    }
    // Quem já saiu (ou está embarcado) não recebe manejo; o servidor também recusa.
    const selecionados = todos.filter((a) => animalPodeReceberBaixa(a.status));
    if (selecionados.length === 0) {
      toast.error('Nenhum animal da seleção está no rebanho: não há manejo a registrar.');
      return;
    }
    if (selecionados.length > MAX_MANEJO_MASSA) {
      toast.error(
        `Manejo em massa aceita até ${MAX_MANEJO_MASSA} animais por vez (selecionados: ${selecionados.length.toLocaleString('pt-BR')}). Reduza a seleção.`
      );
      return;
    }
    if (selecionados.length < todos.length) {
      toast(
        concordar(
          `${todos.length - selecionados.length} animal(is) fora do rebanho ou embarcado(s) foram desconsiderados.`
        ),
        { icon: 'ℹ️' }
      );
    }
    setManejoAnimals(selecionados);
    setIsManejoModalOpen(true);
  };

  const abrirBaixa = (lista: Animal[]) => {
    setBaixaAnimals(lista);
    setIsBaixaOpen(true);
  };

  const selecaoAtivos = Object.values(selectedMap).filter(
    (a) => statusDoAnimal(a.status) === 'ATIVO'
  );
  const selecaoQuarentena = Object.values(selectedMap).filter(
    (a) => statusDoAnimal(a.status) === 'QUARENTENA'
  );

  const alternarOrdenacao = useCallback((key: string) => {
    setOrdenacao((o) =>
      o.key === key ? { key, dir: o.dir === 'asc' ? 'desc' : 'asc' } : { key, dir: 'asc' }
    );
  }, []);

  const tableColumns = useMemo(
    () => [
      {
        header: 'Brinco / Identificação',
        sortKey: 'brinco',
        accessor: (item: any) => {
          return (
            <div
              style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}
            >
              <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                <span className="main-text" style={{ fontWeight: 800 }}>
                  #{item.brinco}
                </span>
                {item.brinco_provisorio && (
                  <span
                    className="status-pill pending"
                    title="Brinco provisório da compra: identifique o animal com o brinco definitivo."
                    style={{ fontSize: '9px', padding: '2px 6px' }}
                  >
                    Provisório
                  </span>
                )}
                {item.nome && (
                  <span className="sub-meta" style={{ fontWeight: 600 }}>
                    {item.nome}
                  </span>
                )}
                {/* REB-27: "PRONTO" só para animal elegível ao abate, no rebanho, fora de quarentena e acima da meta */}
                {statusDoAnimal(item.status) === 'ATIVO' &&
                  elegivelAbate({ ...item, categoria: item.computedCategory }) &&
                  item.computedWeight >= metaAbateKg(item.raca, item.sexo, pesoBoiGordo) && (
                    <span
                      className="status-pill warning"
                      style={{ fontSize: '9px', padding: '2px 6px' }}
                    >
                      Pronto
                    </span>
                  )}
              </div>
              <span className="sub-meta">
                {item.raca} • {item.computedCategory} • {item.computedEra}
                {item.emDescarte && ' • DESCARTE'}
                {complementoDoBrinco(item) && ` • ${complementoDoBrinco(item)}`}
              </span>
            </div>
          );
        },
        align: 'left' as const,
      },
      {
        header: 'Lote / Pasto',
        accessor: (item: any) => (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
            <span className="main-text" style={{ fontWeight: 600 }}>
              Lote: {item.lote || 'Sem lote'}
            </span>
            <span className="sub-meta">Pasto: {item.pasto || 'Sem pasto'}</span>
            <span className="sub-meta">Origem: {item.origem || 'Interna'}</span>
          </div>
        ),
        align: 'left' as const,
      },
      {
        header: 'Idade & Ciclo',
        sortKey: 'idade',
        accessor: (item: any) => {
          return (
            <div
              style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}
            >
              <span className="main-text" style={{ fontWeight: 600 }}>
                {item.computedAgeStr}
                {item.data_nascimento_estimada ? ' (estimada)' : ''}
              </span>
              <span className="sub-meta">
                {quantos(item.computedDaysOnFarm, 'dia', 'dias')} na fazenda
              </span>
            </div>
          );
        },
        align: 'left' as const,
      },
      {
        header: 'Peso Atual',
        sortKey: 'peso',
        accessor: (item: any) => {
          const weight = item.computedWeight;
          const semPesagem = weight === 0;
          return (
            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'center',
                gap: '6px',
                color: semPesagem ? '#94a3b8' : 'hsl(var(--text-main))',
                fontWeight: semPesagem ? 500 : 800,
                fontStyle: semPesagem ? 'italic' : 'normal',
              }}
            >
              <Scale size={14} color={semPesagem ? '#cbd5e1' : '#6366f1'} />
              <span>{semPesagem ? 'Sem pesagem' : `${quantia(weight)} kg`}</span>
            </div>
          );
        },
        align: 'center' as const,
      },
      {
        header: 'Ganho de Peso / GMD',
        sortKey: 'gmd',
        accessor: (item: any) => {
          const gain = item.computed_gain || item.computedGain || 0;
          const gmd = item.computed_gmd || 0;
          return (
            <div
              style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', gap: '2px' }}
            >
              <span
                style={{
                  padding: '2px 8px',
                  borderRadius: '6px',
                  fontSize: '11px',
                  fontWeight: 800,
                  background: gain >= 0 ? '#ecfdf5' : '#fef2f2',
                  color: gain >= 0 ? '#10b981' : '#ef4444',
                  border: `1px solid ${gain >= 0 ? '#a7f3d0' : '#fecaca'}`,
                }}
              >
                {gain >= 0 ? '+' : ''}
                {decimal(gain, 1)} kg
              </span>
              <span
                style={{ fontSize: '9px', color: '#64748b' }}
                title="Mesma regra do painel, dos lotes, da pesagem e do dossiê: ganho entre a pesagem mais recente e uma anterior com pelo menos 21 dias de diferença, dentro da janela configurada."
              >
                {item.gmd_dias
                  ? `GMD ${fmtDM(item.gmd_data_ini)}–${fmtDM(item.gmd_data_fim)} · ${item.gmd_dias}d: ${decimal(gmd, 2)}kg/d`
                  : 'GMD: sem base'}
              </span>
            </div>
          );
        },
        align: 'center' as const,
      },
      {
        header: 'Projeção Abate',
        accessor: (item: any) => {
          const projecao = projecaoAbate(item, pesoBoiGordo);
          if (!projecao) {
            return (
              <span style={{ color: '#94a3b8', fontStyle: 'italic', fontSize: '12px' }}>N/D</span>
            );
          }
          const isReady = projecao.dias <= 0;
          return (
            <div style={{ display: 'flex', justifyContent: 'center' }}>
              <span
                style={{
                  padding: '4px 8px',
                  borderRadius: '6px',
                  fontSize: '11px',
                  fontWeight: 700,
                  background: isReady ? 'rgba(16, 185, 129, 0.1)' : 'rgba(245, 158, 11, 0.1)',
                  color: isReady ? '#10b981' : '#f59e0b',
                  border: `1px solid ${isReady ? 'rgba(16, 185, 129, 0.2)' : 'rgba(245, 158, 11, 0.2)'}`,
                }}
              >
                {isReady ? 'Pronto' : formatDateBR(projecao.data)}
              </span>
            </div>
          );
        },
        align: 'center' as const,
      },
      {
        header: 'Status Operacional',
        accessor: (item: any) => {
          return (
            <div
              style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', gap: '2px' }}
            >
              <span className={`status-pill ${statusPillClass(item.status)}`}>
                {statusRotulo(item.status)}
              </span>
              {item.baixa_data && (
                <span className="sub-meta">
                  {String(item.baixa_data).slice(0, 10).split('-').reverse().join('/')}
                  {item.baixa_tipo ? ` • ${String(item.baixa_tipo).toLowerCase()}` : ''}
                </span>
              )}
            </div>
          );
        },
        align: 'center' as const,
      },
    ],
    [pesoBoiGordo]
  );
  const isAdvancedFilterActive = useMemo(() => {
    return (
      filterValues.status !== 'all' ||
      filterValues.sexo !== 'all' ||
      filterValues.lote !== 'all' ||
      filterValues.racas.length > 0 ||
      filterValues.minWeight > 0 ||
      filterValues.maxWeight > 0 ||
      filterValues.idadeMin > 0 ||
      filterValues.idadeMax > 0 ||
      filterValues.semLote ||
      filterValues.semPasto ||
      filterValues.semPesagemDias > 0 ||
      filterValues.origem !== 'all' ||
      filterValues.finalidade !== 'all' ||
      filterValues.sanidadeOk
    );
  }, [filterValues]);

  return (
    <div className="animal-mgmt-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Bovinocultura', href: '/bovinocultura/dashboard' },
              { label: 'Animais' },
            ]}
          />
          <h1 className="page-title">Animais</h1>
          <p className="page-subtitle">
            Inventário individualizado e controle de ativos biológicos em tempo real.
          </p>
        </div>
        <div className="page-actions">
          {podeEscrever && (
            <button className="glass-btn secondary" onClick={() => setShowRomaneio(true)}>
              <Truck size={18} />
              Romaneio
            </button>
          )}
          {podeEscrever && (
            <button className="glass-btn secondary" onClick={() => setIsImportPesagensOpen(true)}>
              <Scale size={18} />
              Importar pesagens
            </button>
          )}
          {podeEscrever && (
            <button className="glass-btn secondary" onClick={() => setIsImportOpen(true)}>
              <Upload size={18} />
              Importar rebanho
            </button>
          )}
          {podeEscrever && selectedAnimalIds.length > 0 && (
            <button
              className="primary-btn"
              style={{ background: 'hsl(var(--warning))', color: '#000' }}
              onClick={abrirManejoEmMassa}
            >
              <Activity size={18} />
              Manejo em Massa ({selectedAnimalIds.length.toLocaleString('pt-BR')})
            </button>
          )}
          {podeEscrever && selectedAnimalIds.length > 0 && (
            <button
              className="glass-btn secondary"
              onClick={() =>
                setAcaoCurral({ acao: 'CASTRAR', animais: Object.values(selectedMap) })
              }
            >
              Castrar ({selectedAnimalIds.length.toLocaleString('pt-BR')})
            </button>
          )}
          {podeEscrever && selectedAnimalIds.length > 0 && (
            <button
              className="glass-btn secondary"
              onClick={() =>
                setAcaoCurral({ acao: 'MARCAR_DESCARTE', animais: Object.values(selectedMap) })
              }
            >
              Marcar descarte
            </button>
          )}
          {podeEscrever && selectedAnimalIds.length > 0 && (
            <button
              className="glass-btn secondary"
              onClick={() =>
                setAcaoCurral({ acao: 'DESMARCAR_DESCARTE', animais: Object.values(selectedMap) })
              }
            >
              Desmarcar descarte
            </button>
          )}
          {podeEscrever && selectedAnimalIds.length > 0 && (
            <button
              className="glass-btn secondary"
              onClick={() => abrirBaixa(Object.values(selectedMap))}
            >
              <Skull size={18} />
              Registrar baixa ({selectedAnimalIds.length.toLocaleString('pt-BR')})
            </button>
          )}
          {podeEscrever && (
            <button
              className={`primary-btn ${isAnimalLimitReached ? 'disabled' : ''}`}
              onClick={() => !isAnimalLimitReached && handleOpenCreate()}
              title={
                isAnimalLimitReached
                  ? 'Limite do plano atingido. Faça upgrade para registrar mais animais.'
                  : ''
              }
            >
              <Plus size={18} />
              Novo Animal
            </button>
          )}
        </div>
      </header>

      {usoPlanoPct >= 90 && (
        <div
          role="status"
          style={{
            margin: '0 0 12px',
            padding: '8px 12px',
            borderRadius: '8px',
            background: usoPlanoPct >= 100 ? 'rgba(239,68,68,0.1)' : 'rgba(245,158,11,0.12)',
            fontSize: '13px',
            fontWeight: 600,
          }}
        >
          {animaisUsados.toLocaleString('pt-BR')} de {animalsLimit.toLocaleString('pt-BR')} animais
          do plano em uso. {usoPlanoPct >= 100 ? 'Limite atingido.' : 'O limite está perto.'}
        </div>
      )}

      <div className="next-gen-kpi-grid">
        {loading
          ? Array(4)
              .fill(0)
              .map((_, i) => <KPISkeleton key={i} />)
          : stats?.map((stat: any, idx: number) => <TauzeStatCard key={idx} {...stat} />)}
      </div>

      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          {(
            [
              { key: 'NO_REBANHO', label: 'No rebanho' },
              { key: 'QUARENTENA', label: 'Quarentena' },
              { key: 'EM_MOVIMENTO', label: 'Em embarque / trânsito' },
              { key: 'A_CHEGAR', label: 'A chegar' },
              { key: 'SAIDAS', label: 'Saídas' },
              { key: 'TODOS', label: 'Todos' },
            ] as const
          ).map(({ key, label }) => (
            <button
              key={key}
              className={`tauze-tab-item ${activeTab === key ? 'active' : ''}`}
              onClick={() => {
                setActiveTab(key);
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
            placeholder="Buscar por brinco, nome, chip, lote..."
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
          <select
            className="tauze-input"
            aria-label="Animais por página"
            title="Animais por página"
            value={pageSize}
            onChange={(e) => setPageSize(Number(e.target.value))}
            style={{ width: 'auto', minWidth: '84px', height: '40px', padding: '0 10px' }}
          >
            {PAGE_SIZES.map((n) => (
              <option key={n} value={n}>
                {n} / pág.
              </option>
            ))}
          </select>
          <button
            className={`icon-btn-secondary ${showAdvancedFilters ? 'active' : ''}`}
            title="Filtros Avançados"
            onClick={() => setShowAdvancedFilters(!showAdvancedFilters)}
            style={{ position: 'relative' }}
          >
            <Filter size={20} />
            {isAdvancedFilterActive && (
              <span
                style={{
                  width: '8px',
                  height: '8px',
                  borderRadius: '50%',
                  background: '#10b981',
                  position: 'absolute',
                  top: '6px',
                  right: '6px',
                  border: '2px solid hsl(var(--bg-main))',
                }}
              />
            )}
          </button>
          <div className="export-dropdown-container">
            <button
              className="icon-btn-secondary"
              title="Exportar"
              onClick={() => {
                const menu = document.getElementById('export-menu-animals');
                if (menu) {
                  menu.classList.toggle('active');
                }
              }}
            >
              <FileText size={20} />
            </button>
            <div id="export-menu-animals" className="export-menu">
              <button
                onClick={() => {
                  handleExport('csv');
                  document.getElementById('export-menu-animals')?.classList.remove('active');
                }}
              >
                Excel (.CSV)
              </button>
              <button
                onClick={() => {
                  handleExport('excel');
                  document.getElementById('export-menu-animals')?.classList.remove('active');
                }}
              >
                Excel (.xlsx)
              </button>
              <button
                onClick={() => {
                  handleExport('pdf');
                  document.getElementById('export-menu-animals')?.classList.remove('active');
                }}
              >
                PDF
              </button>
            </div>
          </div>
        </div>
      </div>

      {carenciaCount > 0 && (
        <div style={{ display: 'flex', flexWrap: 'wrap', gap: '8px', margin: '0 0 12px' }}>
          {filterValues.sanidadeOk ? (
            <button
              type="button"
              className="tauze-tag-chip active"
              data-testid="chip-carencia"
              onClick={() => setFilterValues({ ...filterValues, sanidadeOk: false })}
              title="Esses animais estão em carência sanitária de abate e não aparecem na lista"
            >
              <ShieldAlert size={14} />
              Ocultando animais em carência ({carenciaCount.toLocaleString('pt-BR')}) — mostrar
            </button>
          ) : (
            <button
              type="button"
              className="tauze-tag-chip"
              data-testid="chip-carencia"
              onClick={() => setFilterValues({ ...filterValues, sanidadeOk: true })}
            >
              <ShieldAlert size={14} />
              Mostrando animais em carência ({carenciaCount.toLocaleString('pt-BR')}) — ocultar
            </button>
          )}
        </div>
      )}

      {podeEscrever && selectedAnimalIds.length > 0 && (
        <div
          data-testid="barra-selecao"
          style={{
            display: 'flex',
            flexWrap: 'wrap',
            alignItems: 'center',
            gap: '12px',
            padding: '10px 14px',
            margin: '0 0 12px',
            borderRadius: '12px',
            background: 'hsl(var(--brand) / 0.08)',
            border: '1px solid hsl(var(--brand) / 0.25)',
            fontSize: '13px',
            fontWeight: 600,
          }}
        >
          <span>
            {allFilterSelected
              ? `Todos os ${selectedAnimalIds.length.toLocaleString('pt-BR')} animais do filtro estão selecionados.`
              : concordar(
                  `${selectedAnimalIds.length.toLocaleString('pt-BR')} animal(is) selecionado(s).`
                )}
          </span>
          {!allFilterSelected && (
            <button
              type="button"
              className="glass-btn secondary"
              style={{ padding: '4px 10px', fontSize: '12px' }}
              disabled={selectingAll}
              onClick={selecionarTodosDoFiltro}
            >
              {totalPaginas > 1 || filteredAnimals.length >= pageSize
                ? 'Selecionar todos do filtro'
                : `Selecionar todos do filtro (${totalPaginacao.toLocaleString('pt-BR')})`}
            </button>
          )}
          {podeQuarentena && selecaoAtivos.length > 0 && (
            <button
              type="button"
              className="glass-btn secondary"
              style={{ padding: '4px 10px', fontSize: '12px' }}
              onClick={() => setQuarentena({ acao: 'COLOCAR', animais: selecaoAtivos })}
            >
              <ShieldAlert size={12} /> Colocar em quarentena (
              {selecaoAtivos.length.toLocaleString('pt-BR')})
            </button>
          )}
          {podeQuarentena && selecaoQuarentena.length > 0 && (
            <button
              type="button"
              className="glass-btn secondary"
              style={{ padding: '4px 10px', fontSize: '12px' }}
              onClick={() => setQuarentena({ acao: 'LIBERAR', animais: selecaoQuarentena })}
            >
              <ShieldCheck size={12} /> Liberar da quarentena (
              {selecaoQuarentena.length.toLocaleString('pt-BR')})
            </button>
          )}
          <button
            type="button"
            className="glass-btn secondary"
            style={{ padding: '4px 10px', fontSize: '12px' }}
            onClick={limparSelecao}
          >
            <X size={12} /> Limpar seleção
          </button>
        </div>
      )}

      <AnimalFilterModal
        isOpen={showAdvancedFilters}
        onClose={() => setShowAdvancedFilters(false)}
        filters={filterValues}
        setFilters={setFilterValues}
      />

      <div className="management-content">
        {viewMode === 'list' ? (
          <ModernTable
            emptyState={
              <EmptyState
                title={vazioDaTela.titulo}
                description={vazioDaTela.texto}
                actionLabel={podeEscrever ? 'Novo Animal' : undefined}
                onAction={podeEscrever ? handleOpenCreate : undefined}
                icon={Beef}
              />
            }
            data={filteredAnimals}
            columns={tableColumns}
            loading={loading}
            hideHeader={true}
            sort={ordenacao}
            onSort={alternarOrdenacao}
            selectable={podeEscrever}
            selectedItems={selectedAnimalIds}
            onSelectionChange={handleSelectionChange}
            totalCount={totalPaginacao}
            currentPage={page}
            onPageChange={setPage}
            itemsPerPage={pageSize}
            searchPlaceholder="Buscar por brinco, nome, chip, lote..."
            actions={(item) => (
              <div className="modern-actions">
                <button
                  className="action-dot info"
                  onClick={() => navigate(`/bovinocultura/animal/${item.id}`)}
                  title="Dossiê"
                >
                  <Eye size={18} />
                </button>
                {podeEscrever && animalPodeReceberBaixa(item.status) && (
                  <button
                    className="action-dot primary"
                    onClick={() => {
                      setManejoAnimals([item]);
                      setIsManejoModalOpen(true);
                    }}
                    title="Manejo"
                  >
                    <Activity size={18} />
                  </button>
                )}
                {podeEscrever && (
                  <button
                    className="action-dot edit"
                    onClick={() => handleOpenEdit(item)}
                    title="Editar"
                  >
                    <Edit3 size={18} />
                  </button>
                )}
                {podeQuarentena && animalPodeReceberBaixa(item.status) && (
                  <button
                    className="action-dot edit"
                    onClick={() =>
                      setQuarentena({
                        acao: statusDoAnimal(item.status) === 'ATIVO' ? 'COLOCAR' : 'LIBERAR',
                        animais: [item as Animal],
                      })
                    }
                    title={
                      statusDoAnimal(item.status) === 'ATIVO'
                        ? 'Colocar em quarentena'
                        : 'Liberar da quarentena'
                    }
                  >
                    {statusDoAnimal(item.status) === 'ATIVO' ? (
                      <ShieldAlert size={18} />
                    ) : (
                      <ShieldCheck size={18} />
                    )}
                  </button>
                )}
                {podeEscrever && animalPodeReceberBaixa(item.status) && (
                  <button
                    className="action-dot delete"
                    onClick={() => abrirBaixa([item as Animal])}
                    title="Registrar baixa"
                  >
                    <Skull size={18} />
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
        ) : (
          <div className="animal-cards-grid animate-fade-in">
            {filteredAnimals.length === 0 ? (
              <div
                className="animal-card-premium"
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
                  <Beef size={22} style={{ color: 'hsl(var(--brand))' }} />
                </div>
                <h3
                  style={{
                    fontSize: '14px',
                    fontWeight: 800,
                    color: 'hsl(var(--text-main))',
                    margin: 0,
                  }}
                >
                  {vazioDaTela.titulo}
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
                  {vazioDaTela.texto}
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
                    <span>Novo animal</span>
                  </button>
                )}
              </div>
            ) : (
              <>
                <VirtualGrid
                  data={filteredAnimals}
                  itemHeight={180}
                  minColumnWidth={280}
                  gap={16}
                  renderItem={(a) => {
                    const pill = statusPillClass(a.status);
                    const badgeClass = pill === 'neutral' ? 'stopped' : pill;
                    const badgeText = statusRotulo(a.status);
                    let borderClass = 'active';

                    if (a.isSanitaryBlocked || pill === 'warning') {
                      borderClass = 'warning-badge';
                    } else if (pill !== 'active') {
                      borderClass = 'danger-badge';
                    }

                    // Calcular idade em meses
                    const ageText = `${a.computedAgeStr}${a.data_nascimento_estimada ? ' (estimada)' : ''}`;

                    // Calcular performance (Ganho de peso)
                    const currentWeight = a.computed_weight || a.computedWeight || 0;
                    const semPesagemCard = currentWeight === 0;
                    const weightGain = a.computed_gain || a.computedGain || 0;
                    const performanceText =
                      weightGain >= 0
                        ? `+${decimal(weightGain, 1)} kg`
                        : `${decimal(weightGain, 1)} kg`;
                    const isPositiveGain = weightGain >= 0;

                    const projecaoCard = projecaoAbate(a, pesoBoiGordo);
                    // Projeção de abate só para animal no rebanho: abatido/vendido/morto não tem "data futura"
                    const noRebanho = pill === 'active' || pill === 'warning';
                    const estimatedSlaughter = noRebanho ? projecaoCard?.data : undefined;
                    const daysToSlaughter = projecaoCard?.dias || 0;

                    let progressGradient = 'linear-gradient(90deg, #f59e0b, #ef4444)'; // Bezerro/Leve (<350kg)
                    // REB-44: faixas proporcionais à meta de abate (antes 350/450 kg fixos)
                    const metaCard = metaAbateKg(a.raca, a.sexo, pesoBoiGordo) || 1;
                    if (currentWeight >= metaCard * 0.7 && currentWeight <= metaCard * 0.9) {
                      progressGradient = 'linear-gradient(90deg, #6366f1, #3b82f6)'; // Recria
                    } else if (currentWeight > metaCard * 0.9) {
                      progressGradient = 'linear-gradient(90deg, #10b981, #059669)'; // Engorda/Pronto
                    }

                    const category = a.computedCategory;

                    return (
                      <div key={a.id} className={`animal-card-premium ${borderClass}`}>
                        {podeEscrever && (
                          <label
                            title="Selecionar animal"
                            style={{ position: 'absolute', top: '10px', left: '16px', zIndex: 2 }}
                          >
                            <input
                              type="checkbox"
                              aria-label={`Selecionar animal #${a.brinco}`}
                              checked={!!selectedMap[a.id]}
                              onChange={() => toggleAnimalSelecionado(a)}
                            />
                          </label>
                        )}
                        <div className="card-left-section">
                          <div className="card-avatar">
                            <Beef size={28} />
                          </div>
                          <div className="card-bottom-actions">
                            <button
                              className="action-icon-btn info"
                              onClick={() => navigate(`/bovinocultura/animal/${a.id}`)}
                              title="Dossiê"
                            >
                              <Eye size={14} />
                            </button>
                            {podeEscrever && animalPodeReceberBaixa(a.status) && (
                              <button
                                className="action-icon-btn success"
                                onClick={() => {
                                  setManejoAnimals([a]);
                                  setIsManejoModalOpen(true);
                                }}
                                title="Manejo"
                                style={{ color: '#10b981' }}
                              >
                                <Activity size={14} />
                              </button>
                            )}
                            {podeEscrever && (
                              <button
                                className="action-icon-btn edit"
                                onClick={() => handleOpenEdit(a)}
                                title="Editar"
                              >
                                <Edit3 size={14} />
                              </button>
                            )}
                            {podeQuarentena && animalPodeReceberBaixa(a.status) && (
                              <button
                                className="action-icon-btn edit"
                                onClick={() =>
                                  setQuarentena({
                                    acao:
                                      statusDoAnimal(a.status) === 'ATIVO' ? 'COLOCAR' : 'LIBERAR',
                                    animais: [a as Animal],
                                  })
                                }
                                title={
                                  statusDoAnimal(a.status) === 'ATIVO'
                                    ? 'Colocar em quarentena'
                                    : 'Liberar da quarentena'
                                }
                              >
                                {statusDoAnimal(a.status) === 'ATIVO' ? (
                                  <ShieldAlert size={14} />
                                ) : (
                                  <ShieldCheck size={14} />
                                )}
                              </button>
                            )}
                            {podeEscrever && animalPodeReceberBaixa(a.status) && (
                              <button
                                className="action-icon-btn delete"
                                onClick={() => abrirBaixa([a as Animal])}
                                title="Registrar baixa"
                              >
                                <Skull size={14} />
                              </button>
                            )}
                            {podeExcluir && (
                              <button
                                className="action-icon-btn delete"
                                onClick={() => handleDelete(a.id)}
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
                              className="title-row"
                              style={{
                                display: 'flex',
                                justifyContent: 'space-between',
                                alignItems: 'flex-start',
                                width: '100%',
                              }}
                            >
                              <div style={{ display: 'flex', flexDirection: 'column', gap: '2px' }}>
                                <h3
                                  style={{
                                    fontSize: '16px',
                                    fontWeight: 800,
                                    color: 'hsl(var(--text-main))',
                                    display: 'flex',
                                    alignItems: 'center',
                                    gap: '6px',
                                    margin: 0,
                                  }}
                                >
                                  #{a.brinco}
                                  {(a as { brinco_provisorio?: boolean }).brinco_provisorio && (
                                    <span
                                      className="status-pill pending"
                                      title="Brinco provisório da compra: identifique o animal com o brinco definitivo."
                                      style={{ fontSize: '9px', padding: '2px 6px' }}
                                    >
                                      Provisório
                                    </span>
                                  )}
                                  <span
                                    style={{
                                      fontSize: '9px',
                                      padding: '2px 6px',
                                      borderRadius: '6px',
                                      background:
                                        a.sexo === 'M'
                                          ? 'rgba(59, 130, 246, 0.1)'
                                          : a.sexo === 'F'
                                            ? 'rgba(236, 72, 153, 0.1)'
                                            : 'rgba(148, 163, 184, 0.1)',
                                      color:
                                        a.sexo === 'M'
                                          ? '#3b82f6'
                                          : a.sexo === 'F'
                                            ? '#ec4899'
                                            : '#64748b',
                                      fontWeight: 800,
                                    }}
                                  >
                                    {a.sexo === 'M' ? 'Macho' : a.sexo === 'F' ? 'Fêmea' : 'N/I'}
                                  </span>
                                </h3>
                                <div
                                  className="card-type-meta"
                                  style={{
                                    display: 'flex',
                                    flexWrap: 'wrap',
                                    gap: '4px',
                                    fontSize: '10px',
                                    fontWeight: 800,
                                    color: '#94a3b8',
                                  }}
                                >
                                  {a.raca || 'Nelore'} • {ageText} •{' '}
                                  <span style={{ color: 'hsl(var(--brand))' }}>{category}</span> •{' '}
                                  {a.computedEra}
                                  {a.fazenda_nome && <span>• {a.fazenda_nome}</span>}
                                  {a.emDescarte && (
                                    <span style={{ color: '#b45309', fontWeight: 800 }}>
                                      {' '}
                                      • DESCARTE
                                    </span>
                                  )}
                                  {complementoDoBrinco(a) && (
                                    <span>• {complementoDoBrinco(a)}</span>
                                  )}
                                </div>
                              </div>

                              <div
                                style={{
                                  display: 'flex',
                                  flexDirection: 'column',
                                  alignItems: 'flex-end',
                                  gap: '4px',
                                }}
                              >
                                <span
                                  className={`status-pill mini ${badgeClass}`}
                                  style={{
                                    fontSize: '8px',
                                    padding: '2px 6px',
                                    borderRadius: '5px',
                                  }}
                                >
                                  {badgeText}
                                </span>
                                <span
                                  style={{
                                    fontSize: '9px',
                                    fontWeight: 800,
                                    color: isPositiveGain ? '#10b981' : '#ef4444',
                                    background: isPositiveGain
                                      ? 'rgba(16, 185, 129, 0.08)'
                                      : 'rgba(239, 68, 68, 0.08)',
                                    padding: '2px 6px',
                                    borderRadius: '5px',
                                    border: `1px solid ${isPositiveGain ? 'rgba(16, 185, 129, 0.2)' : 'rgba(239, 68, 68, 0.2)'}`,
                                  }}
                                >
                                  {performanceText}
                                </span>
                              </div>
                            </div>
                          </div>

                          <div className="card-occupation-section" style={{ margin: '4px 0' }}>
                            <div
                              className="occ-header"
                              style={{
                                display: 'flex',
                                justifyContent: 'space-between',
                                fontSize: '10px',
                                fontWeight: 800,
                                color: '#64748b',
                                marginBottom: '2px',
                              }}
                            >
                              <span>Peso atual</span>
                              <span
                                style={{
                                  color: semPesagemCard ? '#94a3b8' : 'hsl(var(--text-main))',
                                  fontWeight: semPesagemCard ? 500 : 900,
                                  fontStyle: semPesagemCard ? 'italic' : 'normal',
                                }}
                              >
                                {semPesagemCard ? 'Sem pesagem' : `${quantia(currentWeight)} kg`}
                              </span>
                            </div>
                            <div
                              className="occ-bar-container"
                              style={{
                                height: '6px',
                                background: 'rgba(148, 163, 184, 0.1)',
                                borderRadius: '3px',
                                overflow: 'hidden',
                                marginBottom: '2px',
                              }}
                            >
                              <div
                                className="occ-bar-fill"
                                style={{
                                  width: `${Math.min((currentWeight / metaCard) * 100, 100)}%`,
                                  background: progressGradient,
                                }}
                              />
                            </div>
                            <div
                              className="occ-footer"
                              style={{
                                fontSize: '9px',
                                fontWeight: 800,
                                color: a.isSanitaryBlocked ? '#ef4444' : '#10b981',
                                display: 'flex',
                                alignItems: 'center',
                                gap: '4px',
                              }}
                            >
                              {a.isSanitaryBlocked
                                ? '⚠️ Carência Sanitária Ativa'
                                : '✅ Sanitário OK'}
                            </div>
                          </div>

                          <div
                            className="card-footer-meta"
                            style={{
                              display: 'flex',
                              justifyContent: 'space-between',
                              alignItems: 'center',
                              gap: '8px',
                              borderTop: '1px dashed rgba(148, 163, 184, 0.15)',
                              paddingTop: '4px',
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
                              <Activity size={12} />
                              <span>Lote: {a.lote || 'N/A'}</span>
                            </div>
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
                              <Beef size={12} />
                              <span>{a.raca || 'Mestiço'}</span>
                            </div>
                            {estimatedSlaughter && (
                              <div
                                className="meta-item"
                                style={{
                                  display: 'flex',
                                  alignItems: 'center',
                                  gap: '6px',
                                  padding: '4px 8px',
                                  backgroundColor:
                                    daysToSlaughter <= 0
                                      ? 'rgba(16, 185, 129, 0.1)'
                                      : 'rgba(245, 158, 11, 0.1)',
                                  borderRadius: '6px',
                                  border: `1px solid ${daysToSlaughter <= 0 ? 'rgba(16, 185, 129, 0.2)' : 'rgba(245, 158, 11, 0.2)'}`,
                                }}
                              >
                                <Calendar
                                  size={12}
                                  color={daysToSlaughter <= 0 ? '#10b981' : '#f59e0b'}
                                />
                                <span
                                  style={{
                                    fontSize: '10px',
                                    fontWeight: 800,
                                    color: daysToSlaughter <= 0 ? '#10b981' : '#f59e0b',
                                  }}
                                >
                                  Abate:{' '}
                                  {daysToSlaughter <= 0
                                    ? 'Pronto'
                                    : formatDateBR(estimatedSlaughter)}
                                </span>
                              </div>
                            )}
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
                              <TrendingUp size={12} />
                              <span
                                className="card-farm-meta"
                                style={{ color: '#10b981', fontWeight: 800 }}
                              >
                                {isGlobalMode ? 'Multi-Fazenda' : activeFarm?.name || 'Fazenda 01'}
                              </span>
                            </div>
                          </div>
                        </div>
                      </div>
                    );
                  }}
                />
                <div
                  data-testid="paginacao-cards"
                  style={{
                    padding: '12px 16px',
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'space-between',
                    gap: '12px',
                    flexWrap: 'wrap',
                    fontSize: '13px',
                  }}
                >
                  <span>
                    Mostrando <b>{((page - 1) * pageSize + 1).toLocaleString('pt-BR')}</b>-
                    <b>
                      {((page - 1) * pageSize + filteredAnimals.length).toLocaleString('pt-BR')}
                    </b>{' '}
                    de <b>{totalPaginacao.toLocaleString('pt-BR')}</b>
                  </span>
                  <span style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                    <button
                      type="button"
                      className="glass-btn secondary"
                      disabled={page <= 1}
                      onClick={() => setPage(page - 1)}
                    >
                      Anterior
                    </button>
                    <span>
                      Página {page} de {totalPaginas}
                    </span>
                    <button
                      type="button"
                      className="glass-btn secondary"
                      disabled={page >= totalPaginas}
                      onClick={() => setPage(page + 1)}
                    >
                      Próxima
                    </button>
                  </span>
                </div>
                {podeEscrever && (
                  <div style={{ padding: '16px', display: 'flex', justifyContent: 'center' }}>
                    <button
                      className="add-animal-card-premium"
                      onClick={handleOpenCreate}
                      style={{ width: '280px' }}
                    >
                      <Plus size={24} style={{ color: 'hsl(var(--brand))' }} />
                      <span
                        style={{
                          fontSize: '12px',
                          fontWeight: 700,
                          color: 'hsl(var(--text-main))',
                          marginTop: '4px',
                        }}
                      >
                        Novo Animal
                      </span>
                    </button>
                  </div>
                )}
              </>
            )}
          </div>
        )}
      </div>

      <AnimalForm
        isOpen={isModalOpen}
        onClose={() => {
          setIsModalOpen(false);
          setNasceuHoje(false);
        }}
        nascimentoHoje={nasceuHoje}
        actionId={formActionId}
        onSubmit={handleSubmit}
        initialData={selectedAnimal}
        loading={isSubmitting}
      />

      <QuickManejoModal
        isOpen={isManejoModalOpen}
        onClose={() => {
          setIsManejoModalOpen(false);
          setManejoAnimals([]);
        }}
        animals={manejoAnimals}
        activeTenantId={activeTenantId || ''}
        activeFarmId={activeFarmId || ''}
        insertPayload={insertPayload}
        onSuccess={() => {
          queryClient.invalidateQueries({ queryKey: ['report'] });
          queryClient.invalidateQueries({ queryKey: ['animal'] });
          queryClient.invalidateQueries({ queryKey: ['animais-carencia'] });
        }}
      />

      <ImportPesagensModal
        isOpen={isImportPesagensOpen}
        onClose={() => setIsImportPesagensOpen(false)}
        activeTenantId={activeTenantId || ''}
        activeFarmId={activeFarmId || null}
      />
      <AnimalImportModal
        isOpen={isImportOpen}
        onClose={() => setIsImportOpen(false)}
        activeTenantId={activeTenantId || ''}
        activeFarmId={activeFarmId || null}
        animalsLimit={animalsLimit}
        animalsAtuais={animaisUsados}
        onImported={(n) => {
          toast.success(concordar(`${n.toLocaleString('pt-BR')} animal(is) importado(s).`));
          queryClient.invalidateQueries({ queryKey: ['report'] });
          queryClient.invalidateQueries({ queryKey: ['animal'] });
        }}
      />

      <AnimalBaixaModal
        isOpen={isBaixaOpen}
        onClose={() => setIsBaixaOpen(false)}
        animals={baixaAnimals}
        activeTenantId={activeTenantId || ''}
        onSuccess={(n) => {
          toast.success(
            concordar(`Baixa registrada para ${n.toLocaleString('pt-BR')} animal(is).`)
          );
          setIsBaixaOpen(false);
          setBaixaAnimals([]);
          limparSelecao();
          queryClient.invalidateQueries({ queryKey: ['report'] });
          queryClient.invalidateQueries({ queryKey: ['animal'] });
        }}
      />

      <CastracaoDescarteModal
        isOpen={!!acaoCurral}
        onClose={() => setAcaoCurral(null)}
        acao={acaoCurral?.acao ?? 'CASTRAR'}
        animals={acaoCurral?.animais ?? []}
        activeTenantId={activeTenantId || ''}
        onSuccess={(n, acao) => {
          toast.success(
            acao === 'CASTRAR'
              ? concordar(`${n.toLocaleString('pt-BR')} animal(is) castrado(s).`)
              : concordar(`${n.toLocaleString('pt-BR')} animal(is) atualizado(s).`)
          );
          setAcaoCurral(null);
          limparSelecao();
          queryClient.invalidateQueries({ queryKey: ['report'] });
          queryClient.invalidateQueries({ queryKey: ['animal'] });
        }}
      />

      <QuarentenaModal
        isOpen={!!quarentena}
        onClose={() => setQuarentena(null)}
        acao={quarentena?.acao ?? 'COLOCAR'}
        animals={quarentena?.animais ?? []}
        activeTenantId={activeTenantId || ''}
        onSuccess={(n, acao) => {
          toast.success(
            acao === 'COLOCAR'
              ? concordar(`${n.toLocaleString('pt-BR')} animal(is) em quarentena.`)
              : concordar(`${n.toLocaleString('pt-BR')} animal(is) liberado(s) da quarentena.`)
          );
          setQuarentena(null);
          limparSelecao();
          queryClient.invalidateQueries({ queryKey: ['report'] });
          queryClient.invalidateQueries({ queryKey: ['animal'] });
        }}
      />

      <RomaneioEmbarqueModal
        isOpen={showRomaneio}
        onClose={() => setShowRomaneio(false)}
        onGerarNF={(romaneioData) => {
          setShowRomaneio(false);
          toast.success(
            `Romaneio criado para ${romaneioData.comprador}. A nota fiscal de saída é emitida em Vendas > Notas de saída.`
          );
          queryClient.invalidateQueries({ queryKey: ['report'] });
          queryClient.invalidateQueries({ queryKey: ['animal'] });
        }}
      />
      <style>{`
        .animal-cards-grid {
          display: grid;
          grid-template-columns: repeat(3, 1fr);
          gap: 24px;
          padding: 8px;
        }

        @media (max-width: 1400px) {
          .animal-cards-grid { grid-template-columns: repeat(2, 1fr); }
        }

        @media (max-width: 900px) {
          .animal-cards-grid { grid-template-columns: 1fr; }
        }

        .animal-card-premium {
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

        .animal-card-premium::before {
          content: '';
          position: absolute;
          left: 0;
          top: 0;
          bottom: 0;
          width: 6px;
          background: #94a3b8;
          transition: 0.3s;
        }

        .animal-card-premium.active::before {
          background: #10b981;
          box-shadow: 4px 0 15px rgba(16, 185, 129, 0.3);
        }

        .animal-card-premium.info-badge::before {
          background: #3b82f6;
          box-shadow: 4px 0 15px rgba(59, 130, 246, 0.3);
        }

        .animal-card-premium.warning-badge::before {
          background: #f59e0b;
          box-shadow: 4px 0 15px rgba(245, 158, 11, 0.3);
        }

        .animal-card-premium.danger-badge::before {
          background: #ef4444;
          box-shadow: 4px 0 15px rgba(239, 68, 68, 0.3);
        }

        .animal-card-premium:hover {
          transform: translateY(-6px);
          box-shadow: var(--shadow-lg);
          border-color: hsl(var(--brand) / 0.35);
        }

        .add-animal-card-premium {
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

        .add-animal-card-premium:hover {
          border-color: #10b981;
          color: #10b981;
          background: rgba(16, 185, 129, 0.02);
        }

        .add-animal-card-premium span { font-size: 11px; font-weight: 900; letter-spacing: 0.05em; }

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
          padding: 12px 18px;
          display: flex;
          flex-direction: column;
          justify-content: space-between;
        }

        .card-header-info .title-row {
          display: flex;
          justify-content: space-between;
          align-items: flex-start;
          margin-bottom: 4px;
        }

        .card-header-info h3 {
          font-size: 16px;
          font-weight: 900;
          letter-spacing: -0.02em;
        }

        .status-pill.mini {
          font-size: 9px;
          padding: 3px 8px;
          border-radius: 6px;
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
          margin-bottom: 2px;
          color: #64748b;
        }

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

        [data-theme='dark'] .animal-card-premium,
        [data-theme='dark'] .add-animal-card-premium {
          background: hsl(var(--bg-main)) !important;
          border-color: hsl(var(--border)) !important;
          color: hsl(var(--text-main)) !important;
        }
      `}</style>
    </div>
  );
};

export default AnimalManagement;
