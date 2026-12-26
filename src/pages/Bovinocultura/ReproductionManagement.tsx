import { quantia } from '../../utils/format';
import { concordar, quantos } from '../../lib/concordar';
import React, { useState, useEffect, useRef } from 'react';
import { usePersistentState } from '../../hooks/usePersistentState';

import { useSearchParams } from 'react-router-dom';
import {
  Heart,
  Plus,
  Search,
  Filter,
  Calendar,
  Baby,
  Thermometer,
  ClipboardCheck,
  Trash2,
  Edit3,
  History,
  FileText,
  Scale,
} from 'lucide-react';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { supabase } from '../../lib/supabase';
import { regrasDoAnimal, palavraDoPapel } from '../../constants/especies';
import { telaForaDaEspecie } from '../../constants/telasPorEspecie';
import { guardarEventoReprodutivo } from '../../lib/offlineJobHandlers';
import { classifyError } from '../../lib/offlineJobs';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { SeletorDeCriacao } from './components/SeletorDeCriacao';
import { SITUACOES_REPRODUTIVAS, ordemDeParto } from '../../constants/livestock';
import { usePermissions } from '../../hooks/usePermissions';
import { useReportData, fetchReportDataById } from '../../hooks/useReportData';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { ReproductionForm } from '../../components/Forms/ReproductionForm';
import { HistoryModal } from '../../components/Modals/HistoryModal';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { BatchReproModal } from './components/BatchReproModal';
import { ReproductionFilterModal } from './components/ReproductionFilterModal';
import { ReproductionAlerts } from './components/ReproductionAlerts';
import { EstacaoMontaPanel } from './components/EstacaoMontaPanel';
import { ConcepcaoPorPainel } from './components/ConcepcaoPorPainel';
import { DesmamaModal, type DesmamaParaCorrigir } from './components/DesmamaModal';
import { CarenciaLeiteAviso } from './components/CarenciaLeiteAviso';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { FalhaAoCarregar } from '../../components/Feedback/FalhaAoCarregar';
import toast from 'react-hot-toast';
import { useAreaDosAnimais } from '../../lib/criacaoDaRota';
import {
  abaDaReproducao,
  AbasDaReproducao,
  IndicadoresDaReproducao,
  RESUMO_DA_ABA,
} from '../Haras/PecasDaReproducao';
import { ListaDeEmbrioes } from '../Haras/ListaDeEmbrioes';
import { ListaDoSemen } from '../Haras/ListaDoSemen';
import { ListasDaReproducao } from '../Haras/ListasDaReproducao';
import { PaineisDaReproducao, type PainelDaReproducao } from '../Haras/PaineisDaReproducao';
import { useRelerReproducao } from '../Haras/useReproducaoDoHaras';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useConfirm } from '../../contexts/ConfirmContext';
import { ProtocolManagement } from './ProtocolManagement';
import { ProtocolForm } from './ProtocolForm';
import { hasDraftForKey } from '../../hooks/useFormDraft';
import { formatDateBR, getTodayStr } from '../../utils/date';
import { traduzErroEstoque } from '../../lib/estoqueErros';
import { salvarLoteReprodutivo } from '../../lib/reproducaoLote';
import { exigirBaixaDeEstoqueNoServidor } from './components/useEstoqueRepro';
import { abrirInvestigacaoDeAborto, contarAbortosRecentes } from '../../lib/abortoSanitario';
import { avisoDoBrinco, buscarAnimalPorBrinco } from '../../lib/animalPorBrinco';

interface ReproductionRecord {
  id: string;
  brinco?: string;
  animal_id?: string;
  tipo_evento?: string;
  status?: string;
  resultado?: string;
  ecc?: number;
  touro?: string;
  observacoes?: string;
  previsaoParto?: string | Date;
  diasGestacao?: number;
  progressoGestacao?: number;
  data_evento?: string;
  data_cobertura?: string;
  data_parto_previsto?: string;
  data_parto?: string;
  animais?: { brinco?: string; [key: string]: unknown };
  [key: string]: unknown;
}

const STATUS_LABEL: Record<string, string> = {
  completed: 'Concluído',
  pending: 'Agendado',
  draft: 'Em andamento',
  cancelled: 'Cancelado',
  CANCELADO: 'Cancelado',
};
const STATUS_COLOR: Record<string, string> = {
  completed: '#10b981',
  pending: '#3b82f6',
  draft: '#f59e0b',
  cancelled: '#94a3b8',
  CANCELADO: '#94a3b8',
};
const statusLabel = (s?: string | null) => STATUS_LABEL[s ?? 'completed'] ?? String(s);

export const ReproductionManagement: React.FC = () => {
  const { confirm } = useConfirm();
  const { can } = usePermissions();
  const {
    activeFarm,
    activeTenantId,
    activeFarmId,
    isGlobalMode,
    especieId,
    applyFarmFilter,
    canCreate,
    insertPayload,
  } = useFarmFilter();
  const area = useAreaDosAnimais();
  const peloNome = !!regrasDoAnimal(especieId)?.identificaPeloNome;
  // criação sem lotes (tropa) lança um animal por vez
  const comLotes = !telaForaDaEspecie('/rebanho/lote', especieId);
  const queryClient = useQueryClient();

  const [searchTerm, setSearchTerm] = useState('');
  const [searchParams, setSearchParams] = useSearchParams();
  // Haras: a mesma tela, aberta no acompanhamento de cada égua. A "Estação" guarda os eventos de sempre.
  const abaHaras = area.haras ? abaDaReproducao(searchParams.get('tab')) : null;
  const activeTab =
    (area.haras
      ? 'ESTACAO'
      : (searchParams.get('tab') as 'ESTACAO' | 'PARTOS' | 'PROTOCOLOS' | 'TEMPLATES')) ||
    'ESTACAO';
  const podeNoHaras = can('haras', 'write') && can('bovinocultura_reproducao', 'write');
  const [painelDoHaras, setPainelDoHaras] = useState<PainelDaReproducao | null>(null);
  const relerHaras = useRelerReproducao();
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
  const [isProtocolModalOpen, setIsProtocolModalOpen] = useState(false);
  const [isTemplateFormOpen, setIsTemplateFormOpen] = useState(false);
  const [formActionId, setFormActionId] = useState<number | undefined>(undefined);
  const [isDesmamaOpen, setIsDesmamaOpen] = useState(false);
  const [desmamaACorrigir, setDesmamaACorrigir] = useState<DesmamaParaCorrigir | null>(null);
  const [selectedEvent, setSelectedEvent] = useState<any>(null);
  const [isHistoryModalOpen, setIsHistoryModalOpen] = usePersistentState(
    'ReproductionManagement_isHistoryModalOpen',
    false
  );
  const [historyItems, setHistoryItems] = useState<any[]>([]);
  const [historyLoading, setHistoryLoading] = useState(false);
  const [animaisAlerta, setAnimaisAlerta] = useState<{
    ids: string[];
    tipo: string;
    rotulo: string;
  } | null>(null);
  const [isBatchModalOpen, setIsBatchModalOpen] = usePersistentState(
    'ReproductionManagement_isBatchModalOpen',
    false
  );
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'ReproductionManagement_showAdvancedFilters',
    false
  );
  const [filterValues, setFilterValues] = useState({
    tipo_evento: 'all',
    results: [] as string[],
    minECC: 1,
    maxECC: 5,
    dateStart: '',
    dateEnd: '',
    nearParto: false,
    situacao_reprodutiva: '',
  });

  const [page, setPage] = useState(1);
  const pageSize = 15;
  const [showExportMenu, setShowExportMenu] = useState(false);

  // Busca com debounce: o filtro roda no servidor, não a cada tecla.
  const [debouncedSearch, setDebouncedSearch] = useState('');
  useEffect(() => {
    const t = setTimeout(() => setDebouncedSearch(searchTerm.trim()), 400);
    return () => clearTimeout(t);
  }, [searchTerm]);

  // Qualquer mudança de aba/busca/filtro volta para a página 1 (senão a página
  // pedida pode nem existir mais no novo resultado).
  const [prevPageKey, setPrevPageKey] = useState({ activeTab, debouncedSearch, filterValues });
  if (
    prevPageKey.activeTab !== activeTab ||
    prevPageKey.debouncedSearch !== debouncedSearch ||
    prevPageKey.filterValues !== filterValues
  ) {
    setPrevPageKey({ activeTab, debouncedSearch, filterValues });
    setPage(1);
  }

  // Auto-reabrir: restaura formulário se existe rascunho (usuário navegou sem cancelar)
  useEffect(() => {
    if (!activeTenantId || isModalOpen) {
      return;
    }
    if (hasDraftForKey(`reproduction_form_${activeTenantId}`)) {
      queueMicrotask(() => setIsModalOpen(true));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId]);

  const {
    data: rawEvents,
    stats,
    meta,
    loading,
    error,
    totalCount,
    refresh,
  } = useReportData('reproducao', {
    page,
    pageSize,
    // Busca, filtros e a aba "Previsão de Partos" são aplicados no servidor,
    // antes da paginação (antes filtravam só as 15 linhas já carregadas).
    filters: {
      visao: activeTab === 'PARTOS' ? 'PARTOS' : 'ESTACAO',
      busca: debouncedSearch,
      ...filterValues,
    },
  });

  const events = (rawEvents || []) as unknown as ReproductionRecord[];

  const handleOpenCreate = () => {
    setSelectedEvent(null);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  /** Lançamento novo que já abre com a égua, o tipo e o garanhão. */
  const abrirPreenchido = (dados: Record<string, unknown>) => {
    if (!canCreate) {
      toast.error('Selecione uma fazenda para lançar.');
      return;
    }
    setSelectedEvent(dados);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  // Haras > Potros > Registrar nascimento: abre direto o parto
  useEffect(() => {
    if (searchParams.get('novo') !== 'parto' || !activeTenantId) {
      return;
    }
    setSearchParams(
      (prev) => {
        const n = new URLSearchParams(prev);
        n.delete('novo');
        return n;
      },
      { replace: true }
    );
    queueMicrotask(() => abrirPreenchido({ tipo_evento: 'Parto' }));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [searchParams, activeTenantId]);

  const handleOpenEdit = (event: any) => {
    setSelectedEvent(event);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  const tentativaRef = useRef<string>(crypto.randomUUID());

  // BOV-B-06: aborto é suspeita sanitária (brucelose é de notificação obrigatória).
  const oferecerInvestigacao = async (variaveis: any) => {
    const fazendaId = variaveis.reproPayload?.fazenda_id || activeFarmId;
    if (!fazendaId || !can('bovinocultura_sanidade', 'write')) {
      return;
    }
    const data = variaveis.reproPayload.data_evento as string;
    const recentes = await contarAbortosRecentes(activeTenantId as string, fazendaId, data);
    const ok = await confirm({
      title: 'Investigar o aborto?',
      description: `${
        recentes >= 2
          ? `ATENÇÃO: ${recentes} abortos nesta fazenda em 30 dias (possível surto). `
          : ''
      }Abrir um caso clínico e agendar o exame (brucelose e leptospirose) na Sanidade? Considere colocar a matriz em quarentena (tela Animais).`,
      confirmText: 'Abrir caso e agendar exame',
    });
    if (!ok) {
      return;
    }
    try {
      await abrirInvestigacaoDeAborto({
        tenantId: activeTenantId as string,
        fazendaId,
        animalId: variaveis.animalId,
        data,
      });
      toast.success('Caso clínico aberto e exame pendente agendado na Sanidade.');
    } catch (err: any) {
      toast.error(`Não foi possível abrir a investigação: ${err.message}`);
    }
  };

  const saveReproMutation = useMutation({
    mutationFn: async ({ reproPayload, animalId, resultado, produtos }: any) => {
      // Evento NOVO: chave de idempotência por abertura do formulário + fila offline (reenviar não duplica).
      // Edição de evento existente continua direta no servidor (precisa de rede).
      if (!selectedEvent?.id) {
        const chave = `repro:${tentativaRef.current}`;
        const guardar = async (sentOnce: boolean, motivo: string) => {
          await guardarEventoReprodutivo(
            {
              reproPayload,
              animalId,
              resultado,
              produtos: produtos || [],
              insertPayload: insertPayload as Record<string, unknown>,
              chave,
            },
            {
              tenantId: activeTenantId as string,
              label: `Evento reprodutivo · ${reproPayload.tipo_evento} · ${reproPayload.data_evento}`,
              sentOnce,
              motivo,
            }
          );
          return { queued: true };
        };
        if (typeof navigator !== 'undefined' && !navigator.onLine) {
          return guardar(false, 'Sem conexão');
        }
        const { data, error, status } = (await supabase.rpc('register_reproduction_event_idem', {
          p_chave: chave,
          p_repro_payload: reproPayload,
          p_animal_id: animalId,
          p_resultado: resultado,
          p_produtos: produtos || [],
          p_insert_payload: insertPayload,
        } as never)) as unknown as {
          data: unknown;
          error: { message?: string; code?: string } | null;
          status?: number;
        };
        if (error) {
          if (classifyError(error, status) !== 'rejected') {
            return guardar(true, 'Sem conexão com o servidor');
          }
          throw error;
        }
        return data;
      }
      const { data, error } = await supabase.rpc('register_reproduction_event', {
        p_repro_payload: reproPayload,
        p_animal_id: animalId,
        p_resultado: resultado,
        p_produtos: produtos || [],
        p_insert_payload: insertPayload,
        p_event_id: selectedEvent?.id || null,
      });

      if (error) {
        throw error;
      }
      return data;
    },
    onSuccess: (resultado: any, variaveis: any) => {
      tentativaRef.current = crypto.randomUUID();
      if (!resultado?.queued && !selectedEvent?.id && variaveis?.resultado === 'Aborto') {
        void oferecerInvestigacao(variaveis);
      }
      queryClient.invalidateQueries({ queryKey: ['report'] });
      queryClient.invalidateQueries({ queryKey: ['estacao_monta_fatos'] });
      if (area.haras) {
        relerHaras();
      }
      setIsModalOpen(false);
      if (resultado?.queued) {
        toast.success(
          'Sem conexão: evento guardado no aparelho. Será enviado quando a rede voltar.'
        );
        return;
      }
      toast.success(
        selectedEvent?.id ? 'Evento reprodutivo atualizado!' : 'Evento reprodutivo cadastrado!'
      );
    },
    onError: async (err: any, variaveis: any) => {
      // REP-13/16: regra do servidor que quem tem permissão de aprovação pode forçar (parto fora do intervalo, toque antes do mínimo).
      if (
        String(err?.message ?? '').includes('lançar forçado') &&
        can('bovinocultura_reproducao', 'approve') &&
        !variaveis?.reproPayload?.forcar
      ) {
        const ok = await confirm({
          title: 'Lançar fora da regra?',
          description: `${err.message}\n\nVocê tem permissão de aprovação. Confira o brinco e a data antes de forçar.`,
          confirmText: 'Lançar mesmo assim',
        });
        if (ok) {
          saveReproMutation.mutate({
            ...variaveis,
            reproPayload: { ...variaveis.reproPayload, forcar: true },
          });
          return;
        }
      }
      toast.error(`Erro ao salvar evento reprodutivo: ${traduzErroEstoque(err.message)}`);
    },
  });

  const handleSubmit = async (data: any) => {
    const tipo = data.tipo_evento;
    const ehPalpacao = tipo === 'Palpação';
    const ehParto = tipo === 'Parto';
    const ehCobertura = tipo === 'IATF' || tipo === 'Monta';
    const ehAborto = ehParto && data.resultado === 'Aborto';

    // `resultado` depende do TIPO (antes: data.resultado || diagnóstico, o que
    // gravava lixo de outro tipo como se fosse o diagnóstico):
    //   IATF → protocolo | Palpação → diagnóstico | Parto → condição | demais → vazio
    const resultado: string | null = ehPalpacao
      ? data.resultado_diagnostico || null
      : ehParto || tipo === 'IATF'
        ? data.resultado || null
        : null;

    // Só envia os campos que pertencem ao tipo do evento.
    const payload = {
      animal_id: data.animal_id,
      tipo_evento: tipo,
      data_evento: data.data_evento,
      resultado,
      observacoes: data.observacoes || '',
      status: data.status,
      tecnico: data.tecnico || null,
      partida_semen: ehCobertura ? data.partida_semen || null : null,
      touro: ehCobertura ? data.touro || null : null,
      // REP-12 / REP-11: touro cadastrado, método da cobertura (IA, IATF, TE, FIV, monta), doadora e embrião.
      touro_animal_id: ehCobertura ? data.touro_animal_id || null : null,
      metodo_cobertura: ehCobertura ? data.metodo_cobertura || null : null,
      doadora_brinco: ehCobertura ? data.doadora_brinco || null : null,
      embriao_identificacao: ehCobertura ? data.embriao_identificacao || null : null,
      protocolo_nome: tipo === 'IATF' ? data.resultado || null : null,
      metodo_diagnostico: ehPalpacao ? data.metodo_diagnostico || null : null,
      numero_fetos: ehPalpacao && resultado === 'Prenha' ? data.numero_fetos || null : null,
      dias_gestacao:
        ehPalpacao && resultado === 'Prenha' && data.dias_gestacao
          ? parseInt(data.dias_gestacao, 10)
          : null,
      data_parto_previsto:
        ehCobertura || (ehPalpacao && resultado === 'Prenha')
          ? data.data_parto_previsto || null
          : null,
      retencao_placenta: ehParto && !ehAborto ? !!data.retencao_placenta : false,
      dificuldade_parto: ehParto && !ehAborto ? Number(data.dificuldade_parto) || null : null,
      teat_sealant: tipo === 'Secagem' ? !!data.teat_sealant : false,
      periodo_secagem:
        tipo === 'Secagem' && data.periodo_secagem ? parseInt(data.periodo_secagem, 10) : null,
      ecc: data.ecc ? parseFloat(data.ecc) : null,
      // Uma linha por cria: o servidor cadastra as vivas (brinco provisório se vier sem), com pai,
      // raça e peso ao nascer. Nulo = não mexe nas crias já cadastradas.
      ...(ehParto && data.crias ? { crias: data.crias } : {}),
      cadastrar_crias: data.cadastrar_crias !== false,
      // Na edição o formulário carrega os fármacos já aplicados; a lista enviada SUBSTITUI
      // a anterior (estorno do estoque + nova baixa), em vez de somar e duplicar.
      substituir_produtos: !!data.substituir_produtos,
    };

    // mutateAsync: o formulário só descarta o rascunho/fecha se realmente gravou.
    await saveReproMutation.mutateAsync({
      reproPayload: payload,
      animalId: data.animal_id,
      resultado: resultado ?? '',
      produtos: data.produtos || [],
    });
  };

  // BOV-B-02: a mesma tentativa de lote reenvia a mesma chave (resposta perdida não duplica).
  const tentativaLoteRef = useRef<{ conteudo: string; chave: string } | null>(null);
  const chaveDaTentativa = (conteudo: string) => {
    if (tentativaLoteRef.current?.conteudo !== conteudo) {
      tentativaLoteRef.current = { conteudo, chave: `repro-lote:${crypto.randomUUID()}` };
    }
    return tentativaLoteRef.current.chave;
  };

  const batchSaveReproMutation = useMutation({
    mutationFn: async (batchData: any[]) => {
      // UMA chamada, UMA transação: se qualquer matriz falhar, nada é gravado
      // (antes eram N chamadas soltas — falha no meio deixava o lote pela metade
      // e a nova tentativa duplicava as já gravadas).
      const eventos = batchData.map((d) => {
        const ehPalpacao = d.tipo_evento === 'Palpação';
        const resultado: string | null = ehPalpacao
          ? d.resultado_diagnostico || null
          : d.tipo_evento === 'Parto' || d.tipo_evento === 'IATF'
            ? d.resultado || null
            : null;
        const prenha = ehPalpacao && resultado === 'Prenha';
        return {
          animal_id: d.animal_id,
          brinco: d.brinco,
          tipo_evento: d.tipo_evento,
          data_evento: d.data_evento,
          resultado,
          protocolo_nome: d.tipo_evento === 'IATF' ? d.resultado || null : null,
          status: d.status,
          tecnico: d.tecnico || null,
          touro: d.touro || null,
          dias_gestacao: prenha && d.dias_gestacao ? parseInt(d.dias_gestacao, 10) : null,
          metodo_diagnostico: ehPalpacao ? d.metodo_diagnostico || null : null,
          ecc: d.ecc ?? null,
          ...(d.crias ? { crias: d.crias, cadastrar_crias: d.cadastrar_crias !== false } : {}),
          numero_fetos: null,
          periodo_secagem: d.tipo_evento === 'Secagem' ? (d.periodo_secagem ?? null) : null,
          ...(d.partida_semen ? { partida_semen: d.partida_semen } : {}),
          ...(d.metodo_cobertura ? { metodo_cobertura: d.metodo_cobertura } : {}),
          ...(d.touro_animal_id ? { touro_animal_id: d.touro_animal_id } : {}),
          ...(d.data_parto_previsto ? { data_parto_previsto: d.data_parto_previsto } : {}),
          ...(d.semen_produto_id ? { semen_produto_id: d.semen_produto_id } : {}),
          ...(d.produtos ? { produtos: d.produtos } : {}),
        };
      });

      // Sem rede: cada matriz vai para a fila do aparelho, com chave própria.
      if (typeof navigator !== 'undefined' && !navigator.onLine) {
        const lote = crypto.randomUUID();
        for (const { animal_id, brinco, produtos, ...reproPayload } of eventos) {
          await guardarEventoReprodutivo(
            {
              reproPayload,
              animalId: animal_id,
              resultado: reproPayload.resultado ?? '',
              produtos: produtos ?? [],
              insertPayload: insertPayload as Record<string, unknown>,
              chave: `repro-lote:${lote}:${animal_id}`,
            },
            {
              tenantId: activeTenantId as string,
              label: `Evento reprodutivo · ${reproPayload.tipo_evento} · ${brinco ?? animal_id}`,
              sentOnce: false,
              motivo: 'Sem conexão',
            }
          );
        }
        return { queued: true, total: eventos.length };
      }

      if (eventos.some((e) => 'produtos' in e)) {
        await exigirBaixaDeEstoqueNoServidor();
      }
      const total = await salvarLoteReprodutivo(eventos, {
        insertPayload,
        chaveDaTentativa,
        podeForcar: can('bovinocultura_reproducao', 'approve'),
        confirmar: (opcoes) => confirm(opcoes),
      });
      return { queued: false, total };
    },
    onSuccess: (r) => {
      tentativaLoteRef.current = null;
      queryClient.invalidateQueries({ queryKey: ['report'] });
      queryClient.invalidateQueries({ queryKey: ['estacao_monta_fatos'] });
      // O modal permanece aberto na etapa "Concluído" (o usuário fecha).
      toast.success(
        r.queued
          ? 'Sem conexão: lote guardado no aparelho. Será enviado quando a rede voltar.'
          : concordar(`Lançamento em lote salvo (${r.total} matriz(es))!`)
      );
    },
    onError: (err: any) => {
      toast.error(`Erro ao salvar lote reprodutivo: ${traduzErroEstoque(err.message)}`);
    },
  });

  // Aguarda de verdade: o modal só mostra "Concluído" se o lote foi gravado e
  // exibe erro (mantendo-se aberto) se falhou. Devolve quantas matrizes entraram.
  const handleBatchSubmit = async (batchData: any[]) =>
    (await batchSaveReproMutation.mutateAsync(batchData)).total;

  const deleteReproMutation = useMutation({
    mutationFn: async (id: string) => {
      const { data, error } = await supabase.rpc('rpc_delete_reproduction_event', {
        p_event_id: id,
        p_tenant_id: activeTenantId,
      });
      if (error) {
        throw error;
      }
      return data as { crias_removidas?: string[]; crias_mantidas?: string[] } | null;
    },
    onSuccess: (r) => {
      queryClient.invalidateQueries({ queryKey: ['report'] });
      queryClient.invalidateQueries({ queryKey: ['estacao_monta_fatos'] });
      if (area.haras) {
        relerHaras();
      }
      toast.success(
        r?.crias_removidas?.length
          ? `Evento excluído. Cria removida do rebanho: ${r.crias_removidas.join(', ')}.`
          : 'Evento reprodutivo excluído.'
      );
      if (r?.crias_mantidas?.length) {
        toast(
          `Continua no rebanho: ${r.crias_mantidas.join(', ')}. Já tem pesagem, manejo ou movimentação; ajuste no cadastro do animal.`,
          { duration: 10000 }
        );
      }
    },
    onError: (err: any) => {
      toast.error(`Erro ao excluir evento: ${err.message}`);
    },
  });

  const handleDelete = async (item: any) => {
    const { id } = item;
    const brinco = item.animais?.brinco ? `#${item.animais.brinco}` : 'a matriz';
    const quando = formatDateBR(item.data_evento, 'sem data');
    const isConfirmed = await confirm({
      title: 'Excluir evento reprodutivo?',
      description:
        `${item.tipo_evento} de ${brinco} em ${quando} será removido do histórico e a fase ` +
        `reprodutiva da matriz será recalculada a partir dos eventos restantes.${
          item.tipo_evento === 'Parto' && item.id_cria
            ? ' A cria sai do rebanho junto, se ainda não tiver pesagem nem manejo.'
            : item.tipo_evento === 'Desmama'
              ? ` A cria ${item.id_cria ?? ''} volta a constar como não desmamada.`
              : ''
        }`,
      confirmText: 'Excluir',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }
    deleteReproMutation.mutate(id);
  };

  const handleExport = async (format: 'csv' | 'excel' | 'pdf') => {
    // Exporta TODOS os registros do filtro/aba atuais, não só as 15 linhas da página.
    let linhas: ReproductionRecord[] = events;
    if (activeTenantId) {
      try {
        const todos = await fetchReportDataById(
          'reproducao',
          activeTenantId,
          activeFarmId || undefined,
          1,
          5000,
          {
            visao: activeTab === 'PARTOS' ? 'PARTOS' : 'ESTACAO',
            busca: debouncedSearch,
            ...filterValues,
            especieId: especieId ?? undefined,
          }
        );
        linhas = (todos.data || []) as unknown as ReproductionRecord[];
      } catch {
        toast.error('Não foi possível carregar todos os registros; exportando só a página atual.');
      }
    }
    const exportData = linhas.map((item) => ({
      Animal: item.animais?.brinco || 'N/A',
      Evento: item.tipo_evento,
      Data: formatDateBR(item.data_evento, 'N/A'),
      Resultado:
        item.resultado ||
        (item.tipo_evento === 'IATF' || item.tipo_evento === 'Monta'
          ? 'Aguardando diagnóstico'
          : '-'),
      Status: statusLabel(item.status),
      ECC: item.ecc || '-',
      Metodo: item.metodo_cobertura ? String(item.metodo_cobertura).replace('_', ' ') : '-',
      Touro: item.touro || '-',
      Partida_Semen: item.partida_semen || '-',
      Prev_Parto: item.previsaoParto ? formatDateBR(item.previsaoParto as Date | string) : '-',
      Gestacao_Dias: item.resultado === 'Prenha' ? item.diasGestacao || 0 : '-',
      Observacoes: item.observacoes || '',
    }));

    if (format === 'csv') {
      exportToCSV(exportData, 'log_reproducao');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'log_reproducao');
    } else if (format === 'pdf') {
      exportToPDF(exportData, 'log_reproducao', 'Relatório de Reprodução');
    }
  };

  const handleViewDetails = async (event: any) => {
    setIsHistoryModalOpen(true);
    setHistoryLoading(true);

    try {
      // Sem `deleted_at IS NULL` os eventos excluídos reapareciam no dossiê.
      const { data, error } = await supabase
        .from('eventos_reprodutivos')
        .select('*')
        .eq('tenant_id', activeTenantId)
        .eq('animal_id', event.animal_id || event.animais?.id)
        .is('deleted_at', null)
        .order('data_evento', { ascending: false });

      if (error) {
        throw error;
      }

      const addDias = (iso: string, dias: number) => {
        const d = new Date(`${iso}T12:00:00`);
        d.setDate(d.getDate() + dias);
        return d;
      };

      const formatISO = (d: Date) =>
        `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
      const hojeIso = getTodayStr();
      // Linha do tempo em ordem cronológica: o "próximo passo" de cada evento depende do
      // que veio DEPOIS dele (um IATF já diagnosticado não pede mais diagnóstico).
      const cronologico = [...(data || [])].sort((x: any, y: any) =>
        x.data_evento === y.data_evento
          ? String(x.created_at || '').localeCompare(String(y.created_at || ''))
          : String(x.data_evento).localeCompare(String(y.data_evento))
      );
      const depois = (e: any) =>
        cronologico.slice(cronologico.findIndex((x: any) => x.id === e.id) + 1);
      const ehCobertura = (x: any) => x.tipo_evento === 'IATF' || x.tipo_evento === 'Monta';
      const ehToqueConclusivo = (x: any) =>
        x.tipo_evento === 'Palpação' && (x.resultado === 'Prenha' || x.resultado === 'Vazia');
      const passoDe = (e: any): string => {
        const seg = depois(e);
        const proxCob = seg.find(ehCobertura);
        if (ehCobertura(e)) {
          const diag = seg.find((x: any) => x.tipo_evento === 'Palpação');
          if (diag) {
            return `Diagnosticada em ${formatDateBR(diag.data_evento)} (${diag.resultado || '—'})`;
          }
          const dataDiag = addDias(e.data_evento, regrasDoAnimal(especieId)?.ultrassomDias ?? 30);
          const venceu = e.data_evento && formatISO(dataDiag) < hojeIso;
          return `Diagnóstico a partir de ${formatDateBR(dataDiag)}${venceu ? ' — já pode ser feito' : ''}`;
        }
        if (e.tipo_evento === 'Palpação' && e.resultado === 'Prenha') {
          const fim = seg.find((x: any) => x.tipo_evento === 'Parto' || ehToqueConclusivo(x));
          if (fim?.tipo_evento === 'Parto') {
            return `Encerrada: ${fim.resultado === 'Aborto' ? 'aborto' : 'parto'} em ${formatDateBR(fim.data_evento)}`;
          }
          if (fim) {
            return `Substituída pelo toque de ${formatDateBR(fim.data_evento)} (${fim.resultado})`;
          }
          if (e.data_parto_previsto) {
            return e.data_parto_previsto < hojeIso
              ? `Previsão de parição vencida (${formatDateBR(e.data_parto_previsto)}) — verificar a matriz`
              : `Parição prevista em ${formatDateBR(e.data_parto_previsto)}`;
          }
          return 'Monitorar parição';
        }
        if (e.tipo_evento === 'Palpação' && e.resultado === 'Vazia') {
          return proxCob
            ? `Recoberta em ${formatDateBR(proxCob.data_evento)}`
            : 'Recobrir ou reentrar em protocolo de IATF';
        }
        if (e.tipo_evento === 'Palpação' && e.resultado === 'Duvidosa') {
          const res = seg.find(ehToqueConclusivo);
          return res
            ? `Resolvido em ${formatDateBR(res.data_evento)} (${res.resultado})`
            : 'Repetir o diagnóstico';
        }
        if (e.tipo_evento === 'Parto') {
          if (proxCob) {
            return `Recoberta em ${formatDateBR(proxCob.data_evento)}`;
          }
          if (e.resultado === 'Aborto') {
            return 'Investigar a causa do aborto e recobrir quando a matriz estiver apta';
          }
          if (e.resultado !== 'Natimorto') {
            const desmama = seg.find((x: any) => x.tipo_evento === 'Desmama');
            if (desmama) {
              return `Cria desmamada em ${formatDateBR(desmama.data_evento)}`;
            }
          }
          return `Recobrir a partir de ${formatDateBR(addDias(e.data_evento, 45))} (espera pós-parto de 45–60 dias)`;
        }
        if (e.tipo_evento === 'Secagem') {
          return 'Acompanhar até o parto';
        }
        if (e.tipo_evento === 'Desmama') {
          return proxCob
            ? `Recoberta em ${formatDateBR(proxCob.data_evento)}`
            : 'Recuperar condição corporal para a próxima estação';
        }
        return 'Novo ciclo';
      };

      const items = (data || []).map((e: any) => {
        const nextStep = passoDe(e);

        return {
          id: e.id,
          date: e.data_evento,
          title: `Evento: ${e.tipo_evento}`,
          subtitle: `Próximo passo: ${nextStep} | ECC: ${e.ecc ?? '-'} | ${statusLabel(e.status)}`,
          value:
            (e.tipo_evento === 'Desmama'
              ? `${e.id_cria ?? ''}${e.peso_desmama ? ` · ${quantia(e.peso_desmama)} kg` : ''}`
              : e.resultado) || (e.status === 'completed' ? '—' : statusLabel(e.status)),
          status: e.status === 'completed' ? 'success' : 'pending',
        };
      });
      setHistoryItems(items);
    } catch (err) {
      console.error(err);
      toast.error('Erro ao carregar histórico reprodutivo.');
    } finally {
      setHistoryLoading(false);
    }
  };

  // Busca, filtros e aba "Previsão de Partos" já vêm resolvidos do servidor
  // (paginados): `events` é exatamente o que deve ser exibido.

  // BOV-B-19: a desmama se corrige no bezerro, não no evento da mãe. Desmamar de novo acerta data, peso e evento.
  const corrigirDesmama = async (item: any) => {
    const abrir = (id: string) =>
      setDesmamaACorrigir({
        id,
        fazendaId: item.fazenda_id || activeFarmId,
        data: String(item.data_evento ?? '').slice(0, 10),
      });
    if (item.cria_id) {
      abrir(item.cria_id);
      return;
    }
    const r = await buscarAnimalPorBrinco(String(item.id_cria ?? ''), {
      tenantId: activeTenantId as string,
      fazendaId: item.fazenda_id || activeFarmId,
    }).catch(() => null);
    if (r?.tipo === 'achado') {
      abrir(r.animal.id);
    } else {
      toast.error(
        r
          ? (avisoDoBrinco(item.id_cria, r, 'Animal') as string)
          : 'Não foi possível procurar o brinco. Confira a internet e tente de novo.'
      );
    }
  };

  const resultadoCelula = (item: any) => {
    if (item.tipo_evento === 'Palpação' && item.resultado === 'Prenha') {
      const encerrada = item.situacaoGestacao && item.situacaoGestacao !== 'ATIVA';
      const textoDesfecho: Record<string, string> = {
        PARTO: 'Encerrada · parto',
        ABORTO: 'Encerrada · aborto',
        REVERTIDA: 'Revertida · toque vazio',
        RECONFIRMADA: 'Reconfirmada em novo toque',
      };
      const prev = item.previsaoParto ? formatDateBR(item.previsaoParto) : null;

      if (encerrada) {
        return (
          <div
            style={{ display: 'flex', flexDirection: 'column', gap: '2px', alignItems: 'center' }}
          >
            <span className="status-pill info">Prenha</span>
            <span style={{ fontSize: '10px', color: '#64748b', fontWeight: 600 }}>
              {textoDesfecho[item.situacaoGestacao] ?? 'Encerrada'}
              {item.dataDesfecho ? ` em ${formatDateBR(item.dataDesfecho)}` : ''}
            </span>
          </div>
        );
      }

      const progresso = Math.min(100, item.progressoGestacao || 0);
      const cor = item.atrasada ? '#ef4444' : progresso > 80 ? '#f59e0b' : '#ec4899';
      return (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '4px', minWidth: '150px' }}>
          <div
            style={{
              display: 'flex',
              justifyContent: 'space-between',
              fontSize: '10px',
              fontWeight: 800,
              color: item.atrasada ? '#ef4444' : 'hsl(var(--text-muted))',
            }}
          >
            <span>{prev ? `Parto: ${prev}` : 'Sem previsão'}</span>
            <span>{Math.round(progresso)}%</span>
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
                transition: 'width 0.7s',
                backgroundColor: cor,
                width: `${progresso}%`,
              }}
            />
          </div>
          <span
            style={{
              fontSize: '9px',
              fontWeight: 800,
              color: '#94a3b8',
            }}
          >
            {quantos(item.diasGestacao || 0, 'dia', 'dias')} de gestação
            {item.atrasada ? ' · PREVISÃO VENCIDA' : ''}
            {item.concepcaoEstimada ? ' · estimado pela data do toque' : ''}
          </span>
        </div>
      );
    }

    if (item.id_cria && (item.tipo_evento === 'Desmama' || item.tipo_evento === 'Parto')) {
      const peso = item.tipo_evento === 'Desmama' ? item.peso_desmama : null;
      return (
        <div style={{ display: 'flex', flexDirection: 'column', gap: 2, alignItems: 'center' }}>
          {item.resultado && (
            <span className={`status-pill ${item.resultado === 'Distocia' ? 'warning' : 'info'}`}>
              {item.resultado}
            </span>
          )}
          <span style={{ fontSize: 12, color: '#64748b' }}>
            {item.id_cria}
            {peso ? ` · ${Number(peso).toLocaleString('pt-BR')} kg` : ''}
          </span>
        </div>
      );
    }
    const resultado = item.resultado as string | null;
    if (!resultado) {
      return (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span style={{ fontSize: '11px', color: '#94a3b8' }}>—</span>
        </div>
      );
    }
    const classe =
      resultado === 'Vazia' || resultado === 'Distocia'
        ? 'warning'
        : resultado === 'Aborto'
          ? 'danger'
          : 'info';
    const rotulo = item.tipo_evento === 'IATF' ? `Protocolo: ${resultado}` : resultado;
    return (
      <div style={{ display: 'flex', justifyContent: 'center' }}>
        <span className={`status-pill ${classe}`}>{rotulo}</span>
      </div>
    );
  };

  const columns = [
    {
      header: peloNome ? 'Matriz' : 'Matriz / Brinco',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span className="main-text" style={{ fontWeight: 800, color: 'hsl(var(--text-main))' }}>
            #{item.animais?.brinco || 'N/A'}
          </span>
          <span
            className="sub-meta"
            style={{ color: '#64748b', fontSize: '10px', fontWeight: 600 }}
          >
            {item.animais?.raca || 'Raça não informada'}
          </span>
          {item.animais?.situacao_reprodutiva && (
            <span
              className="status-pill info"
              style={{ fontSize: '9px', alignSelf: 'flex-start' }}
              title="Situação reprodutiva atual da matriz"
              data-testid="situacao-reprodutiva"
            >
              {SITUACOES_REPRODUTIVAS[item.animais.situacao_reprodutiva] ??
                item.animais.situacao_reprodutiva}
              {item.animais.numero_partos > 0
                ? ` · ${ordemDeParto(item.animais.numero_partos)}`
                : ''}
            </span>
          )}
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Evento',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '4px', textAlign: 'left' }}>
          <div style={{ display: 'flex', alignItems: 'center', gap: '6px' }}>
            {item.tipo_evento === 'Parto' ? (
              <Baby size={14} color="#ec4899" />
            ) : (
              <Thermometer size={14} color="#3b82f6" />
            )}
            <span style={{ fontSize: '12px', fontWeight: 700, color: 'hsl(var(--text-main))' }}>
              {item.tipo_evento}
            </span>
            {item.metodo_cobertura && (
              <span
                className="status-pill info"
                style={{ fontSize: '9px' }}
                title="Método de cobertura"
              >
                {String(item.metodo_cobertura).replace('_', ' ')}
              </span>
            )}
          </div>
          {item.touro && (
            <span
              style={{
                fontSize: '9px',
                fontWeight: 800,
                color: 'hsl(var(--text-muted))',
              }}
            >
              {palavraDoPapel('reprodutor', peloNome ? null : especieId) === 'touro' && !peloNome
                ? 'Touro'
                : 'Reprodutor'}
              : {item.touro}
            </span>
          )}
        </div>
      ),
      align: 'left' as const,
    },

    {
      header: 'Data do Evento',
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
          <span>{formatDateBR(item.data_evento, 'N/A')}</span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Resultado / Gestação',
      accessor: resultadoCelula,
      align: 'center' as const,
    },
    {
      header: 'Status',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span
            style={{
              fontSize: '10px',
              fontWeight: 800,
              color: STATUS_COLOR[item.status ?? 'completed'] ?? '#94a3b8',
            }}
          >
            {statusLabel(item.status)}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
  ];

  return (
    <div className="repro-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb paths={[{ label: area.nome, href: area.inicio }, { label: 'Reprodução' }]} />
          <h1 className="page-title">Reprodução</h1>
          <p className="page-subtitle">
            {abaHaras
              ? (RESUMO_DA_ABA[abaHaras] ??
                'Cada égua mostra o próximo passo. O sistema calcula o dia a partir da ovulação.')
              : 'Controle de biotecnologias, diagnóstico de gestação e monitoramento de parição em tempo real.'}
          </p>
        </div>
        <div className="page-actions">
          {activeTab !== 'PROTOCOLOS' &&
            activeTab !== 'TEMPLATES' &&
            comLotes &&
            can('bovinocultura_reproducao', 'write') && (
              <button className="glass-btn secondary" onClick={() => setIsDesmamaOpen(true)}>
                <Scale size={18} />
                Desmamar lote
              </button>
            )}
          {activeTab !== 'PROTOCOLOS' &&
            activeTab !== 'TEMPLATES' &&
            comLotes &&
            can('bovinocultura_reproducao', 'write') && (
              <button
                className="glass-btn secondary"
                disabled={!canCreate}
                title={canCreate ? undefined : 'Selecione uma fazenda para lançar'}
                onClick={() => setIsBatchModalOpen(true)}
              >
                <ClipboardCheck size={18} />
                Lançamento lote
              </button>
            )}

          {abaHaras === 'EMBRIOES' || abaHaras === 'SEMEN'
            ? podeNoHaras &&
              (abaHaras === 'EMBRIOES' || can('logistica', 'write')) && (
                <>
                  {abaHaras === 'EMBRIOES' && (
                    <button
                      className="glass-btn secondary"
                      onClick={() => setPainelDoHaras({ tipo: 'compra' })}
                    >
                      Embrião comprado
                    </button>
                  )}
                  <button
                    className="primary-btn"
                    onClick={() =>
                      setPainelDoHaras({ tipo: abaHaras === 'EMBRIOES' ? 'coleta' : 'semen' })
                    }
                  >
                    <Plus size={18} />
                    {abaHaras === 'EMBRIOES' ? 'Nova coleta' : 'Guardar sêmen'}
                  </button>
                </>
              )
            : area.haras
              ? podeNoHaras && (
                  <>
                    <button
                      className="glass-btn secondary"
                      onClick={() => abrirPreenchido({ tipo_evento: 'Monta' })}
                    >
                      Nova cobertura
                    </button>
                    <button
                      className="primary-btn"
                      onClick={() => setPainelDoHaras({ tipo: 'controle' })}
                    >
                      <Plus size={18} />
                      Lançar controle
                    </button>
                  </>
                )
              : activeTab === 'TEMPLATES'
                ? can('bovinocultura_reproducao', 'write') && (
                    <button className="primary-btn" onClick={() => setIsTemplateFormOpen(true)}>
                      <Plus size={18} />
                      Novo template
                    </button>
                  )
                : activeTab === 'PROTOCOLOS'
                  ? can('bovinocultura_reproducao', 'write') && (
                      <button
                        className="primary-btn"
                        disabled={!canCreate}
                        title={canCreate ? undefined : 'Selecione uma fazenda para lançar'}
                        onClick={() => setIsProtocolModalOpen(true)}
                      >
                        <Plus size={18} />
                        Novo protocolo
                      </button>
                    )
                  : can('bovinocultura_reproducao', 'write') && (
                      <button
                        className="primary-btn"
                        disabled={!canCreate}
                        title={canCreate ? undefined : 'Selecione uma fazenda para lançar'}
                        onClick={handleOpenCreate}
                      >
                        <Plus size={18} />
                        Novo registro
                      </button>
                    )}
        </div>
      </header>
      <SeletorDeCriacao />

      {/* KPI Grid — sempre visível */}
      {abaHaras ? (
        <IndicadoresDaReproducao aba={abaHaras} />
      ) : (
        <div className="next-gen-kpi-grid">
          {loading
            ? Array(4)
                .fill(0)
                .map((_, i) => <KPISkeleton key={i} />)
            : stats?.map((stat: any, idx: number) => <TauzeStatCard key={idx} {...stat} />)}
        </div>
      )}

      {abaHaras === 'EMBRIOES' && (
        <ListaDeEmbrioes
          aoMudarAba={setActiveTab}
          busca={searchTerm}
          aoBuscar={setSearchTerm}
          podeLancar={podeNoHaras}
          aoAbrirPainel={setPainelDoHaras}
        />
      )}
      {abaHaras === 'SEMEN' && (
        <ListaDoSemen
          aoMudarAba={setActiveTab}
          busca={searchTerm}
          aoBuscar={setSearchTerm}
          podeGuardar={podeNoHaras && can('logistica', 'write')}
          aoAbrirPainel={setPainelDoHaras}
        />
      )}
      {(abaHaras === 'ACOMPANHAMENTO' || abaHaras === 'PRENHEZES') && (
        <ListasDaReproducao
          aba={abaHaras}
          aoMudarAba={setActiveTab}
          busca={searchTerm}
          aoBuscar={setSearchTerm}
          podeLancar={podeNoHaras}
          aoAbrirPainel={setPainelDoHaras}
          aoInseminar={(egua) =>
            abrirPreenchido({
              animal_id: egua.id,
              tipo_evento: 'IATF',
              metodo_cobertura: 'IA',
              touro: egua.garanhao_nome,
              touro_animal_id: egua.garanhao_id,
            })
          }
          aoRegistrarParto={(egua) => abrirPreenchido({ animal_id: egua.id, tipo_evento: 'Parto' })}
        />
      )}

      {(!abaHaras || abaHaras === 'ESTACAO') && (
        <>
          {/* Abas, busca e filtro */}
          <div className="tauze-controls-row">
            {abaHaras ? (
              <AbasDaReproducao valor={abaHaras} aoMudar={setActiveTab} />
            ) : (
              <div className="tauze-tab-group">
                <button
                  className={`tauze-tab-item ${activeTab === 'ESTACAO' ? 'active' : ''}`}
                  onClick={() => setActiveTab('ESTACAO')}
                >
                  Estação de Monta
                </button>
                <button
                  className={`tauze-tab-item ${activeTab === 'PARTOS' ? 'active' : ''}`}
                  onClick={() => setActiveTab('PARTOS')}
                >
                  Previsão de Partos
                </button>
                <button
                  className={`tauze-tab-item ${activeTab === 'PROTOCOLOS' || activeTab === 'TEMPLATES' ? 'active' : ''}`}
                  onClick={() => setActiveTab('PROTOCOLOS')}
                >
                  Protocolos
                </button>
              </div>
            )}

            <div className="tauze-search-wrapper">
              <Search size={18} className="s-icon" />
              <input
                type="text"
                className="tauze-search-input"
                placeholder={
                  activeTab === 'PROTOCOLOS' || activeTab === 'TEMPLATES'
                    ? 'Buscar protocolo ou template...'
                    : peloNome
                      ? 'Buscar pelo nome ou pela marca da matriz...'
                      : 'Buscar pelo brinco da matriz...'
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
                  onClick={() => setShowExportMenu((v) => !v)}
                >
                  <FileText size={20} />
                </button>
                <div className={`export-menu ${showExportMenu ? 'active' : ''}`}>
                  <button
                    onClick={() => {
                      handleExport('csv');
                      setShowExportMenu(false);
                    }}
                  >
                    CSV
                  </button>
                  <button
                    onClick={() => {
                      handleExport('excel');
                      setShowExportMenu(false);
                    }}
                  >
                    Excel (.xlsx)
                  </button>
                  <button
                    onClick={() => {
                      handleExport('pdf');
                      setShowExportMenu(false);
                    }}
                  >
                    PDF
                  </button>
                </div>
              </div>
            </div>
          </div>

          {!loading && (
            <ReproductionAlerts
              alertas={(meta as any)?.alertasRepro}
              onLancarLote={(tipo, ids, rotulo) => {
                setAnimaisAlerta({ ids, tipo, rotulo });
                setIsBatchModalOpen(true);
              }}
            />
          )}

          <CarenciaLeiteAviso tenantId={activeTenantId} />

          <ConcepcaoPorPainel fazendaId={activeFarmId || null} especieId={especieId} />

          {activeTab === 'ESTACAO' && <EstacaoMontaPanel />}

          <ReproductionFilterModal
            isOpen={showAdvancedFilters && (activeTab === 'ESTACAO' || activeTab === 'PARTOS')}
            onClose={() => setShowAdvancedFilters(false)}
            filters={filterValues}
            setFilters={setFilterValues}
          />

          {/* Aba Protocolos — renderiza o ProtocolManagement com sub-tabs Protocolos/Templates */}
          {activeTab === 'PROTOCOLOS' || activeTab === 'TEMPLATES' ? (
            <ProtocolManagement
              activeTab={activeTab}
              setActiveTab={setActiveTab}
              onOpenCreate={() => setIsProtocolModalOpen(true)}
              externalTemplateOpen={isTemplateFormOpen}
              onExternalTemplateClose={() => setIsTemplateFormOpen(false)}
              searchTerm={searchTerm}
              showFilters={showAdvancedFilters}
              onCloseFilters={() => setShowAdvancedFilters(false)}
            />
          ) : (
            <div className="management-content">
              <ModernTable
                emptyState={
                  error ? (
                    <FalhaAoCarregar oQue="os eventos reprodutivos" aoTentar={refresh} />
                  ) : debouncedSearch ||
                    filterValues.tipo_evento !== 'all' ||
                    filterValues.results.length > 0 ||
                    filterValues.dateStart ||
                    filterValues.dateEnd ||
                    filterValues.nearParto ||
                    filterValues.situacao_reprodutiva ||
                    filterValues.minECC > 1 ||
                    filterValues.maxECC < 5 ? (
                    <EmptyState
                      title="Nenhum resultado para os filtros"
                      description="Nenhum evento corresponde à busca ou aos filtros aplicados. Ajuste ou limpe os filtros."
                      icon={Search}
                    />
                  ) : activeTab === 'PARTOS' ? (
                    <EmptyState
                      title="Nenhuma gestação ativa"
                      description="Quando um toque confirmar prenhez (e ainda não houver parto lançado), a matriz aparece aqui ordenada pela data prevista do parto."
                      icon={Baby}
                    />
                  ) : (
                    <EmptyState
                      title="Nenhum evento reprodutivo"
                      description="Não há registros reprodutivos para esta unidade. Inicie o controle registrando a primeira inseminação ou diagnóstico."
                      actionLabel="Novo Evento"
                      onAction={
                        can('bovinocultura_reproducao', 'write') ? handleOpenCreate : undefined
                      }
                      icon={Heart}
                    />
                  )
                }
                data={events}
                columns={columns}
                loading={loading}
                hideHeader={true}
                totalCount={totalCount}
                currentPage={page}
                onPageChange={setPage}
                itemsPerPage={pageSize}
                searchPlaceholder="Pesquisar por animal ou tipo de evento..."
                actions={(item) => (
                  <div className="modern-actions">
                    <button
                      className="action-dot info"
                      onClick={() => handleViewDetails(item)}
                      title="Dossiê"
                    >
                      <History size={18} />
                    </button>
                    {can('bovinocultura_reproducao', 'write') && item.tipo_evento !== 'Desmama' && (
                      <button
                        className="action-dot edit"
                        onClick={() => handleOpenEdit(item)}
                        title="Editar"
                      >
                        <Edit3 size={18} />
                      </button>
                    )}
                    {can('bovinocultura_reproducao', 'write') &&
                      item.tipo_evento === 'Desmama' &&
                      !!item.id_cria && (
                        <button
                          className="action-dot edit"
                          onClick={() => void corrigirDesmama(item)}
                          title="Corrigir desmama (data e peso)"
                        >
                          <Edit3 size={18} />
                        </button>
                      )}
                    {can('bovinocultura_reproducao', 'delete') && (
                      <button
                        className="action-dot delete"
                        onClick={() => handleDelete(item)}
                        title="Excluir"
                      >
                        <Trash2 size={18} />
                      </button>
                    )}
                  </div>
                )}
              />
            </div>
          )}
        </>
      )}

      <PaineisDaReproducao
        painel={painelDoHaras}
        aoFechar={() => setPainelDoHaras(null)}
        aoAbrir={setPainelDoHaras}
      />

      <ReproductionForm
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        actionId={formActionId}
        onSubmit={handleSubmit}
        initialData={selectedEvent}
        loading={saveReproMutation.isPending || batchSaveReproMutation.isPending}
      />

      <HistoryModal
        isOpen={isHistoryModalOpen}
        onClose={() => setIsHistoryModalOpen(false)}
        title="Dossiê Reprodutivo"
        subtitle="Rastreabilidade do ciclo e próximos passos da matriz"
        items={historyItems}
        loading={historyLoading}
      />

      <BatchReproModal
        isOpen={isBatchModalOpen}
        onClose={() => {
          setIsBatchModalOpen(false);
          setAnimaisAlerta(null);
        }}
        animaisAlerta={animaisAlerta}
        onBatchSubmit={handleBatchSubmit}
        activeFarmId={activeFarmId || ''}
        tenantId={activeTenantId || ''}
      />

      <DesmamaModal isOpen={isDesmamaOpen} onClose={() => setIsDesmamaOpen(false)} />
      {desmamaACorrigir && (
        <DesmamaModal
          key={desmamaACorrigir.id}
          isOpen
          onClose={() => setDesmamaACorrigir(null)}
          corrigir={desmamaACorrigir}
        />
      )}

      <ProtocolForm isOpen={isProtocolModalOpen} onClose={() => setIsProtocolModalOpen(false)} />
    </div>
  );
};
