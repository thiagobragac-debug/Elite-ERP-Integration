import { CartoesCarregando } from '../../components/Feedback/CartoesCarregando';
import { decimal } from '../../utils/format';
import React, { useState, useEffect, lazy, Suspense } from 'react';
import { confirmar } from '../../lib/dialogos';
import { usePersistentState } from '../../hooks/usePersistentState';

import { useSearchParams } from 'react-router-dom';
import {
  Building2,
  Plus,
  Search,
  Phone,
  MapPin,
  Star,
  TrendingUp,
  History,
  PauseCircle,
  PlayCircle,
  Ban,
  Trash2,
  Edit3,
  Globe,
  FileText,
  Filter,
  LayoutGrid,
  List as ListIcon,
  AlertCircle,
} from 'lucide-react';
import { motion } from 'framer-motion';
import { acharMesmoDocumento, padraoDocumento } from './utils/documento';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { SupplierForm } from '../../components/Forms/SupplierForm';
import { HistoryModal } from '../../components/Modals/HistoryModal';
import { atualizarCadastro } from '../../lib/cadastrosAtualizados';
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
import { historicoNoFimDoMes, historicoPorMes, somar } from '../../utils/historicoMensal';
import { lerTudo } from '../../utils/supabasePaging';
import { filtrarFornecedores, TETO_VOLUME } from './utils/filtrosCompras';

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
    maxSpend: TETO_VOLUME,
  });

  // Página do modo lista (o modo cartões mostra todos do filtro)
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

  const mudarAba = (aba: string) => {
    setActiveTab(aba);
    setPage(1);
    // as categorias do filtro são as da aba: uma da outra aba ficaria valendo sem aparecer
    setFilterValues((v) => ({ ...v, status: 'all', categories: [] }));
  };
  // Situação escolhida no filtro leva para a aba onde ela existe (antes a lista ficava vazia).
  const mudarFiltros = (v: typeof filterValues) => {
    setPage(1);
    const mudaDeAba = v.status !== 'all' && (v.status === 'ATIVO') !== (activeTab === 'HOMOLOGADO');
    setFilterValues(mudaDeAba ? { ...v, categories: [] } : v);
    if (mudaDeAba) {
      setActiveTab(v.status === 'ATIVO' ? 'HOMOLOGADO' : 'PENDENTE');
    }
  };

  // React Query Fetch: todos da aba. Categoria e volume comprado não são colunas do cadastro, por
  // isso a busca e os filtros são aplicados aqui, sobre a lista inteira.
  const { data: todos = [], isLoading: loading } = useQuery({
    queryKey: ['purchasing_suppliers', activeFarmId, activeTenantId, isGlobalMode, activeTab],
    queryFn: async () => {
      let query = supabase
        .from('parceiros')
        .select('*, categoria_rel:categorias_sistema!parceiros_categoria_id_fkey(nome)')
        .eq('tenant_id', activeTenantId)
        .eq('is_supplier', true);
      query =
        activeTab === 'HOMOLOGADO' ? query.eq('status', 'ATIVO') : query.neq('status', 'ATIVO');

      const { data: supplierData, error } = await lerTudo<any>(
        query.order('nome', { ascending: true }).order('id')
      );
      if (error) {
        throw error;
      }

      const { data: purchaseData, error: erroNotas } = await lerTudo<any>(
        supabase
          .from('notas_entrada')
          .select('fornecedor_id, valor_total, data_emissao, created_at')
          .eq('tenant_id', activeTenantId)
          .not('fornecedor_id', 'is', null)
          .order('id')
      );
      if (erroNotas) {
        throw erroNotas;
      }

      // Adiantamentos pagos ainda não compensados (crédito junto ao fornecedor). Erro não derruba a tela.
      const adiantMap: Record<string, number> = {};
      const { data: ad } = await lerTudo<any>(
        supabase
          .from('adiantamentos')
          .select('parceiro_id, valor, valor_utilizado')
          .eq('tenant_id', activeTenantId)
          .eq('tipo', 'FORNECEDOR')
          .eq('status', 'ABERTO')
          .order('id')
      );
      (ad || []).forEach((a: any) => {
        adiantMap[a.parceiro_id] =
          (adiantMap[a.parceiro_id] || 0) + Number(a.valor || 0) - Number(a.valor_utilizado || 0);
      });

      const spendMap: Record<string, number> = {};
      const comprasMap: Record<string, any[]> = {};
      purchaseData.forEach((n: any) => {
        const fid = n.fornecedor_id;
        spendMap[fid] = (spendMap[fid] || 0) + Number(n.valor_total);
        (comprasMap[fid] ||= []).push(n);
      });

      return supplierData.map((s: any) => ({
        ...s,
        categoria: s.categoria_rel?.nome || '',
        categoria_nome: s.categoria_rel?.nome || '',
        totalSpend: spendMap[s.id] || 0,
        compras: comprasMap[s.id] || [],
        adiantamento: adiantMap[s.id] || 0,
      }));
    },
    enabled: isReady,
  });

  const filtrados = filtrarFornecedores(todos, { ...filterValues, busca: debouncedSearch });
  const categorias = [
    ...new Set(todos.map((s: any) => s.categoria).filter(Boolean)),
  ].sort() as string[];
  const semFiltro =
    !searchTerm &&
    filterValues.status === 'all' &&
    filterValues.categories.length === 0 &&
    filterValues.maxSpend >= TETO_VOLUME;

  // Cartões: todos os fornecedores do filtro, não só os da página.
  const totalSpend = filtrados.reduce((acc: number, x: any) => acc + (x.totalSpend || 0), 0);
  const maior = filtrados.reduce((m: number, x: any) => Math.max(m, x.totalSpend || 0), 0);
  const concentracao = totalSpend > 0 ? (maior / totalSpend) * 100 : 0;
  const comprasPorMes = (calcular: (doMes: any[]) => number | null) =>
    historicoPorMes(
      filtrados.flatMap((s: any) => s.compras),
      (n: any) => n.data_emissao || n.created_at,
      calcular
    );
  const stats = [
    {
      label: activeTab === 'HOMOLOGADO' ? 'Fornecedores Ativos' : 'Inativos e Bloqueados',
      value: filtrados.length,
      icon: Building2,
      color: '#10b981',
      progress: 100,
      change: 'Cadastros',
      sparkline: historicoNoFimDoMes(
        filtrados,
        (s: any) => s.created_at,
        null,
        (lista) => lista.length
      ),
      periodLabel: 'Mês a mês',
    },
    {
      label: 'Volume de Compras',
      value: totalSpend > 0 ? `R$ ${decimal(totalSpend / 1000, 1)}k` : '---',
      icon: TrendingUp,
      color: '#3b82f6',
      progress: totalSpend > 0 ? 100 : 0,
      change: 'Soma das compras',
      sparkline: comprasPorMes((doMes) => somar(doMes, (n) => n.valor_total)),
      periodLabel: 'Mês a mês',
    },
    {
      label: 'Risco Concentração',
      value: totalSpend > 0 ? `${decimal(concentracao, 1)}%` : '---',
      icon: AlertCircle,
      color: '#f59e0b',
      progress: concentracao,
      change: 'No maior fornecedor',
      sparkline: comprasPorMes((doMes) => {
        const porFornecedor: Record<string, number> = {};
        doMes.forEach((n) => {
          porFornecedor[n.fornecedor_id] =
            (porFornecedor[n.fornecedor_id] || 0) + Number(n.valor_total || 0);
        });
        const total = somar(doMes, (n) => n.valor_total);
        return total > 0 ? (Math.max(...Object.values(porFornecedor)) / total) * 100 : null;
      }),
      periodLabel: 'Mês a mês',
    },
    {
      label: 'Avaliação da Rede',
      value: 'Sem avaliação',
      icon: Star,
      color: '#166534',
      progress: 0,
      change: 'Ainda não há avaliações',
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
          const { data: candidatos, error: eDoc } = await supabase
            .from('parceiros')
            .select('id, nome, is_supplier, is_customer, cnpj_cpf')
            .eq('tenant_id', activeTenantId)
            .ilike('cnpj_cpf', padraoDocumento(formData.cnpj));
          if (eDoc) {
            throw eDoc;
          }
          const existing = acharMesmoDocumento(candidatos || [], formData.cnpj);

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
            if (!(await confirmar(aviso))) {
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
      atualizarCadastro(queryClient, 'parceiros');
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
      atualizarCadastro(queryClient, 'parceiros');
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
      atualizarCadastro(queryClient, 'parceiros');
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
    // A mesma lista da tela, com todas as páginas.
    const exportData = filtrados.map((item: any) => ({
      Nome: item.nome,
      Documento: item.cnpj_cpf || '-',
      Categoria: item.categoria,
      Email: item.email || '-',
      Telefone: item.telefone || '-',
      Cidade: item.cidade || '-',
      Estado: item.estado || '-',
      Gasto_Total: item.totalSpend || 0,
      Adiantamento_Disponivel: item.adiantamento || 0,

      Status: item.status,
    }));

    if (format === 'csv') {
      exportToCSV(exportData, 'fornecedores');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'fornecedores');
    } else if (format === 'pdf') {
      exportToPDF(exportData, 'fornecedores', 'Relatório de Fornecedores');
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

      const sup = todos.find((s: any) => s.id === historySupplierId);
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
      header: 'CNPJ / CPF',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span style={{ fontSize: '12px', fontWeight: 600, color: 'hsl(var(--text-main))' }}>
            {item.cnpj_cpf || 'Sem documento'}
          </span>
          <span
            className="sub-meta"
            style={{
              color: '#94a3b8',
              fontSize: '9px',
              fontWeight: 700,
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
          <span style={{ fontSize: '12px', fontWeight: 600, color: 'hsl(var(--text-main))' }}>
            {item.categoria}
          </span>
          <span
            className="sub-meta"
            style={{
              color: '#94a3b8',
              fontSize: '9px',
              fontWeight: 700,
            }}
          >
            Insumos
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
              color: 'hsl(var(--text-muted))',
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
              Selecione uma fazenda no menu lateral ou escolha “Todas as fazendas” para gerenciar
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
            MAPA de rede
          </button>
          {podeEscrever && (
            <button className="primary-btn" onClick={handleOpenCreate}>
              <Plus size={18} />
              Novo fornecedor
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
            onClick={() => mudarAba('HOMOLOGADO')}
          >
            Ativos
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'PENDENTE' ? 'active' : ''}`}
            onClick={() => mudarAba('PENDENTE')}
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
            onChange={(e) => {
              setSearchTerm(e.target.value);
              setPage(1);
            }}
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
        setFilters={mudarFiltros}
        categorias={categorias}
      />

      <div className="management-content">
        {viewMode === 'list' ? (
          <ModernTable
            data={filtrados.slice((page - 1) * pageSize, page * pageSize)}
            columns={columns}
            loading={loading}
            hideHeader={true}
            totalCount={filtrados.length}
            currentPage={page}
            onPageChange={setPage}
            itemsPerPage={pageSize}
            emptyState={
              semFiltro ? (
                <EmptyState
                  title={
                    activeTab === 'HOMOLOGADO'
                      ? 'Nenhum fornecedor ativo'
                      : 'Nenhum fornecedor inativo'
                  }
                  description={
                    activeTab === 'HOMOLOGADO'
                      ? 'Você não possui fornecedores ativos cadastrados nesta unidade.'
                      : 'Não há fornecedor inativo ou bloqueado.'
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
          <motion.div initial={{ opacity: 0 }} animate={{ opacity: 1 }} className="cartoes-lista">
            {loading ? (
              <CartoesCarregando />
            ) : filtrados.length === 0 ? (
              <div className="cartao-lista vazio">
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
                  {semFiltro ? (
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
                  {semFiltro
                    ? activeTab === 'HOMOLOGADO'
                      ? 'Nenhum fornecedor ativo'
                      : 'Nenhum fornecedor inativo'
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
                  {semFiltro
                    ? activeTab === 'HOMOLOGADO'
                      ? 'Você não possui fornecedores ativos cadastrados nesta unidade.'
                      : 'Não há fornecedor inativo ou bloqueado.'
                    : 'Sua busca não retornou resultados.'}
                </p>
                {semFiltro && podeEscrever && (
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
                    <span>Novo fornecedor</span>
                  </button>
                )}
              </div>
            ) : (
              filtrados.map((sup: any) => (
                <motion.div
                  key={sup.id}
                  initial={{ opacity: 0, y: 10 }}
                  animate={{ opacity: 1, y: 0 }}
                  className={`cartao-lista ${sup.status === 'ATIVO' ? 'active' : ''}`}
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
                        title={sup.nome}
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
                        }}
                      >
                        Volume compras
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
              <button className="cartao-novo" onClick={handleOpenCreate}>
                <Plus size={32} />
                <span>Novo fornecedor</span>
              </button>
            )}
          </motion.div>
        )}
      </div>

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
          suppliers={filtrados}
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
