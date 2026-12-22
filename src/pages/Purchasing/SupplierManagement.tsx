import React, { useState, useEffect, lazy, Suspense } from 'react';
import { usePersistentState } from '../../hooks/usePersistentState';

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
  Building2,
  Plus,
  Search,
  Phone,
  Mail,
  MapPin,
  ChevronRight,
  MoreVertical,
  Star,
  TrendingUp,
  History,
  PauseCircle,
  PlayCircle,
  Ban,
  Briefcase,
  Trash2,
  Edit3,
  Globe,
  FileText,
  Filter,
  LayoutGrid,
  List as ListIcon,
  AlertCircle,
  DollarSign,
} from 'lucide-react';
import { motion } from 'framer-motion';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { SupplierForm } from '../../components/Forms/SupplierForm';
import { HistoryModal } from '../../components/Modals/HistoryModal';
import { supabase } from '../../lib/supabase';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useDebounce } from '../../hooks/useDebounce';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { MapLoading } from '../../components/Map/LazyMap';
// Lazy load the map modal since it loads heavy Leaflet library
const SupplierNetworkMapModal = lazy(() =>
  import('../../components/Modals/SupplierNetworkMapModal').then((m) => ({
    default: m.SupplierNetworkMapModal,
  }))
);
import { SupplierFilterModal } from './components/SupplierFilterModal';
import { useViewMode } from '../../hooks/useViewMode';
import { EmptyState } from '../../components/Feedback/EmptyState';
import './SupplierManagement.css';
import toast from 'react-hot-toast';
import { usePermissions } from '../../hooks/usePermissions';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useConfirm } from '../../contexts/ConfirmContext';
import { hasDraftForKey } from '../../hooks/useFormDraft';
import { exigirLinhaAtualizada } from '../../utils/travaOtimista';

export const SupplierManagement: React.FC = () => {
  // Gravar/excluir seguem a matriz de permissões do perfil (o servidor também confere).
  const { can } = usePermissions();
  const podeEscrever = can('compras_fornecedores', 'write');
  const podeExcluir = can('compras_fornecedores', 'delete');
  // Dados bancários ficam em tabela própria (COM-11); o servidor aplica a mesma regra.
  const podeVerBanco = can('financeiro', 'read') || can('compras_fornecedores', 'write');
  const podeGravarBanco = can('compras_fornecedores', 'write') || can('financeiro', 'write');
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
  const queryClient = useQueryClient();
  const [searchTerm, setSearchTerm] = useState('');
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [selectedSupplier, setSelectedSupplier] = useState<any>(null);
  const [searchParams, setSearchParams] = useSearchParams();
  const activeTab = (searchParams.get('tab') as 'HOMOLOGADO' | 'PENDENTE') || 'HOMOLOGADO';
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
  const [isHistoryModalOpen, setIsHistoryModalOpen] = usePersistentState(
    'SupplierManagement_isHistoryModalOpen',
    false
  );
  const [historySupplierId, setHistorySupplierId] = useState<string | null>(null);
  const [viewMode, setViewMode] = useViewMode('purchasing-supplier-management', 'grid');
  const [isMapOpen, setIsMapOpen] = useState(false);
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'SupplierManagement_showAdvancedFilters',
    false
  );
  const [filterValues, setFilterValues] = useState({
    status: 'all',
    categories: [] as string[],
    minRating: 0,
    minSpend: 0,
    maxSpend: 1000000,
  });

  // Server-side pagination
  const [page, setPage] = useState(1);
  const [pageSize] = useState(12);

  // Auto-reabrir: restaura formulário se existe rascunho (usuário navegou sem cancelar)
  useEffect(() => {
    if (!activeTenantId || isModalOpen) {
      return;
    }
    if (hasDraftForKey(`supplier_form_${activeTenantId}`)) {
      queueMicrotask(() => setIsModalOpen(true));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId]);

  const debouncedSearch = useDebounce(searchTerm, 500);

  const isReady = isGlobalMode ? !!activeTenantId : !!activeFarmId;

  // React Query Fetch
  const { data: queryData = { suppliers: [], totalCount: 0, stats: [] }, isLoading: loading } =
    useQuery({
      queryKey: [
        'purchasing_suppliers',
        activeFarmId,
        activeTenantId,
        isGlobalMode,
        page,
        debouncedSearch,
        filterValues,
        activeTab,
      ],
      queryFn: async () => {
        const from = (page - 1) * pageSize;
        const to = from + pageSize - 1;

        let query = supabase
          .from('parceiros')
          .select('*, categoria_rel:categorias_sistema!parceiros_categoria_id_fkey(nome)', {
            count: 'exact',
          })
          .eq('tenant_id', activeTenantId)
          .eq('is_supplier', true)
          .order('nome', { ascending: true })
          .range(from, to);

        query = query.eq('tenant_id', activeTenantId);

        if (debouncedSearch) {
          // `categoria` não existe em `parceiros` (virou categoria_id): filtrar por ela dava 400.
          // Vírgula e parênteses quebram a sintaxe do .or() do PostgREST.
          const termo = debouncedSearch.replace(/[,()%]/g, ' ').trim();
          if (termo) {
            query = query.or(
              `nome.ilike.%${termo}%,fantasia.ilike.%${termo}%,cnpj_cpf.ilike.%${termo}%,contato.ilike.%${termo}%`
            );
          }
        }

        if (activeTab === 'HOMOLOGADO') {
          query = query.eq('status', 'ATIVO');
        } else {
          query = query.neq('status', 'ATIVO');
        }

        if (filterValues.status !== 'all') {
          query = query.eq('status', filterValues.status);
        }

        const { data: supplierData, count, error } = await query;
        if (error) {
          throw error;
        }

        if (!supplierData) {
          return { suppliers: [], totalCount: 0, stats: [] };
        }

        const supplierIds = supplierData.map((s) => s.id) || [];
        let purchaseData: any[] = [];
        if (supplierIds.length > 0) {
          const { data: pd } = await supabase
            .from('notas_entrada')
            .select('fornecedor_id, valor_total')
            .eq('tenant_id', activeTenantId)
            .in('fornecedor_id', supplierIds);
          purchaseData = pd || [];
        }

        // Adiantamentos pagos ainda não compensados (crédito junto ao fornecedor). Erro não derruba a tela.
        const adiantMap: Record<string, number> = {};
        if (supplierIds.length > 0) {
          const { data: ad } = await supabase
            .from('adiantamentos')
            .select('parceiro_id, valor, valor_utilizado')
            .eq('tenant_id', activeTenantId)
            .eq('tipo', 'FORNECEDOR')
            .eq('status', 'ABERTO')
            .in('parceiro_id', supplierIds);
          (ad || []).forEach((a: any) => {
            adiantMap[a.parceiro_id] =
              (adiantMap[a.parceiro_id] || 0) +
              Number(a.valor || 0) -
              Number(a.valor_utilizado || 0);
          });
        }

        const spendMap: Record<string, number> = {};
        let totalSpend = 0;
        purchaseData.forEach((n: any) => {
          const fid = n.fornecedor_id;
          spendMap[fid] = (spendMap[fid] || 0) + Number(n.valor_total);
          totalSpend += Number(n.valor_total);
        });

        const processedSuppliers = supplierData.map((s: any) => ({
          ...s,
          categoria: s.categoria_rel?.nome || '',
          categoria_nome: s.categoria_rel?.nome || '',
          totalSpend: spendMap[s.id] || 0,
          adiantamento: adiantMap[s.id] || 0,
          rating: spendMap[s.id] ? Math.min(5, 3 + spendMap[s.id] / 100000) : 0,
        }));

        const computedStats = [
          {
            label: 'Fornecedores Ativos',
            value: count || 0,
            icon: Building2,
            color: '#10b981',
            progress: 100,
            change: 'Homologados',
            sparkline: buildSparkline(supplierData || [], 'created_at', null),
          },
          {
            label: 'Volume Procurement',
            value: totalSpend > 0 ? `R$ ${(totalSpend / 1000).toFixed(1)}k` : '---',
            icon: TrendingUp,
            color: '#3b82f6',
            progress: totalSpend > 0 ? 100 : 0,
            trend: 'up' as const,
            change: 'Total Compras',
            sparkline: buildSparkline(supplierData || [], 'created_at', null),
          },
          {
            label: 'Risco Concentração',
            value: (() => {
              if (totalSpend <= 0 || processedSuppliers.length === 0) {
                return '---';
              }
              const topSpend = Math.max(...processedSuppliers.map((s: any) => s.totalSpend));
              const pct = (topSpend / totalSpend) * 100;
              return `${pct.toFixed(1)}%`;
            })(),
            icon: AlertCircle,
            color: '#f59e0b',
            progress: (() => {
              if (totalSpend <= 0 || processedSuppliers.length === 0) {
                return 0;
              }
              const topSpend = Math.max(...processedSuppliers.map((s: any) => s.totalSpend));
              return Math.min(100, (topSpend / totalSpend) * 100);
            })(),
            change: 'Concentração Lead',
            sparkline: buildSparkline(supplierData || [], 'created_at', null),
          },
          {
            label: 'Rating Médio Rede',
            value: (() => {
              const withRating = processedSuppliers.filter((s: any) => s.rating > 0);
              if (withRating.length === 0) {
                return '---';
              }
              const avg =
                withRating.reduce((a: number, s: any) => a + s.rating, 0) / withRating.length;
              return avg.toFixed(1);
            })(),
            icon: Star,
            color: '#166534',
            progress: (() => {
              const withRating = processedSuppliers.filter((s: any) => s.rating > 0);
              if (withRating.length === 0) {
                return 0;
              }
              const avg =
                withRating.reduce((a: number, s: any) => a + s.rating, 0) / withRating.length;
              return Math.min(100, avg * 20);
            })(),
            change: 'Rating Eficiência',
            sparkline: buildSparkline(supplierData || [], 'created_at', null),
          },
        ];

        return { suppliers: processedSuppliers, totalCount: count || 0, stats: computedStats };
      },
      enabled: isReady,
    });

  const { suppliers } = queryData;
  const { totalCount } = queryData;
  const stats =
    queryData.stats.length > 0
      ? queryData.stats
      : [
          {
            label: 'Fornecedores Ativos',
            value: 0,
            icon: Building2,
            color: '#10b981',
            progress: 0,
            change: 'Processando...',
            sparkline: [],
          },
          {
            label: 'Volume Procurement',
            value: '---',
            icon: TrendingUp,
            color: '#3b82f6',
            progress: 0,
            change: 'Processando...',
            sparkline: [],
          },
          {
            label: 'Risco Concentração',
            value: '---',
            icon: AlertCircle,
            color: '#f59e0b',
            progress: 0,
            change: 'Processando...',
            sparkline: [],
          },
          {
            label: 'Rating Médio Rede',
            value: '---',
            icon: Star,
            color: '#166534',
            progress: 0,
            change: 'Processando...',
            sparkline: [],
          },
        ];

  const handleOpenCreate = () => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para criar em Compras.');
      return;
    }
    setSelectedSupplier(null);
    setIsModalOpen(true);
  };

  const handleOpenEdit = async (sup: any) => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para editar em Compras.');
      return;
    }
    // Dados bancários vêm de tabela própria: carrega ANTES de abrir, para o formulário não ser
    // reescrito (e perder o que a pessoa digitou) quando a resposta chegar.
    let completo = sup;
    if (podeVerBanco) {
      const { data, error } = await supabase
        .from('parceiros_dados_bancarios')
        .select('banco, agencia, conta, chave_pix')
        .eq('parceiro_id', sup.id)
        .maybeSingle();
      if (error) {
        toast.error(
          'Não foi possível carregar os dados bancários; eles ficam em branco e não serão alterados.'
        );
      } else {
        completo = { ...sup, ...(data || {}), banco_carregado: true };
      }
    }
    setSelectedSupplier(completo);
    setIsModalOpen(true);
  };

  const saveSupplierMutation = useMutation({
    mutationFn: async (formData: any) => {
      const payload = {
        nome: formData.nome,
        cnpj_cpf: formData.cnpj,
        contato: formData.contato,
        email: formData.email,
        cep: formData.cep,
        tipo_logradouro: formData.tipo_logradouro,
        logradouro: formData.logradouro,
        numero: formData.numero,
        complemento: formData.complemento,
        bairro: formData.bairro,
        cidade: formData.cidade,
        estado: formData.estado,
        pais: formData.pais,
        status: formData.status,
        // telefone e inscrição estadual existem em `parceiros` e eram descartados; latitude e
        // longitude NÃO existem na tabela e faziam todo salvamento falhar.
        telefone: formData.telefone || null,
        inscricao_estadual: formData.inscricao_estadual || null,
        categoria_id: formData.categoria_id || null,
        // PF ou PJ pelo tamanho do documento (11 dígitos = CPF)
        tipo_pessoa:
          String(formData.cnpj || '').replace(/\D/g, '').length === 11
            ? 'PF'
            : String(formData.cnpj || '').replace(/\D/g, '').length === 14
              ? 'PJ'
              : null,
        produtor_rural: !!formData.produtor_rural,
        // só envia quando o usuário mexeu (coluna nova: evita erro enquanto a migration não estiver aplicada)
        ...(formData.funrural_retem_alterado
          ? { funrural_retem: formData.funrural_retem ?? null }
          : {}),
        car: formData.produtor_rural ? formData.car || null : null,
        tipos_fornecimento: formData.tipos_fornecimento || [],
        condicao_pagamento: formData.condicao_pagamento || null,
        prazo_entrega_dias: formData.prazo_entrega_dias ?? null,
      };
      const dadosBancarios = {
        banco: formData.banco || null,
        agencia: formData.agencia || null,
        conta: formData.conta || null,
        chave_pix: formData.chave_pix || null,
      };
      const temDadosBancarios = Object.values(dadosBancarios).some(Boolean);
      // Grava na tabela restrita. Só mexe nela quando o perfil pode gravar e há o que gravar (ou o
      // cadastro foi carregado com dados, o que permite limpar).
      const gravarBanco = async (parceiroId: string) => {
        if (!podeGravarBanco || !(temDadosBancarios || selectedSupplier?.banco_carregado)) {
          return;
        }
        const { error: errBanco } = await supabase.from('parceiros_dados_bancarios').upsert(
          {
            parceiro_id: parceiroId,
            tenant_id: activeTenantId || activeFarm?.tenantId,
            ...dadosBancarios,
          },
          { onConflict: 'parceiro_id' }
        );
        if (errBanco) {
          throw errBanco;
        }
      };

      if (selectedSupplier) {
        const lidoEm = (selectedSupplier as { updated_at?: string }).updated_at;
        let consulta = supabase
          .from('parceiros')
          .update({
            ...payload,
            is_supplier: true,
            is_global: formData.is_global,
            fazendas_vinculadas: formData.fazendas_vinculadas,
          })
          .eq('id', selectedSupplier.id)
          .eq('tenant_id', activeTenantId);
        if (lidoEm) {
          consulta = consulta.eq('updated_at', lidoEm);
        }
        const { data: atualizados, error } = await consulta.select('id');
        if (error) {
          throw error;
        }
        exigirLinhaAtualizada(atualizados, lidoEm);
        await gravarBanco(selectedSupplier.id);
      } else {
        // Verificar se já existe um parceiro com esse CNPJ/CPF
        const cleanCnpj = formData.cnpj?.replace(/\D/g, '');
        if (cleanCnpj && cleanCnpj.length > 0) {
          const { data: existing } = await supabase
            .from('parceiros')
            .select('id, nome, is_supplier, is_customer')
            .eq('tenant_id', activeTenantId)
            .eq('cnpj_cpf', formData.cnpj)
            .maybeSingle();

          if (existing) {
            if (existing.is_supplier) {
              throw new Error('Este CPF/CNPJ já está cadastrado como fornecedor!');
            }
            // LIVE-22: unificar sobrescreve os dados do cadastro existente; confirma antes e mostra o que muda.
            const nomeAtual = String(existing.nome ?? '').trim();
            const nomeNovo = String(formData.nome ?? '').trim();
            const aviso =
              nomeAtual && nomeAtual !== nomeNovo
                ? `Este CPF/CNPJ já é o cadastro "${nomeAtual}" (cliente). Ao continuar, ele também vira fornecedor e o nome passa para "${nomeNovo}". Continuar?`
                : `Este CPF/CNPJ já é o cadastro "${nomeAtual}" (cliente). Ao continuar, ele também vira fornecedor. Continuar?`;
            if (!window.confirm(aviso)) {
              throw new Error('Cadastro não unificado: nada foi alterado.');
            }

            const { error } = await supabase
              .from('parceiros')
              .update({
                ...payload,
                is_supplier: true,
                tenant_id: activeTenantId || activeFarm?.tenantId,
                is_global: formData.is_global,
                fazendas_vinculadas: formData.fazendas_vinculadas,
              })
              .eq('id', existing.id)
              .eq('tenant_id', activeTenantId);
            if (error) {
              throw error;
            }
            await gravarBanco(existing.id);
            return { type: 'unified' };
          }
        }

        const { data: criado, error } = await supabase
          .from('parceiros')
          .insert([
            {
              ...payload,
              is_supplier: true,
              tenant_id: activeTenantId || activeFarm?.tenantId,
              is_global: formData.is_global,
              fazendas_vinculadas: formData.fazendas_vinculadas,
            },
          ])
          .select('id')
          .single();
        if (error) {
          throw error;
        }
        await gravarBanco(criado.id);
      }
      return { type: 'normal' };
    },
    onSuccess: (res) => {
      queryClient.invalidateQueries({ queryKey: ['purchasing_suppliers'] });
      setIsModalOpen(false);
      if (res?.type === 'unified') {
        toast.success('Parceiro unificado! Ele agora também é um Fornecedor.');
      } else {
        toast.success(selectedSupplier ? 'Fornecedor atualizado!' : 'Fornecedor cadastrado!');
      }
    },
    onError: (err: any) => {
      console.error('[SupplierManagement] Erro ao salvar parceiro:', err);
      toast.error(`❌ Erro ao salvar parceiro: ${err.message || 'Erro desconhecido'}`);
    },
  });

  const handleSubmit = async (formData: any) => {
    if (!activeTenantId && !activeFarm && !selectedSupplier) {
      return;
    }
    saveSupplierMutation.mutate(formData);
  };

  const isSubmitting = saveSupplierMutation.isPending;

  const deleteSupplierMutation = useMutation({
    mutationFn: async (id: string) => {
      // Servidor recusa cadastro com histórico (pedidos, notas, títulos, cotações) e orienta a
      // inativar; antes o banco devolvia uma mensagem técnica ou apagava sem avisar.
      const { error } = await supabase.rpc('rpc_excluir_parceiro', {
        p_tenant_id: activeTenantId,
        p_parceiro_id: id,
      });
      if (error) {
        throw new Error(error.message.replace(/^PARCEIRO_COM_HISTORICO:\s*/, ''));
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['purchasing_suppliers'] });
      toast.success('Fornecedor excluído!');
    },
    onError: (err: any) => {
      toast.error(err.message, { duration: 8000 });
    },
  });

  const handleDelete = async (id: string) => {
    if (!podeExcluir) {
      toast.error('Seu perfil não tem permissão para excluir em Compras.');
      return;
    }
    const isConfirmed = await confirm({
      title: 'Excluir cadastro?',
      description:
        'A exclusão só é permitida para cadastro sem nenhum histórico. Para parar de usar um fornecedor que já comprou, inative-o.',
      confirmText: 'Excluir',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }
    deleteSupplierMutation.mutate(id);
  };

  // Inativar / bloquear / reativar (com motivo). Inativo e bloqueado saem das listas de seleção
  // de cotação, pedido e nota.
  const [mudancaStatus, setMudancaStatus] = useState<{
    sup: any;
    novo: 'ATIVO' | 'INATIVO' | 'BLOQUEADO';
  } | null>(null);
  const [motivoStatus, setMotivoStatus] = useState('');

  const statusMutation = useMutation({
    mutationFn: async ({
      id,
      novo,
      motivo,
    }: {
      id: string;
      novo: 'ATIVO' | 'INATIVO' | 'BLOQUEADO';
      motivo: string;
    }) => {
      const { error } = await supabase
        .from('parceiros')
        .update({ status: novo, motivo_status: novo === 'ATIVO' ? null : motivo })
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: (_r, v) => {
      queryClient.invalidateQueries({ queryKey: ['purchasing_suppliers'] });
      setMudancaStatus(null);
      setMotivoStatus('');
      toast.success(
        v.novo === 'ATIVO'
          ? 'Fornecedor reativado.'
          : v.novo === 'BLOQUEADO'
            ? 'Fornecedor bloqueado.'
            : 'Fornecedor inativado.'
      );
    },
    onError: (err: any) => toast.error(`Não foi possível alterar o status: ${err.message}`),
  });

  const confirmarStatus = () => {
    if (!mudancaStatus) {
      return;
    }
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para alterar o status do fornecedor.');
      return;
    }
    if (mudancaStatus.novo !== 'ATIVO' && motivoStatus.trim().length < 3) {
      toast.error('Informe o motivo.');
      return;
    }
    statusMutation.mutate({
      id: mudancaStatus.sup.id,
      novo: mudancaStatus.novo,
      motivo: motivoStatus.trim(),
    });
  };

  const botoesStatus = (sup: any, classe: 'action-dot' | 'action-icon-btn', tam: number) =>
    !podeEscrever ? null : (
      <>
        {sup.status === 'ATIVO' ? (
          <>
            <button
              className={`${classe} info`}
              onClick={() => {
                setMotivoStatus('');
                setMudancaStatus({ sup, novo: 'INATIVO' });
              }}
              title="Inativar (deixa de aparecer nas compras)"
            >
              <PauseCircle size={tam} />
            </button>
            <button
              className={`${classe} delete`}
              onClick={() => {
                setMotivoStatus('');
                setMudancaStatus({ sup, novo: 'BLOQUEADO' });
              }}
              title="Bloquear (impede contratar)"
            >
              <Ban size={tam} />
            </button>
          </>
        ) : (
          <button
            className={`${classe} info`}
            onClick={() => {
              setMotivoStatus('');
              setMudancaStatus({ sup, novo: 'ATIVO' });
            }}
            title="Reativar"
          >
            <PlayCircle size={tam} />
          </button>
        )}
      </>
    );

  const handleExport = (format: 'csv' | 'excel' | 'pdf') => {
    const filteredData = suppliers.filter((sup) => {
      const matchesSearch =
        (sup.nome || '').toLowerCase().includes(searchTerm.toLowerCase()) ||
        (sup.categoria || '').toLowerCase().includes(searchTerm.toLowerCase());
      const matchesTab =
        activeTab === 'HOMOLOGADO' ? sup.status === 'ATIVO' : sup.status !== 'ATIVO';
      const matchesFarm =
        isGlobalMode ||
        sup.is_global ||
        (activeFarm && sup.fazendas_vinculadas?.includes(activeFarm.id));

      const matchesStatus = filterValues.status === 'all' || sup.status === filterValues.status;
      const matchesRating = (sup.rating || 0) >= filterValues.minRating;
      const matchesSpend =
        filterValues.maxSpend >= 1000000 || (sup.totalSpend || 0) <= filterValues.maxSpend;
      const matchesCategories =
        filterValues.categories.length === 0 || filterValues.categories.includes(sup.categoria);

      return (
        matchesSearch &&
        matchesTab &&
        matchesFarm &&
        matchesStatus &&
        matchesRating &&
        matchesSpend &&
        matchesCategories
      );
    });

    const exportData = filteredData.map((item) => ({
      Nome: item.nome,
      Documento: item.cnpj_cpf || '-',
      Categoria: item.categoria,
      Email: item.email || '-',
      Telefone: item.telefone || '-',
      Cidade: item.cidade || '-',
      Estado: item.estado || '-',
      Gasto_Total: item.totalSpend || 0,
      Adiantamento_Disponivel: item.adiantamento || 0,
      Rating: item.rating?.toFixed(1) || '0.0',
      Status: item.status,
    }));

    if (format === 'csv') {
      exportToCSV(exportData, 'fornecedores');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'fornecedores');
    } else if (format === 'pdf') {
      exportToPDF(exportData, 'fornecedores', 'Relatório de Parceiroes Homologados');
    }
  };

  const { data: historyItems = [], isLoading: historyLoading } = useQuery({
    queryKey: ['purchasing_supplier_history', historySupplierId, activeTenantId, activeFarm?.id],
    queryFn: async () => {
      if (!historySupplierId) {
        return [];
      }
      const { data, error } = await supabase
        .from('notas_entrada')
        .select('*')
        .eq('tenant_id', activeTenantId)
        .eq('fornecedor_id', historySupplierId)
        .eq('tenant_id', activeTenantId || activeFarm?.tenantId)
        .order('data_entrada', { ascending: false })
        .limit(500);

      if (error) {
        throw error;
      }
      if (data && data.length > 0) {
        return data.map((n) => ({
          id: n.id,
          date: n.data_entrada,
          title: `Nota Fiscal: ${n.numero_nota}`,
          subtitle: n.observacoes || 'Compra de Insumos',
          value: Number(n.valor_total).toLocaleString('pt-BR', {
            style: 'currency',
            currency: 'BRL',
          }),
          status: 'success' as const,
        }));
      }

      const sup = suppliers.find((s: any) => s.id === historySupplierId);
      const createdAt = sup?.created_at || new Date().toISOString();
      return [
        {
          id: '1',
          date: createdAt,
          title: 'Cadastro Inicial',
          subtitle: 'Parceiro homologado',
          value: 'OK',
          status: 'info' as const,
        },
      ];
    },
    enabled: !!historySupplierId && isReady,
  });

  const handleViewHistory = (sup: any) => {
    setHistorySupplierId(sup.id);
    setIsHistoryModalOpen(true);
  };

  const columns = [
    {
      header: 'Fornecedor / Código',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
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
      ),
      align: 'left' as const,
    },
    {
      header: 'CNPJ / CPF',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span style={{ fontSize: '12px', fontWeight: 600, color: '#334155' }}>
            {item.cnpj_cpf || 'Sem documento'}
          </span>
          <span
            className="sub-meta"
            style={{
              color: '#94a3b8',
              fontSize: '9px',
              fontWeight: 700,
              textTransform: 'uppercase',
            }}
          >
            Documento
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Categoria & Segmento',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span style={{ fontSize: '12px', fontWeight: 600, color: '#334155' }}>
            {item.categoria}
          </span>
          <span
            className="sub-meta"
            style={{
              color: '#94a3b8',
              fontSize: '9px',
              fontWeight: 700,
              textTransform: 'uppercase',
            }}
          >
            Insumos
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Rating & Performance',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '4px', textAlign: 'left' }}>
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: '4px',
              color: '#f59e0b',
              fontSize: '12px',
              fontWeight: 800,
            }}
          >
            <Star size={14} fill="currentColor" />
            <span>{item.rating?.toFixed(1) || '0.0'}</span>
          </div>
          <span
            className="sub-meta"
            style={{
              color: '#94a3b8',
              fontSize: '9px',
              fontWeight: 700,
              textTransform: 'uppercase',
            }}
          >
            Eficiência Rede
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Volume Compras (Gasto)',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span style={{ fontSize: '12px', fontWeight: 900, color: '#059669' }}>
            R$ {Number(item.totalSpend || 0).toLocaleString('pt-BR')}
          </span>
          {item.adiantamento > 0 && (
            <span style={{ fontSize: '11px', opacity: 0.8, marginLeft: 8 }}>
              adiant. R$ {Number(item.adiantamento).toLocaleString('pt-BR')}
            </span>
          )}
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Contato & Telefone',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            flexDirection: 'column',
            alignItems: 'center',
            justifyContent: 'center',
            gap: '2px',
          }}
        >
          <span
            style={{
              fontSize: '11px',
              fontWeight: 700,
              color: '#475569',
              display: 'flex',
              alignItems: 'center',
              gap: '4px',
            }}
          >
            <Phone size={12} color="#94a3b8" />
            {item.telefone || 'N/A'}
          </span>
          <span
            style={{
              fontSize: '9px',
              fontWeight: 700,
              color: '#94a3b8',
              textTransform: 'uppercase',
            }}
          >
            {item.email || 'Sem E-mail'}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
  ];

  return (
    <div className="suppliers-page animate-slide-up">
      {!activeFarm && !isGlobalMode && (
        <div className="no-farm-selected-overlay">
          <div className="glass-card text-center p-12">
            <Building2 size={64} className="mx-auto mb-6 opacity-20" />
            <h2 className="text-2xl font-bold mb-2">Unidade não Selecionada</h2>
            <p className="text-slate-400">
              Selecione uma fazenda no menu lateral ou ative a Visão Global para gerenciar
              fornecedores.
            </p>
          </div>
        </div>
      )}
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[{ label: 'Compras', href: '/compras/dashboard' }, { label: 'Fornecedores' }]}
          />
          <h1 className="page-title">Fornecedores</h1>
          <p className="page-subtitle">
            Homologação de fornecedores, análise de performance e histórico transacional de compras
            em tempo real.
          </p>
        </div>
        <div className="page-actions">
          <button className="glass-btn secondary" onClick={() => setIsMapOpen(true)}>
            <Globe size={18} />
            MAPA DE REDE
          </button>
          {podeEscrever && (
            <button className="primary-btn" onClick={handleOpenCreate}>
              <Plus size={18} />
              NOVO FORNECEDOR
            </button>
          )}
        </div>
      </header>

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
                  icon={Building2}
                  color=""
                  periodLabel="Mês Atual"
                />
              ))
          : stats.map((stat, idx) => <TauzeStatCard key={idx} {...stat} />)}
      </div>

      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          <button
            className={`tauze-tab-item ${activeTab === 'HOMOLOGADO' ? 'active' : ''}`}
            onClick={() => setActiveTab('HOMOLOGADO')}
          >
            Ativos
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'PENDENTE' ? 'active' : ''}`}
            onClick={() => setActiveTab('PENDENTE')}
          >
            Inativos e bloqueados
          </button>
        </div>

        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Pesquisar por nome, categoria ou contato..."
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
                const menu = document.getElementById('export-menu-suppliers');
                if (menu) {
                  menu.classList.toggle('active');
                }
              }}
            >
              <FileText size={20} />
            </button>
            <div id="export-menu-suppliers" className="export-menu">
              <button
                onClick={() => {
                  handleExport('csv');
                  document.getElementById('export-menu-suppliers')?.classList.remove('active');
                }}
              >
                Excel (.CSV)
              </button>
              <button
                onClick={() => {
                  handleExport('excel');
                  document.getElementById('export-menu-suppliers')?.classList.remove('active');
                }}
              >
                Excel (.xlsx)
              </button>
              <button
                onClick={() => {
                  handleExport('pdf');
                  document.getElementById('export-menu-suppliers')?.classList.remove('active');
                }}
              >
                PDF
              </button>
            </div>
          </div>
        </div>
      </div>

      <SupplierFilterModal
        isOpen={showAdvancedFilters}
        onClose={() => setShowAdvancedFilters(false)}
        filters={filterValues}
        setFilters={setFilterValues}
      />

      <div className="management-content">
        {viewMode === 'list' ? (
          <ModernTable
            data={suppliers}
            columns={columns}
            loading={loading}
            hideHeader={true}
            totalCount={totalCount}
            currentPage={page}
            onPageChange={setPage}
            itemsPerPage={pageSize}
            emptyState={
              !searchTerm ? (
                <EmptyState
                  title={
                    activeTab === 'HOMOLOGADO'
                      ? 'Nenhum fornecedor homologado'
                      : 'Nenhum fornecedor pendente'
                  }
                  description={
                    activeTab === 'HOMOLOGADO'
                      ? 'Você não possui fornecedores ativos cadastrados nesta unidade.'
                      : 'Não há fornecedores com pendências de cadastro no momento.'
                  }
                  actionLabel="Novo Fornecedor"
                  onAction={podeEscrever ? handleOpenCreate : undefined}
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
            actions={(item) => (
              <div className="modern-actions">
                <button
                  className="action-dot info"
                  onClick={() => handleViewHistory(item)}
                  title="Dossiê"
                >
                  <History size={18} />
                </button>
                {botoesStatus(item, 'action-dot', 18)}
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
        ) : (
          <motion.div initial={{ opacity: 0 }} animate={{ opacity: 1 }} className="user-cards-grid">
            {suppliers.length === 0 ? (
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
                  {!searchTerm ? (
                    <Building2 size={22} style={{ color: 'hsl(var(--brand))' }} />
                  ) : (
                    <Search size={22} />
                  )}
                </div>
                <h3
                  style={{
                    fontSize: '14px',
                    fontWeight: 800,
                    color: 'hsl(var(--text-main))',
                    margin: 0,
                  }}
                >
                  {!searchTerm
                    ? activeTab === 'HOMOLOGADO'
                      ? 'Nenhum fornecedor homologado'
                      : 'Nenhum fornecedor pendente'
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
                  {!searchTerm
                    ? activeTab === 'HOMOLOGADO'
                      ? 'Você não possui fornecedores ativos cadastrados nesta unidade.'
                      : 'Não há fornecedores com pendências de cadastro no momento.'
                    : 'Sua busca não retornou resultados.'}
                </p>
                {!searchTerm && podeEscrever && (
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
                    <span>NOVO FORNECEDOR</span>
                  </button>
                )}
              </div>
            ) : (
              suppliers.map((sup) => (
                <motion.div
                  key={sup.id}
                  initial={{ opacity: 0, y: 10 }}
                  animate={{ opacity: 1, y: 0 }}
                  className={`user-card-premium ${sup.status === 'ATIVO' ? 'active' : ''}`}
                >
                  {/* LEFT — avatar + actions */}
                  <div className="card-left-section">
                    <div
                      className="card-avatar"
                      style={{
                        background: 'hsl(142 71% 45% / 0.08)',
                        color: '#16a34a',
                        border: '1.5px solid hsl(142 71% 45% / 0.2)',
                        borderRadius: '16px',
                        fontSize: '22px',
                      }}
                    >
                      {sup.nome?.charAt(0)?.toUpperCase() || 'F'}
                    </div>
                    <div className="card-bottom-actions">
                      <button
                        className="action-icon-btn info"
                        onClick={() => handleViewHistory(sup)}
                        title="Dossiê"
                      >
                        <History size={14} />
                      </button>
                      {botoesStatus(sup, 'action-icon-btn', 14)}
                      {podeEscrever && (
                        <button
                          className="action-icon-btn edit"
                          onClick={() => handleOpenEdit(sup)}
                          title="Editar"
                        >
                          <Edit3 size={14} />
                        </button>
                      )}
                      {podeExcluir && (
                        <button
                          className="action-icon-btn delete"
                          onClick={() => handleDelete(sup.id)}
                          title="Excluir"
                        >
                          <Trash2 size={14} />
                        </button>
                      )}
                    </div>
                  </div>

                  {/* RIGHT — content */}
                  <div className="card-main-content">
                    {/* Row 1: Name + status badge */}
                    <div
                      style={{
                        display: 'flex',
                        alignItems: 'flex-start',
                        justifyContent: 'space-between',
                        gap: '6px',
                        marginBottom: '2px',
                      }}
                    >
                      <h3
                        style={{
                          margin: 0,
                          fontSize: '13px',
                          fontWeight: 900,
                          color: 'hsl(var(--text-main))',
                          lineHeight: 1.3,
                          wordBreak: 'break-word',
                          flex: '1 1 auto',
                          minWidth: 0,
                        }}
                      >
                        {sup.nome}
                      </h3>
                      <span
                        style={{
                          fontSize: '9px',
                          fontWeight: 900,
                          padding: '3px 8px',
                          borderRadius: '20px',
                          textTransform: 'uppercase' as const,
                          letterSpacing: '0.05em',
                          flexShrink: 0,
                          background:
                            sup.status === 'ATIVO'
                              ? 'rgba(22,163,74,0.12)'
                              : 'rgba(234,179,8,0.12)',
                          color: sup.status === 'ATIVO' ? '#16a34a' : '#ca8a04',
                        }}
                      >
                        {sup.status || 'ATIVO'}
                      </span>
                    </div>

                    {/* Row 2: Category + CNPJ */}
                    <span
                      style={{
                        display: 'inline-block',
                        fontSize: '9px',
                        fontWeight: 800,
                        color: 'hsl(var(--text-muted))',
                        textTransform: 'uppercase' as const,
                        letterSpacing: '0.05em',
                        marginBottom: '10px',
                      }}
                    >
                      {sup.categoria || 'Geral'}
                      {sup.cnpj_cpf ? ` • ${sup.cnpj_cpf}` : ''}
                    </span>

                    {/* Row 3: Spend metric */}
                    <div
                      style={{
                        display: 'flex',
                        justifyContent: 'space-between',
                        alignItems: 'baseline',
                        marginBottom: '4px',
                      }}
                    >
                      <span
                        style={{
                          fontSize: '10px',
                          fontWeight: 800,
                          color: 'hsl(var(--text-muted))',
                          textTransform: 'uppercase' as const,
                          letterSpacing: '0.05em',
                        }}
                      >
                        VOLUME COMPRAS
                      </span>
                      <span style={{ fontSize: '15px', fontWeight: 900, color: '#059669' }}>
                        R$ {Number(sup.totalSpend || 0).toLocaleString('pt-BR')}
                      </span>
                      {sup.adiantamento > 0 && (
                        <span style={{ fontSize: '11px', opacity: 0.8 }}>
                          Adiantamento disponível: R${' '}
                          {Number(sup.adiantamento).toLocaleString('pt-BR')}
                        </span>
                      )}
                    </div>

                    {/* Spend bar */}
                    <div
                      style={{
                        height: '3px',
                        borderRadius: '99px',
                        background: 'hsl(var(--border))',
                        marginBottom: '8px',
                        overflow: 'hidden',
                      }}
                    >
                      <div
                        style={{
                          height: '100%',
                          borderRadius: '99px',
                          width: `${Math.min(100, (sup.totalSpend || 0) / 1000)}%`,
                          background: '#10b981',
                          transition: 'width 0.5s',
                        }}
                      />
                    </div>

                    {/* Footer: city + phone */}
                    <div
                      style={{
                        display: 'flex',
                        justifyContent: 'space-between',
                        alignItems: 'center',
                        borderTop: '1px dashed hsl(var(--border))',
                        paddingTop: '6px',
                        marginTop: '2px',
                      }}
                    >
                      <div
                        style={{
                          display: 'flex',
                          alignItems: 'center',
                          gap: '4px',
                          fontSize: '10px',
                          fontWeight: 700,
                          color: 'hsl(var(--text-muted))',
                        }}
                      >
                        <MapPin size={11} style={{ color: 'hsl(var(--brand))' }} />
                        <span>{sup.cidade ? `${sup.cidade}/${sup.estado}` : 'Sem endereço'}</span>
                      </div>
                      <div
                        style={{
                          display: 'flex',
                          alignItems: 'center',
                          gap: '4px',
                          fontSize: '10px',
                          fontWeight: 700,
                          color: 'hsl(var(--text-muted))',
                        }}
                      >
                        <Phone size={11} style={{ color: 'hsl(var(--brand))' }} />
                        <span>{sup.telefone || 'Sem telefone'}</span>
                      </div>
                    </div>
                  </div>
                </motion.div>
              ))
            )}
            {podeEscrever && (
              <button className="add-supplier-card-premium" onClick={handleOpenCreate}>
                <Plus size={32} />
                <span>NOVO FORNECEDOR</span>
              </button>
            )}
          </motion.div>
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

        .user-cards-grid {
          display: grid;
          grid-template-columns: repeat(3, 1fr);
          gap: 24px;
          padding: 8px;
        }

        @media (max-width: 1400px) {
          .user-cards-grid { grid-template-columns: repeat(2, 1fr); }
        }

        @media (max-width: 900px) {
          .user-cards-grid { grid-template-columns: 1fr; }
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
          box-shadow: var(--shadow-sm);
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

        .user-card-premium:hover {
          transform: translateY(-6px);
          box-shadow: var(--shadow-xl);
          border-color: hsl(var(--brand) / 0.4);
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

        .add-supplier-card-premium {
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

        .add-supplier-card-premium:hover {
          border-color: #10b981;
          color: #10b981;
          background: rgba(16, 185, 129, 0.02);
        }

        .add-supplier-card-premium span { font-size: 11px; font-weight: 900; letter-spacing: 0.05em; }

        [data-theme='dark'] .add-supplier-card-premium {
          background: hsl(var(--bg-main)) !important;
          border-color: hsl(var(--border)) !important;
          color: hsl(var(--text-main)) !important;
        }
      `}</style>

      <SupplierForm
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        onSubmit={handleSubmit}
        initialData={selectedSupplier}
        mostrarDadosBancarios={podeVerBanco}
        loading={isSubmitting}
      />

      <HistoryModal
        isOpen={isHistoryModalOpen}
        onClose={() => setIsHistoryModalOpen(false)}
        title="Dossiê do Parceiro"
        subtitle="Rastreabilidade completa de compras e atividades"
        items={historyItems}
        loading={historyLoading}
      />

      <Suspense fallback={<MapLoading />}>
        <SupplierNetworkMapModal
          isOpen={isMapOpen}
          onClose={() => setIsMapOpen(false)}
          suppliers={suppliers}
        />
      </Suspense>

      {mudancaStatus && (
        <div
          role="dialog"
          aria-modal="true"
          style={{
            position: 'fixed',
            inset: 0,
            background: 'rgba(15, 23, 42, 0.45)',
            zIndex: 1000,
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            padding: '16px',
          }}
          onClick={() => setMudancaStatus(null)}
        >
          <div
            onClick={(e) => e.stopPropagation()}
            style={{
              background: 'hsl(var(--bg-card))',
              borderRadius: '20px',
              padding: '24px',
              width: 'min(460px, 100%)',
              boxShadow: '0 20px 60px rgba(0,0,0,0.25)',
              display: 'flex',
              flexDirection: 'column',
              gap: '14px',
            }}
          >
            <h3 style={{ margin: 0, fontSize: '16px', fontWeight: 800 }}>
              {mudancaStatus.novo === 'ATIVO'
                ? 'Reativar fornecedor'
                : mudancaStatus.novo === 'BLOQUEADO'
                  ? 'Bloquear fornecedor'
                  : 'Inativar fornecedor'}
            </h3>
            <p style={{ margin: 0, fontSize: '13px', color: 'hsl(var(--text-muted))' }}>
              {mudancaStatus.sup.nome}
              {mudancaStatus.novo === 'ATIVO'
                ? ' voltará a aparecer nas cotações, pedidos e notas.'
                : mudancaStatus.novo === 'BLOQUEADO'
                  ? ' não poderá ser contratado nem receber novos pedidos.'
                  : ' deixará de aparecer nas novas cotações, pedidos e notas. O histórico é mantido.'}
            </p>
            {mudancaStatus.novo !== 'ATIVO' && (
              <textarea
                className="tauze-input"
                rows={3}
                placeholder="Motivo (obrigatório)"
                value={motivoStatus}
                onChange={(e) => setMotivoStatus(e.target.value)}
                style={{ height: 'auto', padding: '10px 14px' }}
              />
            )}
            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: '10px' }}>
              <button
                type="button"
                className="glass-btn secondary"
                onClick={() => setMudancaStatus(null)}
              >
                Voltar
              </button>
              <button
                type="button"
                className="primary-btn"
                disabled={statusMutation.isPending}
                onClick={confirmarStatus}
                style={mudancaStatus.novo === 'BLOQUEADO' ? { background: '#ef4444' } : undefined}
              >
                Confirmar
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
