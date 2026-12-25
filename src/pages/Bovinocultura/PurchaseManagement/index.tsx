import { historicoNoFimDoMes, historicoPorMes, somar } from '../../../utils/historicoMensal';
import { decimal, quantia } from '../../../utils/format';
import { concordar, quantos } from '../../../lib/concordar';
import React, { useState, useMemo, useEffect } from 'react';
import { usePersistentState } from '../../../hooks/usePersistentState';
import { useTenantFarm } from '../../../contexts/TenantContext';
import { usePermissions } from '../../../hooks/usePermissions';
import { Breadcrumb } from '../../../components/Navigation/Breadcrumb';
import {
  Truck,
  Plus,
  FileText,
  Search,
  Filter,
  XCircle,
  Edit3,
  Trash2,
  MapPin,
  TrendingDown,
  CheckCircle,
  Clock,
  ShoppingCart,
  Eye,
  Tag,
} from 'lucide-react';
import { ModernTable } from '../../../components/DataTable/ModernTable';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import { TauzeStatCard } from '../../../components/Cards/TauzeStatCard';
import { KPISkeleton } from '../../../components/Feedback/Skeleton';
import { PurchaseForm } from './components/PurchaseForm';
import { ChegadaModal, type DadosChegadaCompra } from './components/ChegadaModal';
import { IdentificarAnimaisModal } from './components/IdentificarAnimaisModal';
import { CompraDetalheModal } from './components/CompraDetalheModal';
import { PurchaseFilterModal } from './components/PurchaseFilterModal';
import { exportToCSV, exportToExcel, exportToPDF } from '../../../utils/export';
import toast from 'react-hot-toast';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import {
  custoTotalAquisicao,
  todayISO,
  KG_POR_ARROBA_VIVA,
  quarentenaAte,
} from './utils/purchaseRules';
import { liberarQuarentenaVencida } from './utils/quarentena';
import { useConfirm } from '../../../contexts/ConfirmContext';

/** Título da compra com adiantamento compensado: diz o que fazer em vez do texto técnico do banco. */
const mensagemErroCompraAdiantamento = (err: any): string =>
  String(err?.message || '').includes('TITULO_COM_ADIANTAMENTO')
    ? 'Há adiantamento compensado nas parcelas desta compra. Estorne a compensação em Financeiro > Adiantamentos antes de excluir ou cancelar.'
    : String(err?.message || err);

type TabKey = 'TODOS' | 'PENDENTE' | 'EM_TRANSITO' | 'CONCLUIDO' | 'CANCELADO';

const STATUS_LABEL: Record<string, string> = {
  PENDENTE: 'Pendente',
  EM_TRANSITO: 'Em Trânsito',
  CONCLUIDO: 'Concluído',
  CANCELADO: 'Cancelado',
};

export const PurchaseManagement: React.FC = () => {
  const { can } = usePermissions();
  const { activeTenantId, activeFarmId, isGlobalMode } = useTenantFarm();
  // CPA-06: com uma fazenda selecionada, só as compras dela (destino; sem destino, a fazenda de registro).
  const farmScope = !isGlobalMode && activeFarmId ? activeFarmId : null;
  const queryClient = useQueryClient();
  const { confirm } = useConfirm();
  const [chegadaItem, setChegadaItem] = useState<any>(null);
  const [identificarItem, setIdentificarItem] = useState<any>(null);
  const [detalheItem, setDetalheItem] = useState<any>(null);

  const [searchTerm, setSearchTerm] = useState('');
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [selectedLote, setSelectedLote] = useState<any>(null);
  const [page, setPage] = useState(1);
  const pageSize = 12;

  const [activeTab, setActiveTab] = usePersistentState<TabKey>(
    'PurchaseManagement_activeTab',
    'TODOS'
  );
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'Purchase_showFilters',
    false
  );
  const [filterValues, setFilterValues] = usePersistentState('Purchase_filterValues', {
    fornecedor: 'all',
    dateStart: '',
    dateEnd: '',
  });

  // Volta para a página 1 quando aba/busca/filtros mudam (ajuste durante a renderização, sem efeito)
  const pageResetKey = `${activeTab}|${searchTerm}|${JSON.stringify(filterValues)}`;
  const [lastPageResetKey, setLastPageResetKey] = useState(pageResetKey);
  if (lastPageResetKey !== pageResetKey) {
    setLastPageResetKey(pageResetKey);
    setPage(1);
  }

  const {
    data: lotes = [],
    isLoading: loading,
    isError,
    error: loadError,
    refetch,
  } = useQuery({
    queryKey: ['lotes_compra', activeTenantId, farmScope],
    queryFn: async () => {
      let consulta = supabase
        .from('lotes_compra')
        .select(
          `
          *,
          parceiro:fornecedor_id (nome, fantasia),
          fazenda_destino:fazenda_destino_id (nome)
        `
        )
        .eq('tenant_id', activeTenantId);
      if (farmScope) {
        consulta = consulta.or(
          `fazenda_destino_id.eq.${farmScope},and(fazenda_destino_id.is.null,fazenda_id.eq.${farmScope})`
        );
      }
      const { data, error } = await consulta.order('data_compra', { ascending: false });

      if (error) {
        throw error;
      }
      return data || [];
    },
    enabled: !!activeTenantId,
  });

  // Ao abrir a tela: animais de compras com quarentena vencida voltam a ATIVO.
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
    });
    return () => {
      cancelado = true;
    };
  }, [activeTenantId, queryClient]);

  const filteredLotes = useMemo(() => {
    return lotes.filter((lote: any) => {
      const fornecedorNome = Array.isArray(lote.parceiro)
        ? lote.parceiro[0]?.nome
        : lote.parceiro?.nome;

      const searchStr =
        `${lote.nota_fiscal || ''} ${fornecedorNome || ''} ${(lote.id || '').slice(0, 8)}`.toLowerCase();
      const matchesSearch = !searchTerm || searchStr.includes(searchTerm.toLowerCase());
      const matchesTab = activeTab === 'TODOS' || lote.status === activeTab;
      const matchesFornecedor =
        filterValues.fornecedor === 'all' || fornecedorNome === filterValues.fornecedor;
      const matchesDateStart =
        !filterValues.dateStart || (lote.data_compra && lote.data_compra >= filterValues.dateStart);
      const matchesDateEnd =
        !filterValues.dateEnd || (lote.data_compra && lote.data_compra <= filterValues.dateEnd);

      const statusesSel: string[] = (filterValues as any).statuses || [];
      const matchesStatuses = statusesSel.length === 0 || statusesSel.includes(lote.status);

      return (
        matchesSearch &&
        matchesTab &&
        matchesStatuses &&
        matchesFornecedor &&
        matchesDateStart &&
        matchesDateEnd
      );
    });
  }, [lotes, searchTerm, activeTab, filterValues]);

  const paginatedLotes = useMemo(() => {
    const startIndex = (page - 1) * pageSize;
    return filteredLotes.slice(startIndex, startIndex + pageSize);
  }, [filteredLotes, page, pageSize]);

  const uniqueFornecedores = useMemo(() => {
    const nomes = lotes.map((l: any) => {
      const p = Array.isArray(l.parceiro) ? l.parceiro[0] : l.parceiro;
      return p?.nome || '';
    });
    return Array.from(new Set(nomes)).filter(Boolean) as string[];
  }, [lotes]);

  const isAdvancedFilterActive = useMemo(() => {
    return (
      filterValues.fornecedor !== 'all' ||
      !!filterValues.dateStart ||
      !!filterValues.dateEnd ||
      !!(filterValues as any).statuses?.length
    );
  }, [filterValues]);

  const stats = useMemo(() => {
    const validos = lotes.filter((l: any) => l.status !== 'CANCELADO');
    const totalCabecas = validos.reduce(
      (acc: number, curr: any) => acc + (curr.quantidade_cabecas || 0),
      0
    );
    const investimentoTotal = validos.reduce(
      (acc: number, curr: any) => acc + custoTotalAquisicao(curr),
      0
    );
    const emTransito = lotes.filter((l: any) => l.status === 'EM_TRANSITO').length;
    const concluidos = lotes.filter((l: any) => l.status === 'CONCLUIDO').length;
    const custoMedioCabeca = totalCabecas > 0 ? investimentoTotal / totalCabecas : 0;
    const cabecas = (l: any) => l.quantidade_cabecas;
    const porMes = (calcular: (doMes: any[]) => number | null) =>
      historicoPorMes(validos, (l: any) => l.data_compra, calcular);

    return [
      {
        label: 'Total Comprado',
        value: totalCabecas > 0 ? totalCabecas.toLocaleString('pt-BR') : '0',
        icon: Truck,
        color: '#3b82f6',
        subtitle: 'Cabeças (exclui cancelados)',
        change: validos.length > 0 ? quantos(validos.length, 'lote', 'lotes') : 'Sem compras',
        trend: 'neutral' as const,
        sparkline: porMes((doMes) => somar(doMes, cabecas)),
        periodLabel: 'Mês a mês',
      },
      {
        label: 'Investimento Total',
        value:
          investimentoTotal >= 1_000_000
            ? `R$ ${decimal(investimentoTotal / 1_000_000, 2)}M`
            : `R$ ${investimentoTotal.toLocaleString('pt-BR', { minimumFractionDigits: 2 })}`,
        icon: FileText,
        color: '#10b981',
        subtitle: 'Custo real: lote − desconto + frete FOB + comissão',
        change: concluidos > 0 ? `${concluidos} concluídos` : 'Nenhum concluído',
        trend: 'neutral' as const,
        periodLabel: 'Mês a mês',
        sparkline: porMes((doMes) => somar(doMes, custoTotalAquisicao)),
      },
      {
        label: 'Lotes em Trânsito',
        value: String(emTransito),
        icon: MapPin,
        color: '#f59e0b',
        subtitle: 'Aguardando chegada',
        change: emTransito > 0 ? 'Em deslocamento' : 'Nenhum em trânsito',
        trend: 'neutral' as const,
        periodLabel: 'Mês a mês',
        sparkline: historicoNoFimDoMes(
          validos,
          (l: any) => l.data_compra,
          (l: any) => (l.status === 'EM_TRANSITO' ? null : l.data_chegada || l.data_compra),
          (lista) => lista.length
        ),
      },
      {
        label: 'Custo Médio / Cabeça',
        value:
          custoMedioCabeca > 0
            ? `R$ ${custoMedioCabeca.toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`
            : 'R$ 0,00',
        icon: TrendingDown,
        color: '#8b5cf6',
        subtitle: 'Custo real ÷ cabeças compradas',
        change: totalCabecas > 0 ? quantos(totalCabecas, 'cabeça', 'cabeças') : 'Sem dados',
        trend: undefined,
        periodLabel: 'Mês a mês',
        sparkline: porMes((doMes) => {
          const total = somar(doMes, cabecas);
          return total > 0 ? somar(doMes, custoTotalAquisicao) / total : null;
        }),
      },
    ];
  }, [lotes]);

  const tableColumns = useMemo(
    () => [
      {
        header: 'Lote / NF-e',
        accessor: (item: any) => (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '3px' }}>
            <span
              className="main-text"
              style={{ fontWeight: 800, fontFamily: 'monospace', fontSize: '13px' }}
            >
              #{item.id.slice(0, 8).toUpperCase()}
            </span>
            <span className="sub-meta">
              {item.nota_fiscal ? `NF ${item.nota_fiscal}` : 'Sem NF-e'}
              {item.gta_numero && ` · GTA ${item.gta_numero}`}
            </span>
          </div>
        ),
        align: 'left' as const,
      },
      {
        header: 'Fornecedor / Data',
        accessor: (item: any) => {
          const fornecedor = Array.isArray(item.parceiro) ? item.parceiro[0] : item.parceiro;
          return (
            <div style={{ display: 'flex', flexDirection: 'column', gap: '3px' }}>
              <span className="main-text" style={{ fontWeight: 700 }}>
                {fornecedor?.nome || '---'}
              </span>
              <span className="sub-meta">
                {item.data_compra
                  ? new Date(`${item.data_compra}T00:00:00`).toLocaleDateString('pt-BR')
                  : '—'}
                {item.municipio_origem && ` · ${item.municipio_origem}/${item.uf_origem || ''}`}
              </span>
            </div>
          );
        },
        align: 'left' as const,
      },
      {
        header: 'Cabeças / Peso',
        accessor: (item: any) => {
          const arrobas = item.total_arrobas ? Number(item.total_arrobas).toFixed(0) : null;
          const pesoMed = item.peso_medio_kg ? `${Number(item.peso_medio_kg).toFixed(0)}kg` : null;
          return (
            <div style={{ display: 'flex', flexDirection: 'column', gap: '3px' }}>
              <span className="main-text" style={{ fontWeight: 800 }}>
                {item.quantidade_cabecas || 0} cb
                {pesoMed && (
                  <span
                    style={{
                      fontWeight: 500,
                      fontSize: '11px',
                      marginLeft: '6px',
                      color: 'hsl(var(--text-muted))',
                    }}
                  >
                    ({pesoMed})
                  </span>
                )}
              </span>
              <span className="sub-meta">
                {arrobas ? `${quantia(arrobas)} @` : item.categoria_predominante || '—'}
                {item.quebra_transporte_pct != null &&
                  ` · quebra ${Number(item.quebra_transporte_pct).toLocaleString('pt-BR')}%`}
              </span>
            </div>
          );
        },
        align: 'left' as const,
      },
      {
        header: 'Valor / Custo @',
        accessor: (item: any) => {
          // Custo real por @ viva (inclui desconto, comissão e frete FOB) — mesma conta do formulário.
          const arrobas =
            item.total_arrobas ||
            (item.peso_total_kg ? Number(item.peso_total_kg) / KG_POR_ARROBA_VIVA : 0);
          const custoArroba = arrobas > 0 ? custoTotalAquisicao(item) / Number(arrobas) : null;
          return (
            <div style={{ display: 'flex', flexDirection: 'column', gap: '3px' }}>
              <span className="main-text" style={{ fontWeight: 700 }}>
                {item.valor_total
                  ? `R$ ${Number(item.valor_total).toLocaleString('pt-BR', { minimumFractionDigits: 0, maximumFractionDigits: 0 })}`
                  : '—'}
              </span>
              <span className="sub-meta">
                {custoArroba
                  ? `R$ ${custoArroba.toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}/@ viva`
                  : '—'}
              </span>
            </div>
          );
        },
        align: 'left' as const,
      },
      {
        header: 'Destino',
        accessor: (item: any) => {
          const fazenda = Array.isArray(item.fazenda_destino)
            ? item.fazenda_destino[0]
            : item.fazenda_destino;
          return (
            <div style={{ display: 'flex', flexDirection: 'column', gap: '3px' }}>
              <span className="main-text" style={{ fontWeight: 600, fontSize: '12px' }}>
                {fazenda?.nome || '—'}
              </span>
              {item.exige_quarentena &&
                (() => {
                  const concluida = String(item.status || '').toUpperCase() === 'CONCLUIDO';
                  const ate = concluida
                    ? quarentenaAte(item.data_chegada, item.dias_quarentena)
                    : null;
                  const encerrada = !!ate && ate <= todayISO();
                  return (
                    <span
                      style={{
                        fontSize: '10px',
                        fontWeight: 700,
                        color: encerrada ? '#10b981' : '#f59e0b',
                        background: encerrada
                          ? 'hsl(152 60% 40% / 0.12)'
                          : 'hsl(38 92% 50% / 0.12)',
                        padding: '2px 6px',
                        borderRadius: '4px',
                        display: 'inline-flex',
                        alignItems: 'center',
                        gap: '3px',
                        width: 'fit-content',
                      }}
                    >
                      {ate
                        ? encerrada
                          ? `QUARENTENA ENCERRADA EM ${new Date(`${ate}T00:00:00`).toLocaleDateString('pt-BR', { day: '2-digit', month: '2-digit' })}`
                          : `QUARENTENA ATÉ ${new Date(`${ate}T00:00:00`).toLocaleDateString('pt-BR', { day: '2-digit', month: '2-digit' })}`
                        : `QUARENTENA (${quantos(item.dias_quarentena || 14, 'dia', 'dias')} após a chegada)`}
                    </span>
                  );
                })()}
            </div>
          );
        },
        align: 'left' as const,
      },
      {
        header: 'Status',
        accessor: (item: any) => {
          const s = item.status || 'PENDENTE';
          const cls =
            s === 'CONCLUIDO'
              ? 'success'
              : s === 'EM_TRANSITO'
                ? 'pending'
                : s === 'CANCELADO'
                  ? 'stopped'
                  : 'info';
          return <span className={`status-pill ${cls}`}>{STATUS_LABEL[s] || s}</span>;
        },
        align: 'center' as const,
      },
    ],
    []
  );

  const handleOpenCreate = () => {
    setSelectedLote(null);
    setIsModalOpen(true);
  };
  const handleOpenEdit = (item: any) => {
    setSelectedLote(item);
    setIsModalOpen(true);
  };
  const [busyId, setBusyId] = useState<string | null>(null);
  const invalidate = () =>
    queryClient.invalidateQueries({ queryKey: ['lotes_compra', activeTenantId] });

  // Valida os efeitos da compra (animais ainda no rebanho + parcelas do Contas a Pagar).
  // Bloqueia se algum animal já saiu do rebanho ou se há parcela paga.
  const desfazerEfeitos = async (item: any) => {
    const { data: animais, error: aErr } = await supabase
      .from('animais')
      .select('id, status')
      .eq('tenant_id', activeTenantId)
      .eq('lote_compra_id', item.id)
      .is('deleted_at', null);
    if (aErr) {
      throw aErr;
    }
    const fora = (animais || []).filter(
      (a: any) => !['ATIVO', 'QUARENTENA', 'A_CHEGAR'].includes(String(a.status).toUpperCase())
    );
    if (fora.length > 0) {
      throw new Error(
        concordar(
          `${fora.length} animal(is) desta compra já foram vendidos, abatidos, movimentados ou baixados. Não é possível desfazer a compra.`
        )
      );
    }
    const { data: contas, error: cErr } = await supabase
      .from('contas_pagar')
      .select('id, status')
      .eq('tenant_id', activeTenantId)
      .eq('compra_id', item.id);
    if (cErr) {
      throw cErr;
    }
    if ((contas || []).some((c: any) => String(c.status).toUpperCase() === 'PAGO')) {
      throw new Error(
        'Existem parcelas desta compra já pagas. Estorne o pagamento no Financeiro primeiro.'
      );
    }
    return { animais: animais || [], contas: contas || [] };
  };

  const handleDelete = async (item: any) => {
    if (busyId) {
      return;
    }
    setBusyId(item.id);
    try {
      const ef = await desfazerEfeitos(item);
      const ok = await confirm({
        title: 'Excluir definitivamente esta compra?',
        description: concordar(
          `• ${ef.animais.length} animal(is) serão removidos do rebanho. • ${ef.contas.length} parcela(s) do Contas a Pagar serão apagadas. • A nota de entrada criada por esta compra também será apagada (uma nota já lançada e apenas vinculada é mantida). Esta ação não pode ser desfeita. Para manter o histórico, prefira "Cancelar compra".`
        ),
        confirmText: 'Excluir',
        cancelText: 'Voltar',
        variant: 'danger',
      });
      if (!ok) {
        return;
      }
      // Uma única transação no servidor: contas + animais + lote + nota de entrada.
      const { error } = await supabase.rpc('rpc_excluir_compra_animais', {
        p_tenant_id: activeTenantId,
        p_lote_id: item.id,
      });
      if (error) {
        throw error;
      }
      invalidate();
      toast.success('Compra excluída.');
    } catch (err: any) {
      toast.error(`${mensagemErroCompraAdiantamento(err)}`, { duration: 8000 });
    } finally {
      setBusyId(null);
    }
  };

  const handleStatus = async (item: any, novo: 'EM_TRANSITO' | 'CONCLUIDO' | 'CANCELADO') => {
    if (busyId) {
      return;
    }
    setBusyId(item.id);
    try {
      if (novo === 'CANCELADO') {
        const ef = await desfazerEfeitos(item);
        const ok = await confirm({
          title: 'Cancelar esta compra?',
          description: concordar(
            `• ${ef.animais.length} animal(is) serão removidos do rebanho. • ${ef.contas.length} parcela(s) do Contas a Pagar serão apagadas. • A compra fica no histórico como Cancelada (a nota de entrada que esta compra criou é removida; uma nota já lançada e apenas vinculada é mantida).`
          ),
          confirmText: 'Cancelar compra',
          cancelText: 'Voltar',
          variant: 'danger',
        });
        if (!ok) {
          return;
        }
        // Uma única transação no servidor: remove contas e animais e marca como CANCELADO.
        const { error: cancelErr } = await supabase.rpc('rpc_cancelar_compra_animais', {
          p_tenant_id: activeTenantId,
          p_lote_id: item.id,
        });
        if (cancelErr) {
          throw cancelErr;
        }
      } else if (novo === 'CONCLUIDO') {
        // A chegada é registrada no modal (data + peso opcional): ver confirmarChegada.
        setChegadaItem(item);
        return;
      } else {
        // Um clique no caminhão mudava o status na hora: agora confirma antes.
        const ok = await confirm({
          title: 'Registrar embarque?',
          description: `A compra #${String(item.id).slice(0, 8).toUpperCase()} (${item.quantidade_cabecas || 0} cab.) passa para Em Trânsito. Quando os animais chegarem, registre a chegada para liberá-los.`,
          confirmText: 'Registrar embarque',
          cancelText: 'Voltar',
          variant: 'primary',
        });
        if (!ok) {
          return;
        }
        // Embarque por RPC (BOV-A-16): permissão, tenant e situação pendente conferidos no servidor.
        const { error } = await supabase.rpc('rpc_embarcar_compra_animais', {
          p_tenant_id: activeTenantId,
          p_lote_id: item.id,
        });
        if (error) {
          throw error;
        }
      }
      invalidate();
      // (a conclusão sai antes, pelo modal de chegada: ver confirmarChegada)
      toast.success(novo === 'EM_TRANSITO' ? 'Embarque registrado.' : 'Compra cancelada.');
    } catch (err: any) {
      toast.error(`${mensagemErroCompraAdiantamento(err)}`, { duration: 8000 });
    } finally {
      setBusyId(null);
    }
  };

  // Uma única transação: libera os animais da quarentena de trânsito (viram ATIVO, exceto
  // quando a compra exige quarentena sanitária), grava a chegada, a quebra de transporte e
  // a pesagem de chegada (quando o peso foi informado) e conclui a compra.
  const confirmarChegada = async (dados: DadosChegadaCompra) => {
    if (!chegadaItem || busyId) {
      return;
    }
    setBusyId(chegadaItem.id);
    try {
      const { data, error } = await supabase.rpc('rpc_concluir_compra_animais', {
        p_tenant_id: activeTenantId,
        p_lote_id: chegadaItem.id,
        p_data_chegada: dados.dataChegada,
        p_peso_chegada_kg: dados.pesoChegadaKg,
        p_pasto_id: dados.pastoId,
        p_mortos: dados.mortos,
        p_valor_final: dados.valorFinal,
        p_gta_numero: dados.gtaNumero,
        p_sem_gta_motivo: dados.semGtaMotivo,
      });
      if (error) {
        throw error;
      }
      invalidate();
      queryClient.invalidateQueries({ queryKey: ['report'] });
      const quebra = (data as any)?.quebra_transporte_pct;
      const mortos = Number((data as any)?.mortos || 0);
      toast.success(
        `Chegada registrada${
          quebra != null
            ? ` — quebra de transporte de ${Number(quebra).toLocaleString('pt-BR')}%`
            : ' — compra concluída'
        }${mortos > 0 ? concordar(` · ${mortos} morte(s) no transporte baixada(s)`) : ''}.`
      );
      setChegadaItem(null);
    } catch (err: any) {
      toast.error(`${mensagemErroCompraAdiantamento(err)}`, { duration: 8000 });
    } finally {
      setBusyId(null);
    }
  };

  const handleExport = async (format: 'csv' | 'excel' | 'pdf') => {
    toast.loading('Exportando dados...', { id: 'export-toast' });
    const exportData = filteredLotes.map((item: any) => {
      const fornecedor = Array.isArray(item.parceiro) ? item.parceiro[0] : item.parceiro;
      return {
        ID_Lote: item.id,
        Nota_Fiscal: item.nota_fiscal || '',
        Fornecedor: fornecedor?.nome || '',
        Data_Compra: item.data_compra || '',
        Quantidade_Cabecas: item.quantidade_cabecas || 0,
        Valor_Total: item.valor_total || 0,
        Status: item.status || '',
        Quebra_Transporte_Pct: item.quebra_transporte_pct ?? '',
        Destino:
          (Array.isArray(item.fazenda_destino) ? item.fazenda_destino[0] : item.fazenda_destino)
            ?.nome || '',
      };
    });
    if (format === 'csv') {
      exportToCSV(exportData, 'compras_entrada');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'compras_entrada');
    } else {
      exportToPDF(exportData, 'compras_entrada', 'Compras & Entrada');
    }
    toast.success('Exportação concluída!', { id: 'export-toast' });
  };

  return (
    <div className="animal-mgmt-page animate-slide-up">
      {/* 1. PAGE HEADER */}
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Rebanho', href: '/rebanho/dashboard' },
              { label: 'Compras & Entrada' },
            ]}
          />
          <h1 className="page-title">Compras & Entrada</h1>
          <p className="page-subtitle">
            Gerenciamento de lotes comprados, notas fiscais e recebimento.
          </p>
        </div>
        <div className="page-actions">
          {can('bovinocultura_compras', 'write') && (
            <button className="primary-btn" onClick={handleOpenCreate}>
              <Plus size={18} />
              Nova compra
            </button>
          )}
        </div>
      </header>

      {/* 2. KPI GRID */}
      <div className="next-gen-kpi-grid">
        {loading
          ? Array(4)
              .fill(0)
              .map((_, i) => <KPISkeleton key={i} />)
          : stats.map((stat, idx) => <TauzeStatCard key={idx} {...stat} />)}
      </div>

      {/* 3. CONTROLS ROW */}
      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          {(
            [
              { key: 'TODOS', label: 'Todos', icon: ShoppingCart },
              { key: 'PENDENTE', label: 'Pendentes', icon: Clock },
              { key: 'EM_TRANSITO', label: 'Em Trânsito', icon: Truck },
              { key: 'CONCLUIDO', label: 'Concluídos', icon: CheckCircle },
              { key: 'CANCELADO', label: 'Cancelados', icon: XCircle },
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
            placeholder="Filtrar por lote, NF ou fornecedor..."
            value={searchTerm}
            onChange={(e) => setSearchTerm(e.target.value)}
          />
        </div>

        <div className="tauze-filter-group">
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
              onClick={() =>
                document.getElementById('export-menu-compras')?.classList.toggle('active')
              }
            >
              <FileText size={20} />
            </button>
            <div id="export-menu-compras" className="export-menu">
              <button
                onClick={() => {
                  handleExport('csv');
                  document.getElementById('export-menu-compras')?.classList.remove('active');
                }}
              >
                Excel (.CSV)
              </button>
              <button
                onClick={() => {
                  handleExport('excel');
                  document.getElementById('export-menu-compras')?.classList.remove('active');
                }}
              >
                Excel (.xlsx)
              </button>
              <button
                onClick={() => {
                  handleExport('pdf');
                  document.getElementById('export-menu-compras')?.classList.remove('active');
                }}
              >
                PDF
              </button>
            </div>
          </div>
        </div>
      </div>

      {/* 5. DATA TABLE */}
      <div className="management-content">
        <ModernTable
          data={paginatedLotes}
          columns={tableColumns}
          loading={loading}
          hideHeader={true}
          totalCount={filteredLotes.length}
          currentPage={page}
          onPageChange={setPage}
          itemsPerPage={pageSize}
          emptyState={
            isError ? (
              <EmptyState
                title="Não foi possível carregar as compras"
                description={`Ocorreu um erro ao consultar os lotes${(loadError as any)?.message ? ` (${(loadError as any).message})` : ''}. Isto não significa que não haja compras registradas.`}
                actionLabel="TENTAR NOVAMENTE"
                onAction={() => refetch()}
                icon={Truck}
              />
            ) : (
              <EmptyState
                title="Nenhuma compra encontrada"
                description={
                  activeTab !== 'TODOS'
                    ? `Não há lotes com status "${STATUS_LABEL[activeTab] || activeTab}" registrados.`
                    : 'Você ainda não registrou nenhum lote de compra. Clique em Nova Compra para começar.'
                }
                actionLabel={can('bovinocultura_compras', 'write') ? 'Nova compra' : undefined}
                onAction={can('bovinocultura_compras', 'write') ? handleOpenCreate : undefined}
                icon={Truck}
              />
            )
          }
          actions={(item) => {
            const st = item.status || 'PENDENTE';
            const aberto = st === 'PENDENTE' || st === 'EM_TRANSITO';
            const podeEditar = can('bovinocultura_compras', 'write');
            const bloqueado = busyId === item.id;
            return (
              <div className="modern-actions">
                <button
                  className="action-dot info"
                  onClick={() => setDetalheItem(item)}
                  title="Ver detalhes / imprimir"
                >
                  <Eye size={18} />
                </button>
                {podeEditar && st === 'PENDENTE' && (
                  <button
                    className="action-dot info"
                    disabled={bloqueado}
                    onClick={() => handleStatus(item, 'EM_TRANSITO')}
                    title="Registrar embarque (Em Trânsito)"
                  >
                    <Truck size={18} />
                  </button>
                )}
                {podeEditar && aberto && (
                  <button
                    className="action-dot info"
                    disabled={bloqueado}
                    onClick={() => handleStatus(item, 'CONCLUIDO')}
                    title="Registrar chegada (Concluir)"
                  >
                    <CheckCircle size={18} />
                  </button>
                )}
                {podeEditar && st !== 'CANCELADO' && (
                  <button
                    className="action-dot info"
                    onClick={() => setIdentificarItem(item)}
                    title="Identificar animais (trocar brincos provisórios)"
                  >
                    <Tag size={18} />
                  </button>
                )}
                {podeEditar && (
                  <button
                    className="action-dot edit"
                    onClick={() => handleOpenEdit(item)}
                    title="Editar"
                  >
                    <Edit3 size={18} />
                  </button>
                )}
                {/* Desfaz animais e contas: o servidor exige a permissão de exclusão. */}
                {can('bovinocultura_compras', 'delete') && aberto && (
                  <button
                    className="action-dot delete"
                    disabled={bloqueado}
                    onClick={() => handleStatus(item, 'CANCELADO')}
                    title="Cancelar compra"
                  >
                    <XCircle size={18} />
                  </button>
                )}
                {can('bovinocultura_compras', 'delete') && (
                  <button
                    className="action-dot delete"
                    disabled={bloqueado}
                    onClick={() => handleDelete(item)}
                    title="Excluir"
                  >
                    <Trash2 size={18} />
                  </button>
                )}
              </div>
            );
          }}
        />
      </div>

      {/* 6. MODAIS */}
      <PurchaseFilterModal
        isOpen={showAdvancedFilters}
        onClose={() => setShowAdvancedFilters(false)}
        filters={filterValues}
        setFilters={setFilterValues}
        fornecedores={uniqueFornecedores}
      />
      <ChegadaModal
        isOpen={!!chegadaItem}
        compra={chegadaItem}
        loading={!!busyId && busyId === chegadaItem?.id}
        onClose={() => setChegadaItem(null)}
        onConfirm={confirmarChegada}
      />
      <IdentificarAnimaisModal
        isOpen={!!identificarItem}
        compra={identificarItem}
        tenantId={activeTenantId ?? null}
        onClose={() => setIdentificarItem(null)}
        onDone={() => queryClient.invalidateQueries({ queryKey: ['lotes_compra', activeTenantId] })}
      />
      <CompraDetalheModal
        isOpen={!!detalheItem}
        compra={detalheItem}
        onClose={() => setDetalheItem(null)}
      />
      <PurchaseForm
        isOpen={isModalOpen}
        onClose={() => {
          setIsModalOpen(false);
          queryClient.invalidateQueries({ queryKey: ['lotes_compra', activeTenantId] });
        }}
        onSubmit={() => {
          setIsModalOpen(false);
          queryClient.invalidateQueries({ queryKey: ['lotes_compra', activeTenantId] });
        }}
        initialData={selectedLote}
      />
    </div>
  );
};
