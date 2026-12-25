import { VermesPainel } from './components/VermesPainel';
import { temControleDeVermes } from '../../constants/especies';
import { mensagemErro } from '../../lib/mensagemErro';
import { DicaDePrimeiraVisita } from '../../components/Ajuda/DicaDePrimeiraVisita';
import { quantos } from '../../lib/concordar';
import React, { useState, useEffect } from 'react';
import { usePersistentState } from '../../hooks/usePersistentState';
import { useDebounce } from '../../hooks/useDebounce';
import { hasDraftForKey } from '../../hooks/useFormDraft';

import { useNavigate, useSearchParams } from 'react-router-dom';
import {
  HeartPulse,
  Plus,
  AlertCircle,
  ShieldCheck,
  ScanLine,
  Calendar,
  FlaskConical,
  Trash2,
  Edit3,
  CheckCircle2,
  Search,
  Filter,
  ClipboardList,
  Stethoscope,
  History,
  FileText,
  CalendarCheck,
} from 'lucide-react';
import { useConfirm } from '../../contexts/ConfirmContext';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { supabase } from '../../lib/supabase';
import { traduzErroEstoque } from '../../lib/estoqueErros';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { SeletorDeCriacao } from './components/SeletorDeCriacao';
import { useReportData, fetchReportDataById } from '../../hooks/useReportData';
import { HealthForm } from '../../components/Forms/HealthForm';
import { HistoryModal } from '../../components/Modals/HistoryModal';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { CurralSessaoModal } from './components/CurralSessaoModal';
import { SanidadePainelResumo } from './components/SanidadePainelResumo';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { FalhaAoCarregar } from '../../components/Feedback/FalhaAoCarregar';
import { HealthProtocolsModal } from './components/HealthProtocolsModal';
import { CalendarioSanitarioModal } from './components/CalendarioSanitarioModal';
import { CasosClinicosModal } from './components/CasosClinicosModal';
import { ReservasReceitasModal } from './components/ReservasReceitasModal';
import {
  criaReforco,
  ehProcedimento,
  normalizarTipoManejo,
  tipoPadraoDaCategoria,
} from '../../constants/sanidade';
import { HealthFilterModal } from './components/HealthFilterModal';
import './HealthManagement.css';
import toast from 'react-hot-toast';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { useAreaDosAnimais } from '../../lib/criacaoDaRota';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { usePermissions } from '../../hooks/usePermissions';
import {
  addDaysISO,
  calcLiberacaoCarencia,
  carenciaAbateEfetiva,
  toLocalISODate,
} from '../../utils/zootecnia';
import { fmtDateBR } from '../../utils/report-utils';
import { esquecer } from '../../lib/umaVezPorDia';
import { calcConsumoTotal } from '../../components/Forms/ConsumptionCart';

/** Data 'YYYY-MM-DD' -> dd/mm/aaaa sem deslocamento de fuso; '—' se vazia. */
const fmtDia = (raw?: string | null): string => (raw ? fmtDateBR(raw) : '—');

/** Hoje (data local, não UTC) em AAAA-MM-DD. */
const hojeISO = (): string => {
  const d = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
};

interface HealthRecord {
  id: string;
  animal_id?: string;
  titulo?: string;
  produto?: string;
  dose?: string;
  tipo?: string;
  status?: string;
  data_manejo?: string;
  data_evento?: string;
  data_vacinacao?: string;
  data_nascimento?: string;
  peso?: number;
  carencia_dias?: number;
  isBlocked?: boolean;
  targetName?: string;
  observacao?: string;
  [key: string]: unknown;
}

export const HealthManagement: React.FC = () => {
  const {
    activeFarm,
    activeFarmId,
    activeTenantId,
    especieId,
    applyFarmFilter,
    canCreate,
    insertPayload,
  } = useFarmFilter();
  const area = useAreaDosAnimais();
  const { can } = usePermissions();
  const { confirm } = useConfirm();
  const navigate = useNavigate();
  const idProtocoloReprodutivo = (item: HealthRecord): string | null => {
    // SAN-15: o manejo de protocolo reprodutivo é do protocolo (a baixa acontece na etapa).
    const ref = /\[PROTOCOLO:([0-9a-f-]{36})\]/i.exec(String(item.observacao || ''));
    if (item.origem === 'PROTOCOLO_REPRODUTIVO' || ref) {
      return ref ? ref[1] : '';
    }
    return null;
  };
  const queryClient = useQueryClient();
  const [searchTerm, setSearchTerm] = useState('');
  const [searchParams, setSearchParams] = useSearchParams();
  // Vermes e anemia só existe em ovinos e caprinos: em outra criação o endereço abre os manejos.
  const abaPedida = searchParams.get('tab') || 'MANEJOS';
  const comVermes = temControleDeVermes(especieId);
  const activeTab = abaPedida === 'VERMES' && !comVermes ? 'MANEJOS' : abaPedida;
  const naAbaVermes = activeTab === 'VERMES';
  const [avaliandoVermes, setAvaliandoVermes] = useState(false);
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
  const [formActionId, setFormActionId] = useState<number>(0);
  const [selectedEvent, setSelectedEvent] = useState<any>(null);
  const [isHistoryModalOpen, setIsHistoryModalOpen] = useState(false);
  const [historyItems, setHistoryItems] = useState<any[]>([]);
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'HealthManagement_showAdvancedFilters',
    false
  );
  const [filterValues, setFilterValues] = useState({
    status: 'all',
    tipo: 'all',
    onlyBlocked: false,
    minCarencia: 0,
    dateStart: '',
    dateEnd: '',
  });
  const [isProtocolsModalOpen, setIsProtocolsModalOpen] = useState(false);
  const [isCalendarioOpen, setIsCalendarioOpen] = useState(false);
  const [isCurralOpen, setIsCurralOpen] = useState(false);
  const [isCasosOpen, setIsCasosOpen] = useState(false);
  const [isReservasOpen, setIsReservasOpen] = useState(false);
  const [page, setPage] = useState(1);
  const pageSize = 12;

  // Auto-reabrir: restaura formulário se existe rascunho (usuário navegou sem cancelar)
  useEffect(() => {
    if (!activeTenantId || isModalOpen) {
      return;
    }
    if (hasDraftForKey(`health_form_${activeTenantId}`)) {
      // eslint-disable-next-line react-hooks/set-state-in-effect
      setIsModalOpen(true);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId]);

  const debouncedSearchTerm = useDebounce(searchTerm, 300);

  // Busca/filtros/aba vão para o SERVIDOR (antes só a página de 12 era filtrada).
  const serverFilters = React.useMemo(
    () => ({
      ...filterValues,
      searchTerm: debouncedSearchTerm,
      tab: naAbaVermes ? 'MANEJOS' : activeTab,
    }),
    [filterValues, debouncedSearchTerm, activeTab, naAbaVermes]
  );
  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setPage(1);
  }, [serverFilters]);

  const {
    data: rawEvents,
    stats,
    loading,
    error,
    totalCount,
    refresh,
  } = useReportData('sanidade-animal', { page, pageSize, filters: serverFilters });
  const events = (rawEvents || []) as unknown as HealthRecord[];

  const handleOpenCreate = () => {
    setSelectedEvent(null);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  const handleOpenEdit = (event: any) => {
    setSelectedEvent(event);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  const deleteHealthMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.rpc('rpc_delete_health_event', {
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
      toast.error(`Erro ao excluir registro: ${mensagemErro(err)}`);
    },
    onSuccess: () => {
      esquecer('quarentena');
      queryClient.invalidateQueries({ queryKey: ['report'] });
      toast.success('Registro sanitário excluído!');
    },
  });

  const applyProtocolMutation = useMutation({
    mutationFn: async (insertions: any[]) => {
      // Utiliza a nova RPC transacional para garantir consistência no banco de dados (ACID)
      const { error } = await supabase.rpc('apply_health_protocol', {
        p_payload: insertions,
      });
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['report'] });
      setIsProtocolsModalOpen(false);
      toast.success('Protocolo aplicado com sucesso!');
    },
    onError: (err: any) => {
      toast.error(`Erro ao aplicar protocolo: ${err.message}`);
    },
  });

  const handleDelete = async (id: string) => {
    const isConfirmed = await confirm({
      title: 'Excluir registro sanitário?',
      description:
        'Remove também a movimentação de estoque vinculada e cancela os reforços ainda pendentes deste manejo. Esta ação não pode ser desfeita.',
      confirmText: 'Excluir',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (isConfirmed) {
      deleteHealthMutation.mutate(id);
    }
  };

  const handleViewDetails = (event: any) => {
    const items: any[] = [];

    // 1. Identificação do Manejo
    items.push({
      id: '1',
      date: event.data_manejo,
      title: event.titulo || event.produto || 'Manejo Sanitário',
      subtitle: `Tipo: ${event.tipo || '—'} • Via: ${event.via_aplicacao || 'N/A'} • Aplicador: ${event.aplicador || 'N/I'}`,
      value: event.status === 'REALIZADO' ? 'REALIZADO' : event.status || 'PENDENTE',
      status:
        event.status === 'REALIZADO' ? 'success' : event.status === 'PENDENTE' ? 'warning' : 'info',
    });

    // 2. Fármaco / Produto
    if (event.produto) {
      items.push({
        id: '2',
        date: event.data_manejo,
        title: `Fármaco: ${event.produto}`,
        subtitle: `Dose: ${event.dose || 'N/D'} • Local: ${event.local_aplicacao || 'N/I'}`,
        value: event.dose || '—',
        status: 'info',
      });
    }

    // 3. Carência Abate
    // Mesma regra do romaneio (banco): bloqueado até o dia em que manejo + carência
    // vence, inclusive; o primeiro dia liberado é o seguinte. Só vale p/ REALIZADO.
    const diasAbate = carenciaAbateEfetiva(event);
    const libAbate = calcLiberacaoCarencia(event.data_manejo, diasAbate);
    if (libAbate) {
      const ativo = libAbate.bloqueado && event.status === 'REALIZADO';
      const ultimoDiaBloqueado = new Date(libAbate.dataLiberacao);
      ultimoDiaBloqueado.setDate(ultimoDiaBloqueado.getDate() - 1);
      items.push({
        id: '3',
        date: event.data_manejo,
        title: `Carência Abate — ${quantos(diasAbate, 'dia', 'dias')}`,
        subtitle:
          event.status !== 'REALIZADO'
            ? `Manejo ${event.status || 'PENDENTE'}: a carência só passa a valer quando for realizado.`
            : ativo
              ? `Bloqueado até ${ultimoDiaBloqueado.toLocaleDateString('pt-BR')} — liberado a partir de ${libAbate.dataLiberacao.toLocaleDateString('pt-BR')} (${libAbate.diasRestantes}d restantes)`
              : `Liberado desde ${libAbate.dataLiberacao.toLocaleDateString('pt-BR')}`,
        value: ativo ? 'BLOQUEADO' : event.status === 'REALIZADO' ? 'LIBERADO' : 'AGUARDA',
        status: ativo ? 'warning' : event.status === 'REALIZADO' ? 'success' : 'info',
      });
    }

    // 4. Carência Leite
    const diasLeite = Number(event.carencia_leite_dias) || 0;
    const libLeite = calcLiberacaoCarencia(event.data_manejo, diasLeite);
    if (libLeite) {
      const ativo = libLeite.bloqueado && event.status === 'REALIZADO';
      const ultimoDiaDescarte = new Date(libLeite.dataLiberacao);
      ultimoDiaDescarte.setDate(ultimoDiaDescarte.getDate() - 1);
      items.push({
        id: '4',
        date: event.data_manejo,
        title: `Carência Leite — ${quantos(diasLeite, 'dia', 'dias')}`,
        subtitle:
          event.status !== 'REALIZADO'
            ? `Manejo ${event.status || 'PENDENTE'}: a carência só passa a valer quando for realizado.`
            : ativo
              ? `Descarte até ${ultimoDiaDescarte.toLocaleDateString('pt-BR')} (${libLeite.diasRestantes}d restantes)`
              : `Leite liberado desde ${libLeite.dataLiberacao.toLocaleDateString('pt-BR')}`,
        value: ativo ? 'DESCARTE' : event.status === 'REALIZADO' ? 'LIBERADO' : 'AGUARDA',
        status: ativo ? 'warning' : event.status === 'REALIZADO' ? 'success' : 'info',
      });
    }

    // 5. Vínculo com Protocolo Reprodutivo (detecta referência [PROTOCOLO:...])
    const protocolRef = (event.observacao || '').match(/\[PROTOCOLO:([^\]]+)\]/);
    if (protocolRef) {
      items.push({
        id: '5',
        date: event.data_manejo,
        title: 'Origem: Protocolo Reprodutivo',
        subtitle: `Gerado automaticamente via Protocolo ID ${protocolRef[1]}. Acesse Reprodução > Protocolos para gerenciar.`,
        value: 'PROTOCOLO',
        status: 'info',
      });
    }

    // 5b. Rastreabilidade do frasco (lote e validade da embalagem)
    if (event.lote_produto || event.validade_produto) {
      items.push({
        id: '5b',
        date: event.data_manejo,
        title: 'Frasco aplicado',
        subtitle: [
          event.lote_produto ? `Lote ${event.lote_produto}` : null,
          event.validade_produto ? `validade ${fmtDateBR(event.validade_produto)}` : null,
        ]
          .filter(Boolean)
          .join(' · '),
        value: 'Rastreio',
        status: 'info',
      });
    }

    // 6. Observação
    if (event.observacao && !protocolRef) {
      items.push({
        id: '6',
        date: event.data_manejo,
        title: 'Observações',
        subtitle: event.observacao,
        value: 'Nota',
        status: 'info',
      });
    }

    // 7. Veterinário responsável
    if (event.veterinario) {
      items.push({
        id: '7',
        date: event.data_manejo,
        title: `Responsável: ${event.veterinario}`,
        subtitle: event.receituario
          ? `Receituário: ${event.receituario}`
          : 'Sem receituário registrado',
        value: 'Resp.',
        status: 'info',
      });
    }

    setIsHistoryModalOpen(true);
    setHistoryItems(items);
  };

  const tableColumns = [
    {
      header: 'Fármaco / Manejo',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span className="main-text" style={{ fontWeight: 800, color: 'hsl(var(--text-main))' }}>
            {item.produto || item.titulo || 'Manejo Geral'}
          </span>
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: '4px',
              fontWeight: 700,
              fontSize: '10px',
              color: 'hsl(var(--text-muted))',
            }}
          >
            <HeartPulse
              size={12}
              color={normalizarTipoManejo(item.tipo) === 'vacina' ? '#6366f1' : '#10b981'}
            />
            {item.tipo} {item.via_aplicacao ? `• ${item.via_aplicacao}` : ''}
          </div>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Alvo (Animal / Lote)',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span
            className="main-text"
            style={{ fontWeight: 700, color: 'hsl(var(--text-secondary))' }}
          >
            {item.targetName}
          </span>
          <span
            className="sub-meta"
            style={{
              fontWeight: 700,
              fontSize: '9px',
              color: '#94a3b8',
            }}
          >
            {item.targetType}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Dosagem & Local',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: '4px',
              fontWeight: 700,
              color: 'hsl(var(--text-secondary))',
              fontSize: '12px',
            }}
          >
            <FlaskConical size={14} color="#3b82f6" />
            <span>
              {item.dose || 'N/A'}
              {item.dose && item.lote_id ? ' por animal' : ''}
            </span>
          </div>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Segurança (Carência)',
      accessor: (item: any) => {
        // SAN-20: carência é do manejo já realizado; agendado/cancelado não está "liberado" de nada.
        if (item.status !== 'REALIZADO') {
          return <span style={{ color: '#94a3b8', fontWeight: 700 }}>—</span>;
        }
        if (item.isBlocked) {
          return (
            <div
              style={{
                display: 'flex',
                flexDirection: 'column',
                alignItems: 'center',
                justifyContent: 'center',
                minWidth: '140px',
              }}
            >
              <div
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: '4px',
                  fontSize: '11px',
                  fontWeight: 900,
                  color: '#dc2626',
                  marginBottom: '2px',
                }}
              >
                <AlertCircle size={14} />
                <span>BLOQUEADO ({item.diasRestantes}d)</span>
              </div>
              <span
                style={{
                  fontSize: '9px',
                  fontWeight: 700,
                  color: '#94a3b8',
                }}
              >
                Bloqueado até:{' '}
                {item.dataLiberacao instanceof Date &&
                !isNaN(new Date(item.dataLiberacao).getTime())
                  ? (() => {
                      // dataLiberacao = 1º dia livre; o último dia bloqueado (inclusive,
                      // regra do romaneio no banco) é o dia anterior.
                      const ultimo = new Date(item.dataLiberacao);
                      ultimo.setDate(ultimo.getDate() - 1);
                      return ultimo.toLocaleDateString('pt-BR');
                    })()
                  : '---'}
              </span>
            </div>
          );
        }
        return (
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: '4px',
              fontSize: '11px',
              fontWeight: 900,
              color: '#059669',
              justifyContent: 'center',
            }}
          >
            <CheckCircle2 size={14} />
            <span>Liberado</span>
          </div>
        );
      },
      align: 'center' as const,
    },
    {
      header: 'Data do Manejo',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            gap: '6px',
            color: 'hsl(var(--text-muted))',
            fontWeight: 600,
            fontSize: '12px',
          }}
        >
          <Calendar size={14} />
          <span>{item.data_manejo ? fmtDateBR(item.data_manejo) : 'N/I'}</span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Status & Obs',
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
          {(() => {
            const atrasado =
              item.status === 'PENDENTE' && !!item.data_manejo && item.data_manejo < hojeISO();
            const cls =
              item.status === 'REALIZADO'
                ? 'success'
                : item.status === 'CANCELADO'
                  ? 'neutral'
                  : atrasado
                    ? 'danger'
                    : 'pending';
            return (
              <span
                className={`status-pill ${cls}`}
                style={
                  item.status === 'CANCELADO'
                    ? { background: '#e2e8f0', color: '#64748b' }
                    : atrasado
                      ? { background: '#fee2e2', color: '#dc2626' }
                      : undefined
                }
              >
                {atrasado ? 'Atrasado' : item.status}
              </span>
            );
          })()}
          {item.observacao && (
            <span
              style={{ fontSize: '9px', color: '#94a3b8', fontWeight: 600, maxWidth: '100px' }}
              className="truncate"
              title={item.observacao}
            >
              {item.observacao}
            </span>
          )}
        </div>
      ),
      align: 'center' as const,
    },
  ];

  const saveHealthMutation = useMutation({
    mutationFn: async (payload: any) => {
      if (selectedEvent) {
        const updatePayload = Array.isArray(payload) ? { ...payload[0] } : { ...payload };
        // produto e produto_id vão JUNTOS: antes o id era apagado e a linha mostrava o produto novo
        // com a baixa de estoque e a carência do antigo. O servidor também confere (trigger).
        const produtoMudou =
          String(updatePayload.produto || '').trim() !== String(selectedEvent.produto || '').trim();
        if (
          produtoMudou &&
          String(updatePayload.produto || '').trim() &&
          !updatePayload.produto_id
        ) {
          throw new Error('Selecione o produto na lista do estoque.');
        }
        if (!updatePayload.produto_id) {
          // manejo antigo sem produto do estoque: não mexe no vínculo.
          delete updatePayload.produto_id;
        }
        // O formulário de edição não tem campo de custo: sem isto o UPDATE gravava
        // custo = 0 por cima do custo do registro a cada edição.
        delete updatePayload.custo;
        // Não é coluna do manejo: vai para a confirmação, que agenda o reforço na mesma gravação.
        const reforcoDias = Number(updatePayload.reforco_dias) || 0;
        delete updatePayload.reforco_dias;
        // A origem (calendário, protocolo reprodutivo...) é de quem criou o manejo: editar não a troca por "MANUAL".
        delete updatePayload.origem;
        // Trocou a seleção guardada por um animal ou por um lote: vale o alvo novo.
        if (
          selectedEvent.alvo_tipo === 'SELECAO' &&
          (updatePayload.animal_id || updatePayload.lote_id)
        ) {
          Object.assign(updatePayload, { alvo_tipo: null, alvo_qtd: null, alvo_animais: null });
        }

        // Fechar um manejo agendado (PENDENTE -> REALIZADO) precisa da baixa de
        // estoque/custeio por animal que o registro novo já tinha via
        // register_health_event. A RPC rpc_confirm_health_event SÓ aceita registro
        // ainda PENDENTE e é ela quem grava REALIZADO — então o UPDATE dos demais
        // campos vai ANTES e SEM o status (antes o status era gravado primeiro e a
        // RPC sempre falhava, deixando o manejo REALIZADO sem baixa nem custo).
        const isConfirming =
          selectedEvent.status === 'PENDENTE' && updatePayload.status === 'REALIZADO';
        if (isConfirming) {
          delete updatePayload.status;
          const dia = String(updatePayload.data_manejo || selectedEvent.data_manejo || '');
          if (dia && dia > toLocalISODate(new Date())) {
            throw new Error(
              'Data futura não permitida para um manejo REALIZADO. Ajuste a data do manejo.'
            );
          }
        }

        const { error } = await supabase
          .from('sanidade')
          .update(updatePayload)
          .eq('id', selectedEvent.id)
          .eq('tenant_id', activeTenantId);
        if (error) {
          throw error;
        }

        // VIVO-04: o servidor move a data de aplicação e o reforço PENDENTE junto com a data do
        // manejo; reforço que já foi realizado não é mexido — avisa para o usuário conferir.
        const dataMudou =
          !!updatePayload.data_manejo && updatePayload.data_manejo !== selectedEvent.data_manejo;
        if (dataMudou && selectedEvent.tipo === 'vacina') {
          const { data: reforcos } = await supabase
            .from('sanidade')
            .select('id')
            .eq('tenant_id', activeTenantId)
            .eq('status', 'REALIZADO')
            .is('deleted_at', null)
            .like(
              'observacao',
              `Reforço agendado (D+%) do manejo de ${fmtDia(selectedEvent.data_manejo)}`
            )
            .limit(1);
          if ((reforcos?.length ?? 0) > 0) {
            toast(
              'O reforço deste manejo já foi realizado e não foi alterado. Confira a data dele na lista.',
              { icon: 'ℹ️', duration: 7000 }
            );
          }
        }

        if (isConfirming) {
          const { error: confirmError } = await supabase.rpc('rpc_confirm_health_event', {
            p_id: selectedEvent.id,
            p_tenant_id: activeTenantId,
            // SAN-14: no modo "todas as fazendas" vale a fazenda do próprio registro.
            p_fazenda_id: (selectedEvent.fazenda_id as string | null) || activeFarmId,
            ...(reforcoDias > 0 ? { p_reforco_dias: reforcoDias } : {}),
          });
          if (confirmError) {
            console.error(
              'Erro ao confirmar manejo sanitário (baixa de estoque/custeio):',
              confirmError
            );
            throw confirmError;
          }
        }
      } else {
        const insertions = Array.isArray(payload)
          ? payload.map((item) => ({ ...item, ...insertPayload }))
          : [{ ...payload, ...insertPayload }];

        // O produto_id TEM que ir para a RPC: ela baixa o estoque pelo id. Sem ele, a RPC
        // procurava o produto só pelo nome (ignorando excluídos) e, se não achasse, gravava
        // o manejo sem produto e sem baixa de estoque.
        const recordsToInsert = insertions;

        const { error } = await supabase.rpc('register_health_event', {
          p_payload: recordsToInsert,
          p_tenant_id: activeTenantId,
          p_fazenda_id: activeFarmId,
        });

        if (error) {
          console.error('Erro ao registrar evento de sanidade via RPC:', error);
          throw error;
        }
      }
    },
    onSuccess: () => {
      esquecer('quarentena'); // manejo de quarentena encerrado libera o animal
      queryClient.invalidateQueries({ queryKey: ['report'] });
      // Invalida o dossie de TODOS os animais afetados (por animal_id ou lote)
      queryClient.invalidateQueries({ queryKey: ['animal_costs'] });
      queryClient.invalidateQueries({ queryKey: ['animal_weights'] });
      setIsModalOpen(false);
      toast.success(
        selectedEvent ? 'Registro sanitário atualizado!' : 'Registro sanitário cadastrado!'
      );
    },
    onError: (err: any) => {
      toast.error(`Erro ao salvar registro sanitário: ${traduzErroEstoque(err.message)}`);
    },
  });

  // Reforço vacinal: o formulário promete "uma revacinação será cobrada na agenda",
  // então grava de verdade um manejo PENDENTE em data + reforco_dias para cada
  // produto em registro novo de vacina já REALIZADA. Na confirmação de um agendado quem cria é o
  // servidor (junto com a baixa, sem dobrar se for reenviado): aqui só seguem os dias.
  const comReforco = (data: any, base: any[]): any[] => {
    const dias = parseInt(String(data.reforco_dias));
    if (!criaReforco(data.tipo, data.status, selectedEvent?.status) || !(dias > 0)) {
      return base;
    }
    if (selectedEvent) {
      return base.map((p) => ({ ...p, reforco_dias: dias }));
    }
    const dataReforco = addDaysISO(data.data_manejo, dias);
    if (!dataReforco) {
      return base;
    }
    const reforcos = base.map((p, i) => ({
      ...p,
      // SAN-18: liga o reforço ao manejo de origem (posição no mesmo envio); excluir a dose cancela o reforço pendente.
      reforco_de: i,
      // é outro manejo: com o identificador da dose o servidor o tomaria por repetido e não gravaria
      client_uuid: undefined,
      custo_servico: undefined,
      titulo: `Reforço: ${p.titulo || p.produto || 'Vacina'}`,
      data_manejo: dataReforco,
      status: 'PENDENTE',
      data_revisao: null,
      observacao: `Reforço agendado (D+${dias}) do manejo de ${fmtDia(data.data_manejo)}`,
    }));
    return [...base, ...reforcos];
  };

  // Vínculos opcionais do manejo: item do calendário (SAN-06) e caso clínico (SAN-08).
  const extrasDoManejo = (data: any) => ({
    origem: data.calendario_item_id ? 'CALENDARIO' : 'MANUAL',
    calendario_item_id: data.calendario_item_id || undefined,
    caso_id: data.caso_id || undefined,
    // SAN-25: custo de serviço (honorário, exame) sem insumo; só segue quando informado.
    custo_servico:
      parseFloat(String(data.custo_servico || 0)) > 0
        ? parseFloat(String(data.custo_servico))
        : undefined,
    prestador_id: data.prestador_id || undefined,
    caso_novo: data.caso_novo_doenca_id
      ? {
          doenca_id: data.caso_novo_doenca_id,
          gravidade: Number(data.caso_novo_gravidade) || 1,
          descricao: data.caso_novo_descricao || undefined,
        }
      : undefined,
  });

  // C-06: o manejo novo recebe um client_uuid para a conta do serviço achar o registro gravado.
  const marcarServico = (data: any, item: any): string | null => {
    if (selectedEvent || !data.vencimento_servico || !item.custo_servico) {
      return null;
    }
    item.client_uuid = item.client_uuid || crypto.randomUUID();
    return item.client_uuid;
  };

  const lancarContaDoServico = async (data: any, clientUuid: string | null) => {
    if (!clientUuid) {
      return;
    }
    const { data: manejo } = await supabase
      .from('sanidade')
      .select('id')
      .eq('tenant_id', activeTenantId)
      .eq('client_uuid', clientUuid)
      .maybeSingle();
    const { error } = manejo
      ? await (supabase as any).rpc('sanidade_gerar_conta_pagar', {
          p_sanidade_id: (manejo as any).id,
          p_vencimento: data.vencimento_servico,
        })
      : { error: { message: 'manejo não localizado' } };
    if (error) {
      toast.error(`Manejo salvo, mas a conta a pagar do serviço não foi gerada: ${error.message}`, {
        duration: 8000,
      });
    } else {
      toast.success('Conta a pagar do serviço lançada no financeiro.');
    }
  };

  const handleSubmit = async (data: any) => {
    // Protege contra envio duplo (duplo clique/Enter): o formulário não espera o
    // `mutate`, então sem isso o mesmo manejo podia ser gravado (e baixado) duas vezes.
    if (saveHealthMutation.isPending) {
      return;
    }

    if (Array.isArray(data.produtos) && data.produtos.length > 0) {
      // Alvo (animal único ou lote): a dose do carrinho é POR ANIMAL e o servidor baixa
      // dose × nº de animais; o custo gravado em sanidade.custo é o TOTAL estimado.
      const alvo = {
        count: Math.max(1, Number(data.alvo_animais) || 1),
        totalWeightKg: Number(data.alvo_peso_kg) || 0,
      };
      const payload = data.produtos.map((p: any, indice: number) => {
        const custoTotal =
          Number(p.custo_total || 0) > 0
            ? Number(p.custo_total)
            : calcConsumoTotal(
                {
                  quantidade: Number(p.quantidade || 1),
                  custo_medio: Number(p.custo_medio || 0),
                  dose_modo: p.dose_modo,
                },
                alvo
              ).custoTotal;
        return {
          tipo: data.tipo,
          titulo: data.titulo,
          animal_id: data.animal_id || null,
          lote_id: data.lote_id || null,
          data_manejo: data.data_manejo,
          produto: p.produto || p.nome,
          produto_id: p.produto_id || null,
          // Depósito escolhido no carrinho: o servidor baixa deste depósito (valida tenant/fazenda).
          deposito_id: p.deposito_id || null,
          // EST-29: reserva de estoque que a saída consome.
          reserva_id: p.reserva_id || null,
          // Dose com a unidade do estoque ("2 ml"): o servidor converte p/ a unidade
          // do cadastro do produto e valida (ver fn_dose_para_estoque).
          // Modo "por 100 kg PV" vira "2 ml/100kg": o servidor multiplica pelo peso de
          // cada animal (fn_dose_para_estoque).
          dose:
            p.dose ||
            (p.quantidade
              ? p.dose_modo === 'PV100'
                ? `${p.quantidade} ${p.unidade || ''}/100kg`.replace('  ', ' ')
                : `${p.quantidade}${p.unidade ? ` ${p.unidade}` : ''}`
              : ''),
          via_aplicacao: p.via_aplicacao || null,
          local_aplicacao: p.local_aplicacao || null,
          carencia_abate_dias: parseInt(p.carencia_abate_dias) || 0,
          carencia_leite_dias: parseInt(p.carencia_leite_dias) || 0,
          temperatura_aplicacao: parseFloat(data.temperatura_aplicacao) || null,
          aplicador: data.aplicador || null,
          data_revisao: data.data_revisao || null,
          receituario: data.receituario || null,
          // Lote da própria linha do insumo (coluna "Lote Fab." da tabela); sem ele, vale o lote padrão do passo 3.
          lote_produto: String(p.lote || '').trim() || data.lote_produto?.trim() || undefined,
          validade_produto: p.data_validade || data.validade_produto || undefined,
          ...extrasDoManejo(data),
          // o serviço é um só por manejo: copiar em cada insumo contava o honorário N vezes
          ...(indice > 0 ? { custo_servico: undefined } : {}),
          veterinario: data.veterinario || null,
          custo: custoTotal,
          // Cirurgia: o insumo vira a linha do manejo; a descrição do procedimento
          // (campo "produto" do formulário) não pode se perder.
          observacao:
            ehProcedimento(data.tipo) && data.produto
              ? `Procedimento: ${data.produto}${data.observacao ? ` — ${data.observacao}` : ''}`
              : data.observacao,
          status: data.status,
        };
      });
      const vinculo = marcarServico(data, payload[0]);
      await saveHealthMutation.mutateAsync(comReforco(data, payload));
      await lancarContaDoServico(data, vinculo);
    } else {
      const payload = {
        tipo: data.tipo,
        titulo: data.titulo,
        animal_id: data.animal_id || null,
        lote_id: data.lote_id || null,
        data_manejo: data.data_manejo,
        produto: data.produto,
        produto_id: data.produto_id || null,
        dose: data.dose,
        via_aplicacao: data.via_aplicacao,
        local_aplicacao: data.local_aplicacao,
        carencia_abate_dias: parseInt(data.carencia_abate_dias) || 0,
        carencia_leite_dias: parseInt(data.carencia_leite_dias) || 0,
        temperatura_aplicacao: parseFloat(data.temperatura_aplicacao) || null,
        aplicador: data.aplicador || null,
        data_revisao: data.data_revisao || null,
        receituario: data.receituario || null,
        lote_produto: data.lote_produto?.trim() || undefined,
        validade_produto: data.validade_produto || undefined,
        ...extrasDoManejo(data),
        veterinario: data.veterinario || null,
        custo: parseFloat(String(data.custo || 0)) || 0,
        observacao: data.observacao,
        status: data.status,
      };
      const vinculo = marcarServico(data, payload);
      await saveHealthMutation.mutateAsync(comReforco(data, [payload]));
      await lancarContaDoServico(data, vinculo);
    }
  };

  const handleExport = async (format: 'csv' | 'excel' | 'pdf') => {
    // Exporta TODOS os registros do filtro atual (não só a página de 12).
    let linhas: HealthRecord[] = events;
    if (activeTenantId) {
      try {
        // Em blocos de 500: o PostgREST limita a resposta (db-max-rows) e um pedido único
        // de 5000 linhas podia vir truncado sem aviso.
        const BLOCO = 500;
        const LIMITE = 20000;
        const acumulado: HealthRecord[] = [];
        let total = Infinity;
        for (let pagina = 1; acumulado.length < Math.min(total, LIMITE); pagina++) {
          // eslint-disable-next-line no-await-in-loop
          const bloco = await fetchReportDataById(
            'sanidade-animal',
            activeTenantId,
            activeFarmId || undefined,
            pagina,
            BLOCO,
            { ...serverFilters, especieId: especieId ?? undefined }
          );
          const dados = (bloco.data || []) as unknown as HealthRecord[];
          total = Number(bloco.totalCount ?? dados.length);
          acumulado.push(...dados);
          if (dados.length < BLOCO) {
            break;
          }
        }
        linhas = acumulado;
        if (total > LIMITE) {
          toast.error(`Exportação limitada a ${LIMITE} linhas de ${total}. Refine os filtros.`);
        }
      } catch (err) {
        console.error('Erro ao buscar todos os registros para exportação:', err);
      }
    }
    const exportData = linhas.map((item) => {
      const dias = carenciaAbateEfetiva(item);
      const lib = calcLiberacaoCarencia(item.data_manejo, dias);
      return {
        Data: item.data_manejo ? fmtDateBR(item.data_manejo) : 'N/A',
        Alvo: item.targetName || '',
        Titulo: item.titulo,
        Produto: item.produto,
        Dosagem: item.dose,
        Status: item.status,
        Tipo: item.tipo || '',
        Via: (item.via_aplicacao as string) || '',
        'Lote do frasco': (item.lote_produto as string) || '',
        Validade: item.validade_produto ? fmtDateBR(item.validade_produto as string) : '',
        Veterinário: (item.veterinario as string) || '',
        Custo: Number(item.custo ?? 0),
        'Carência abate': dias > 0 ? quantos(dias, 'dia', 'dias') : 'Isento',
        'Liberado a partir de': lib ? lib.dataLiberacao.toLocaleDateString('pt-BR') : '—',
      };
    });

    if (format === 'csv') {
      exportToCSV(exportData, 'log_saude');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'log_saude');
    } else if (format === 'pdf') {
      exportToPDF(exportData, 'log_saude', 'Relatório de Manejo Sanitário');
    }
  };

  const abas = (
    <div className="tauze-tab-group">
      <button
        className={`tauze-tab-item ${activeTab === 'MANEJOS' ? 'active' : ''}`}
        onClick={() => setActiveTab('MANEJOS')}
      >
        Manejos Sanitários
      </button>
      <button
        className={`tauze-tab-item ${activeTab === 'PROTOCOLOS' ? 'active' : ''}`}
        onClick={() => setActiveTab('PROTOCOLOS')}
      >
        De protocolos
      </button>
      {comVermes && (
        <button
          className={`tauze-tab-item ${naAbaVermes ? 'active' : ''}`}
          onClick={() => setActiveTab('VERMES')}
        >
          Vermes e anemia
        </button>
      )}
    </div>
  );

  return (
    <div className="health-mgmt-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: area.nome, href: area.inicio },
              { label: area.haras ? 'Saúde' : 'Sanidade' },
            ]}
          />
          <h1 className="page-title">{area.haras ? 'Saúde' : 'Sanidade'}</h1>
          <p className="page-subtitle">
            Rastreabilidade de vacinas, tratamentos e controle de carência medicamentosa em tempo
            real.
          </p>
        </div>
        <div className="page-actions">
          <button className="glass-btn secondary" onClick={() => setIsCalendarioOpen(true)}>
            <CalendarCheck size={18} />
            Calendário
          </button>
          <button className="glass-btn secondary" onClick={() => setIsCasosOpen(true)}>
            <Stethoscope size={18} />
            Casos clínicos
          </button>
          <button className="glass-btn secondary" onClick={() => setIsReservasOpen(true)}>
            <ClipboardList size={18} />
            Reservas e receitas
          </button>
          {can('bovinocultura_sanidade', 'write') && (
            <button
              className="glass-btn secondary"
              disabled={!canCreate}
              title={canCreate ? undefined : 'Selecione uma fazenda para lançar'}
              onClick={() => setIsProtocolsModalOpen(true)}
            >
              <ShieldCheck size={18} />
              Protocolos
            </button>
          )}
          {can('bovinocultura_sanidade', 'write') && (
            <button
              className="secondary-btn"
              disabled={!canCreate}
              title={
                canCreate
                  ? 'Leia os brincos em sequência no curral'
                  : 'Selecione uma fazenda para lançar'
              }
              onClick={() => setIsCurralOpen(true)}
            >
              <ScanLine size={18} />
              Sessão de curral
            </button>
          )}
          {can('bovinocultura_sanidade', 'write') && (
            <button
              className="primary-btn"
              disabled={!canCreate}
              title={canCreate ? undefined : 'Selecione uma fazenda para lançar'}
              onClick={naAbaVermes ? () => setAvaliandoVermes(true) : handleOpenCreate}
            >
              <Plus size={18} />
              {naAbaVermes ? 'Avaliar lote' : 'Novo registro'}
            </button>
          )}
        </div>
      </header>
      <SeletorDeCriacao />

      <DicaDePrimeiraVisita tela="sanidade">
        Ao lançar um remédio, a carência vem do cadastro do insumo e o animal fica bloqueado para
        abate até a data certa.
      </DicaDePrimeiraVisita>

      {naAbaVermes ? (
        <VermesPainel
          tenantId={activeTenantId || ''}
          fazendaId={activeFarmId || null}
          especieId={especieId as string}
          insertPayload={insertPayload}
          podeEscrever={can('bovinocultura_sanidade', 'write')}
          abas={abas}
          avaliando={avaliandoVermes}
          onAvaliar={setAvaliandoVermes}
        />
      ) : (
        <>
          <div className="next-gen-kpi-grid">
            {loading
              ? Array(4)
                  .fill(0)
                  .map((_, i) => <KPISkeleton key={i} />)
              : stats?.map((stat: any, idx: number) => <TauzeStatCard key={idx} {...stat} />)}
          </div>

          <SanidadePainelResumo fazendaId={activeFarmId || null} especieId={especieId} />

          <div className="tauze-controls-row">
            {abas}

            <div className="tauze-search-wrapper">
              <Search size={18} className="s-icon" />
              <input
                type="text"
                className="tauze-search-input"
                placeholder="Filtrar por protocolo ou fármaco..."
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
                    const menu = document.getElementById('export-menu-health');
                    if (menu) {
                      menu.classList.toggle('active');
                    }
                  }}
                >
                  <FileText size={20} />
                </button>
                <div id="export-menu-health" className="export-menu">
                  <button
                    onClick={() => {
                      handleExport('csv');
                      document.getElementById('export-menu-health')?.classList.remove('active');
                    }}
                  >
                    Excel (.CSV)
                  </button>
                  <button
                    onClick={() => {
                      handleExport('excel');
                      document.getElementById('export-menu-health')?.classList.remove('active');
                    }}
                  >
                    Excel (.xlsx)
                  </button>
                  <button
                    onClick={() => {
                      handleExport('pdf');
                      document.getElementById('export-menu-health')?.classList.remove('active');
                    }}
                  >
                    PDF
                  </button>
                </div>
              </div>
            </div>
          </div>

          <HealthFilterModal
            isOpen={showAdvancedFilters}
            onClose={() => setShowAdvancedFilters(false)}
            filters={filterValues}
            setFilters={setFilterValues}
          />

          <div className="management-content">
            <ModernTable
              mobileCards
              emptyState={
                error ? (
                  <FalhaAoCarregar oQue="os manejos sanitários" aoTentar={refresh} />
                ) : (
                  <EmptyState
                    title="Nenhum registro sanitário"
                    description="Nenhum manejo ou protocolo foi lançado para esta unidade. Inicie o controle sanitário registrando a primeira vacinação ou tratamento."
                    actionLabel="Novo Registro"
                    onAction={can('bovinocultura_sanidade', 'write') ? handleOpenCreate : undefined}
                    icon={HeartPulse}
                  />
                )
              }
              data={events}
              columns={tableColumns}
              loading={loading}
              hideHeader={true}
              totalCount={totalCount}
              currentPage={page}
              onPageChange={setPage}
              itemsPerPage={pageSize}
              searchPlaceholder="Filtrar por protocolo ou fármaco..."
              actions={(item) => (
                <div className="modern-actions">
                  <button
                    className="action-dot info"
                    onClick={() => handleViewDetails(item)}
                    title="Detalhes"
                  >
                    <History size={18} />
                  </button>
                  {idProtocoloReprodutivo(item) !== null && (
                    <button
                      className="action-dot info"
                      onClick={() => {
                        const id = idProtocoloReprodutivo(item);
                        navigate(
                          id
                            ? `/rebanho/reproducao/protocolos/${id}`
                            : '/rebanho/reproducao?tab=PROTOCOLOS'
                        );
                      }}
                      title="Abrir protocolo (a baixa é feita pela etapa do protocolo)"
                    >
                      <ShieldCheck size={18} />
                    </button>
                  )}
                  {idProtocoloReprodutivo(item) === null &&
                    can('bovinocultura_sanidade', 'write') && (
                      <button
                        className="action-dot edit"
                        onClick={() => handleOpenEdit(item)}
                        title="Editar"
                      >
                        <Edit3 size={18} />
                      </button>
                    )}
                  {can('bovinocultura_sanidade', 'delete') && (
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
        </>
      )}

      <HealthForm
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        actionId={formActionId}
        onSubmit={handleSubmit}
        initialData={selectedEvent}
        loading={saveHealthMutation.isPending || applyProtocolMutation.isPending}
      />

      <HistoryModal
        isOpen={isHistoryModalOpen}
        onClose={() => setIsHistoryModalOpen(false)}
        title="Dossiê Sanitário"
        subtitle="Rastreabilidade completa do manejo e fármacos aplicados"
        items={historyItems}
        loading={false}
      />

      <CasosClinicosModal isOpen={isCasosOpen} onClose={() => setIsCasosOpen(false)} />
      <ReservasReceitasModal isOpen={isReservasOpen} onClose={() => setIsReservasOpen(false)} />

      <CalendarioSanitarioModal
        isOpen={isCalendarioOpen}
        onClose={() => setIsCalendarioOpen(false)}
      />

      {isCurralOpen && activeTenantId && (
        <CurralSessaoModal
          isOpen={isCurralOpen}
          onClose={() => setIsCurralOpen(false)}
          activeTenantId={activeTenantId}
          activeFarmId={activeFarmId || null}
          onSuccess={() => refresh()}
        />
      )}
      <HealthProtocolsModal
        isOpen={isProtocolsModalOpen}
        onClose={() => setIsProtocolsModalOpen(false)}
        onApply={async (data) => {
          const { protocol, targetType, targetId, startDate, veterinario, aplicador, depositoId } =
            data;
          const hojeISO = toLocalISODate(new Date());
          const insertions = protocol.steps.map((step: any) => {
            // Calendário local (toISOString() converteria p/ UTC e podia mudar o dia).
            const dataManejo = addDaysISO(startDate, Number(step.day) || 0) as string;

            return {
              ...insertPayload,
              titulo: `Protocolo: ${protocol.name}`,
              // A natureza do manejo (vacina, vermífugo...) é preservada; a origem vai em coluna própria.
              tipo: step.tipo || tipoPadraoDaCategoria(protocol.category),
              origem: 'PROTOCOLO_SANITARIO',
              protocolo_sanitario_id: protocol.id || undefined,
              data_manejo: dataManejo,
              produto: step.product,
              produto_id: step.produto_id || null,
              dose: step.dose,
              via_aplicacao: step.via || null,
              // Etapa sem produto do estoque: só passa com "sem baixa" e a carência de abate informada.
              sem_baixa: step.produto_id ? undefined : !!step.sem_baixa,
              carencia_abate_dias: step.produto_id
                ? undefined
                : Number(step.carencia_abate_dias) || 0,
              veterinario: veterinario || null,
              aplicador: aplicador || null,
              deposito_id: step.produto_id ? depositoId || null : null,
              lote_produto: step.lote_produto || undefined,
              validade_produto: step.validade_produto || undefined,
              // Etapa só nasce REALIZADA se a data já chegou (o banco recusa REALIZADO futuro).
              status: dataManejo <= hojeISO && step.day === 0 ? 'REALIZADO' : 'PENDENTE',
              animal_id: targetType === 'ANIMAL' ? targetId : null,
              lote_id: targetType === 'LOTE' ? targetId : null,
              observacao: `Etapa D${step.day} do protocolo ${protocol.name}`,
            };
          });

          applyProtocolMutation.mutate(insertions);
        }}
      />
    </div>
  );
};
