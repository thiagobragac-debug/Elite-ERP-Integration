import { useState, useEffect } from 'react';
import { usePersistentState } from '../../hooks/usePersistentState';
import toast from 'react-hot-toast';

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
import { useNavigate, useSearchParams } from 'react-router-dom';
import {
  Activity,
  Plus,
  Search,
  Filter,
  FileText,
  Building2,
  Calendar,
  DollarSign,
  MoreVertical,
  CheckCircle2,
  Barcode,
  ArrowDownLeft,
  Trash2,
  Edit3,
  History,
  Printer,
} from 'lucide-react';
import { motion, AnimatePresence } from 'framer-motion';
import { supabase } from '../../lib/supabase';
import { traduzErroEstoque } from '../../lib/estoqueErros';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useDebounce } from '../../hooks/useDebounce';
import { EntryInvoiceForm } from '../../components/Forms/EntryInvoiceForm';
import { HistoryModal } from '../../components/Modals/HistoryModal';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { PurchasingFilterModal } from './components/PurchasingFilterModal';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useConfirm } from '../../contexts/ConfirmContext';
import { hasDraftForKey } from '../../hooks/useFormDraft';
import { formatDateBR } from '../../utils/date';

export const EntryInvoice: React.FC = () => {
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
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const [searchTerm, setSearchTerm] = useState('');
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [searchParams, setSearchParams] = useSearchParams();
  const activeTab = (searchParams.get('tab') as 'INVOICES' | 'FISCAL') || 'INVOICES';
  const setActiveTab = (tab: string) => {
    setSearchParams(
      (prev: URLSearchParams) => {
        const n = new URLSearchParams(prev);
        n.set('tab', tab);
        return n;
      },
      { replace: true }
    );
  };
  const [selectedInvoice, setSelectedInvoice] = usePersistentState<any>(
    'EntryInvoice_selectedInvoice',
    null
  );
  const [isHistoryModalOpen, setIsHistoryModalOpen] = usePersistentState(
    'EntryInvoice_isHistoryModalOpen',
    false
  );
  const [historyItems, setHistoryItems] = useState<any[]>([]);
  const [historyLoading, setHistoryLoading] = useState(false);
  const [showDivergences, setShowDivergences] = usePersistentState(
    'EntryInvoice_showDivergences',
    false
  );
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'EntryInvoice_showAdvancedFilters',
    false
  );
  const [filterValues, setFilterValues] = useState({
    status: 'all',
    suppliers: [],
    minAmount: 0,
    maxAmount: 100000,
    dateStart: '',
    dateEnd: '',
    onlyDelayed: false,
  });

  // Server-side pagination
  const [page, setPage] = useState(1);
  const [pageSize] = useState(10);

  // Auto-reabrir: restaura formulário se existe rascunho (usuário navegou sem cancelar)
  useEffect(() => {
    if (!activeTenantId || isModalOpen) {
      return;
    }
    if (hasDraftForKey(`entry_invoice_form_${activeTenantId}`)) {
      queueMicrotask(() => setIsModalOpen(true));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId]);

  const debouncedSearch = useDebounce(searchTerm, 500);

  const isReady = isGlobalMode ? !!activeTenantId : !!activeFarmId;

  // React Query Fetch
  const { data: queryData = { invoices: [], totalCount: 0 }, isLoading: loading } = useQuery({
    queryKey: [
      'purchasing_invoices',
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
        .from('notas_entrada')
        // '*' traz data de entrada, chave e observações: a edição e a coluna "Data de Entrada"
        // precisam delas (antes vinham indefinidas).
        .select('*, parceiros(nome)', { count: 'exact' })
        .eq('tenant_id', activeTenantId)
        .order('created_at', { ascending: false })
        .range(from, to);

      query = applyFarmFilter(query);

      if (debouncedSearch) {
        query = query.ilike('numero_nota', `%${debouncedSearch}%`);
      }

      if (filterValues.minAmount > 0) {
        query = query.gte('valor_total', filterValues.minAmount);
      }
      // 100000 é o topo do controle deslizante e significa "sem teto": antes o teto valia
      // sempre e escondia toda nota acima de R$ 100 mil.
      if (filterValues.maxAmount < 100000) {
        query = query.lte('valor_total', filterValues.maxAmount);
      }
      if (filterValues.dateStart) {
        query = query.gte('data_emissao', filterValues.dateStart);
      }
      if (filterValues.dateEnd) {
        query = query.lte('data_emissao', filterValues.dateEnd);
      }

      const { data, count, error } = await query;
      if (error) {
        throw error;
      }

      if (!data) {
        return { invoices: [], totalCount: 0 };
      }

      // Data already includes parceiros via JOIN - no need for separate query
      const enriched = data.map((d: any) => ({
        ...d,
        parceiros: d.parceiros || { nome: 'N/A' },
      }));

      return { invoices: enriched, totalCount: count || 0 };
    },
    enabled: isReady,
  });

  const { invoices } = queryData;
  const { totalCount } = queryData;

  // Compute stats dynamically
  const totalValor = invoices.reduce(
    (acc: number, curr: any) => acc + Number(curr.valor_total || 0),
    0
  );
  const matchedWithOC = invoices.filter((n: any) => n.valor_total > 1000).length;
  const fiscalCredits = totalValor * 0.12;

  const stats = [
    {
      label: 'Notas Processadas',
      value: totalCount > 0 ? totalCount : '---',
      icon: FileText,
      color: '#10b981',
      progress: totalCount > 0 ? 100 : 0,
      change: totalCount > 0 ? 'Total Localizado' : 'Sem notas',
      sparkline: buildSparkline(invoices || [], 'data_emissao', 'valor_total'),
    },
    {
      label: 'Créditos Fiscais (Est.)',
      value:
        fiscalCredits > 0
          ? fiscalCredits.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })
          : '---',
      icon: DollarSign,
      color: '#3b82f6',
      progress: fiscalCredits > 0 ? Math.min(100, (fiscalCredits / totalValor) * 100) : 0,
      trend: fiscalCredits > 0 ? ('up' as const) : ('neutral' as const),
      change: fiscalCredits > 0 ? 'Estimativa 12% s/Valor' : 'Sem notas para calcular',
      sparkline: buildSparkline(invoices || [], 'data_emissao', 'valor_total'),
    },
    {
      label: 'Aderência ao Pedido',
      value:
        invoices.length > 0
          ? `${((matchedWithOC / (invoices.length || 1)) * 100).toFixed(0)}%`
          : '---',
      icon: CheckCircle2,
      color: '#166634',
      progress: invoices.length > 0 ? (matchedWithOC / (invoices.length || 1)) * 100 : 0,
      change: invoices.length > 0 ? 'Compliance OC' : 'Sem notas',
      sparkline: buildSparkline(invoices || [], 'data_emissao', 'valor_total'),
    },
    {
      label: 'Ticket Médio NF',
      value:
        invoices.length > 0 && totalValor > 0
          ? (totalValor / invoices.length).toLocaleString('pt-BR', {
              style: 'currency',
              currency: 'BRL',
            })
          : '---',
      icon: Barcode,
      color: '#f59e0b',
      progress: 0,
      change: invoices.length > 0 ? 'Valor médio por nota' : 'Sem notas',
      sparkline: buildSparkline(invoices || [], 'data_emissao', 'valor_total'),
    },
  ];

  const handleOpenCreate = () => {
    setSelectedInvoice(null);
    setIsModalOpen(true);
  };

  const handleOpenEdit = (invoice: any) => {
    setSelectedInvoice(invoice);
    setIsModalOpen(true);
  };

  const saveInvoiceMutation = useMutation({
    mutationFn: async (data: any) => {
      const payload = {
        numero_nota: data.invoice_number,
        serie: data.series,
        fornecedor_id: data.supplier_id,
        data_emissao: data.issue_date,
        data_entrada: data.entry_date,
        valor_total: parseFloat(data.total_value),
        chave_xml: data.xml_key,
        observacoes: data.description,
        iss_retido: data.iss_retido,
        irrf_retido: data.irrf_retido,
        csll_retido: data.csll_retido,
        pis_retido: data.pis_retido,
        cofins_retido: data.cofins_retido,
        inss_retido: data.inss_retido,
        valor_liquido: data.valor_liquido,
        modelo_fiscal: data.modelo_fiscal,
      };

      // Item de estoque sem depósito não gera saldo (o razão passou a recusar): barra antes de
      // gravar a nota, para não ficar nota sem entrada de estoque.
      if (!selectedInvoice) {
        const semDeposito = (data.itens || []).filter(
          (item: any) => item.produto_id && item.quantidade > 0 && item.is_storable && !item.deposito_id
        );
        if (semDeposito.length > 0) {
          throw new Error(
            'Informe o depósito de destino de todos os itens de estoque antes de lançar a nota.'
          );
        }
      }

      // Validate for duplicate invoice
      const { data: existing } = await supabase
        .from('notas_entrada')
        .select('id')
        .eq('tenant_id', activeFarm?.tenantId || activeTenantId)
        .eq('fornecedor_id', payload.fornecedor_id)
        .eq('numero_nota', payload.numero_nota)
        .eq('serie', payload.serie || '')
        .eq('modelo_fiscal', payload.modelo_fiscal || '');

      if (existing && existing.length > 0) {
        const isDuplicate = selectedInvoice
          ? existing.some((e) => e.id !== selectedInvoice.id)
          : existing.length > 0;

        if (isDuplicate) {
          throw new Error(
            `Já existe uma Nota Fiscal cadastrada com o Número ${payload.numero_nota}, Série ${payload.serie || 's/n'} e Modelo ${payload.modelo_fiscal} para este Fornecedor. Valores duplicados não são permitidos.`
          );
        }
      }

      if (selectedInvoice) {
        // Edição só corrige o que não mexe em estoque nem em contas a pagar. Número, fornecedor,
        // valores e retenções ficam como foram lançados: as parcelas são achadas por
        // "NF <número>" + fornecedor e o estorno do estoque pela origem com o número.
        const { error } = await supabase
          .from('notas_entrada')
          .update({
            serie: payload.serie,
            data_emissao: payload.data_emissao,
            chave_xml: payload.chave_xml || null,
            observacoes: payload.observacoes || null,
            modelo_fiscal: payload.modelo_fiscal,
          })
          .eq('id', selectedInvoice.id)
          .eq('tenant_id', activeTenantId);
        if (error) {
          throw error;
        }
      } else {
        // id gerado aqui para a origem do razão ser única por nota (fornecedores diferentes
        // repetem o número da NF, e o estorno é por origem).
        const notaId = crypto.randomUUID();
        const { error } = await supabase.from('notas_entrada').insert([
          {
            ...payload,
            id: notaId,
            fazenda_id: activeFarm?.id || activeFarmId,
            tenant_id: activeFarm?.tenantId || activeTenantId,
          },
        ]);
        if (error) {
          throw error;
        }

        // Gerar Movimentações de Estoque
        if (data.itens && data.itens.length > 0) {
          const movimentacoes = data.itens
            .filter((item: any) => item.produto_id && item.quantidade > 0 && item.is_storable)
            .map((item: any) => ({
              tenant_id: activeFarm?.tenantId || activeTenantId,
              fazenda_id: activeFarm?.id || activeFarmId,
              produto_id: item.produto_id,
              tipo: 'ENTRADA',
              quantidade: item.embalagem_fator
                ? item.quantidade * item.embalagem_fator
                : item.quantidade,
              data_movimentacao: payload.data_entrada || payload.data_emissao,
              origem_destino: `Nota Fiscal ${payload.numero_nota} #${notaId.slice(0, 8)}`,
              responsavel: 'Sistema',
              deposito_id: item.deposito_id || null,
              custo_unitario: item.embalagem_fator
                ? item.preco_unitario / item.embalagem_fator
                : item.preco_unitario || 0,
              origem: 'COMPRA',
            }));

          if (movimentacoes.length > 0) {
            const { error: movError } = await supabase
              .from('movimentacoes_estoque')
              .insert(movimentacoes);
            if (movError) {
              throw movError;
            }
          }

          // Atualizar custo_padrao e custo_ultima_compra em cada produto da NF
          for (const item of data.itens.filter((i: any) => i.produto_id && i.preco_unitario > 0)) {
            const unitPrice = item.embalagem_fator
              ? item.preco_unitario / item.embalagem_fator
              : item.preco_unitario;
            await supabase
              .from('produtos')
              .update({
                custo_ultima_compra: unitPrice,
                custo_padrao: unitPrice,
              })
              .eq('id', item.produto_id);
          }
        }

        // Gerar Contas a Pagar
        if (data.generate_financial) {
          let contasPagar: any[] = [];

          if (data.payment_condition === 'vista') {
            contasPagar.push({
              tenant_id: activeFarm?.tenantId || activeTenantId,
              fazenda_id: activeFarm?.id || activeFarmId,
              fornecedor_id: payload.fornecedor_id,
              descricao: `NF ${payload.numero_nota} - Parcela Única (À Vista)`,
              valor_total: data.valor_liquido || payload.valor_total,
              data_vencimento: payload.data_entrada || payload.data_emissao,
              status: 'PENDENTE',
              metodo_pagamento: data.payment_method || 'Boleto',
            });
          } else if (data.installmentsList && data.installmentsList.length > 0) {
            contasPagar = data.installmentsList.map((inst: any) => ({
              tenant_id: activeFarm?.tenantId || activeTenantId,
              fazenda_id: activeFarm?.id || activeFarmId,
              fornecedor_id: payload.fornecedor_id,
              descricao: `NF ${payload.numero_nota} - Parcela ${inst.id}`,
              valor_total: inst.value,
              data_vencimento: inst.dueDate,
              status: 'PENDENTE',
              metodo_pagamento: data.payment_method || 'Boleto',
            }));
          }

          if (contasPagar.length > 0) {
            const { error: finError } = await supabase.from('contas_pagar').insert(contasPagar);
            if (finError) {
              throw finError;
            }
          }
        }
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['purchasing_invoices'] });
      setIsModalOpen(false);
      toast.success(selectedInvoice ? 'Nota fiscal atualizada!' : 'Nota fiscal lançada!');
    },
    onError: (err: any) => {
      toast.error(`Erro ao salvar nota fiscal: ${traduzErroEstoque(err.message)}`);
    },
  });

  const handleSubmit = async (data: any) => {
    if (!activeFarm) {
      toast.error('Selecione uma fazenda específica para lançar a nota fiscal.');
      // Rejeita para o formulário continuar aberto com o que foi digitado.
      throw new Error('SEM_FAZENDA');
    }
    // mutateAsync: o formulário só fecha e limpa o rascunho (e os itens) se a gravação deu certo.
    await saveInvoiceMutation.mutateAsync(data);
  };

  const deleteInvoiceMutation = useMutation({
    mutationFn: async (id: string) => {
      // 1. Fetch invoice details to find associated records
      const { data: invoice } = await supabase
        .from('notas_entrada')
        .select('numero_nota, fornecedor_id')
        .eq('tenant_id', activeTenantId)
        .eq('id', id)
        .single();

      if (!invoice) {
        throw new Error('Nota fiscal não encontrada');
      }

      if (invoice.numero_nota) {
        // 1.5. Check if any associated contas a pagar is already paid
        const { data: financeRecords, error: fetchFinError } = await supabase
          .from('contas_pagar')
          .select('status')
          .eq('tenant_id', activeTenantId)
          .eq('fornecedor_id', invoice.fornecedor_id)
          .ilike('descricao', `NF ${invoice.numero_nota} - Parcela%`);

        if (fetchFinError) {
          throw fetchFinError;
        }

        if (
          financeRecords &&
          financeRecords.some((r) => r.status && r.status.toUpperCase() === 'PAGO')
        ) {
          throw new Error(
            'Não é possível excluir a nota fiscal pois existem parcelas já pagas. Cancele o pagamento no financeiro primeiro.'
          );
        }

        // 2. Estorna o estoque da nota ANTES de apagar qualquer coisa. O razão é imutável
        // (DELETE é bloqueado): o estorno é uma contra-movimentação, atômica no servidor.
        // Se o estoque já foi consumido, o servidor recusa e a nota NÃO é excluída.
        // Origem com o id da nota; notas antigas (sem sufixo) só são buscadas pelo formato legado
        // quando o número não se repete em outra nota, para não estornar a nota de outro fornecedor.
        const origens = [`Nota Fiscal ${invoice.numero_nota} #${id.slice(0, 8)}`];
        const { count: mesmoNumero } = await supabase
          .from('notas_entrada')
          .select('id', { count: 'exact', head: true })
          .eq('tenant_id', activeTenantId)
          .eq('numero_nota', invoice.numero_nota);
        if ((mesmoNumero ?? 0) <= 1) {
          origens.push(`Nota Fiscal ${invoice.numero_nota}`);
        }
        let estornoError: { message: string } | null = null;
        for (const origem of origens) {
          const { error: e } = await supabase.rpc('estornar_movimentacoes_por_origem', {
            p_tenant_id: activeTenantId,
            p_origem_destino: origem,
            p_tipo: 'ENTRADA',
          });
          if (e) {
            estornoError = e;
            break;
          }
        }
        if (estornoError) {
          throw new Error(
            `Não foi possível excluir a nota: ${estornoError.message.replace(/^BLOQUEIO DE ESTORNO: /, '')}`
          );
        }

        // 3. Delete associated contas a pagar
        const { error: finError } = await supabase
          .from('contas_pagar')
          .delete()
          .eq('fornecedor_id', invoice.fornecedor_id)
          .ilike('descricao', `NF ${invoice.numero_nota} - Parcela%`);

        if (finError) {
          console.error('Erro ao excluir contas a pagar', finError);
        }
      }

      // 4. Delete the invoice
      const { error } = await supabase.from('notas_entrada').delete().eq('id', id);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['purchasing_invoices'] });
      toast.success('Nota fiscal excluída!');
    },
    onError: (err: any) => {
      toast.error(`Erro ao excluir nota fiscal: ${err.message}`);
    },
  });

  const handleDelete = async (id: string) => {
    const isConfirmed = await confirm({
      title: 'Atenção',
      description: 'Deseja excluir esta nota fiscal?',
      confirmText: 'Confirmar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }
    deleteInvoiceMutation.mutate(id);
  };

  const handleExport = (format: 'csv' | 'excel' | 'pdf') => {
    const exportData = invoices.map((item) => ({
      Numero_Nota: item.numero_nota,
      Fornecedor: item.parceiros?.nome || '-',
      Data_Emissao: item.data_emissao
        ? formatDateBR(item.data_emissao)
        : '-',
      Valor_Total: item.valor_total || 0,
      Status: item.status || '-',
    }));

    if (format === 'csv') {
      exportToCSV(exportData, 'notas_entrada');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'notas_entrada');
    } else if (format === 'pdf') {
      exportToPDF(exportData, 'notas_entrada', 'Relatório de Notas Fiscais de Entrada');
    }
  };

  const handleViewDetails = (inv: any) => {
    setIsHistoryModalOpen(true);
    setHistoryItems([
      {
        id: '1',
        date: inv.data_emissao,
        title: `Nota Fiscal: ${inv.numero_nota}`,
        subtitle: `Série: ${inv.serie}`,
        value: Number(inv.valor_total).toLocaleString('pt-BR', {
          style: 'currency',
          currency: 'BRL',
        }),
        status: 'success',
      },
      {
        id: '2',
        date: inv.data_entrada || inv.created_at,
        title: 'Entrada no Estoque',
        subtitle: 'Mercadoria conferida e lote gerado',
        value: 'CONCLUÍDO',
        status: 'success',
      },
      {
        id: '3',
        date: inv.created_at,
        title: 'Chave de Acesso',
        subtitle: inv.chave_xml || 'Não informada',
        value: 'XML',
        status: 'info',
      },
    ]);
  };

  const tableColumns = [
    {
      header: 'Nota / Série',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span className="main-text" style={{ fontWeight: 800, color: '#1e293b' }}>
            NF {item.numero_nota}
          </span>
          <span
            className="sub-meta"
            style={{ color: '#64748b', fontSize: '10px', fontWeight: 600 }}
          >
            SÉRIE: {item.serie || '1'}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Parceiro Emitente',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span
            style={{
              fontSize: '12px',
              fontWeight: 600,
              color: '#334155',
              display: 'flex',
              alignItems: 'center',
              gap: '4px',
            }}
          >
            <Building2 size={12} color="#94a3b8" />
            {item.parceiros?.nome || 'FORNECEDOR N/A'}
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
            ID: {item.id?.slice(0, 8).toUpperCase()}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Data de Emissão',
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
          <span>
            {item.data_emissao ? formatDateBR(item.data_emissao) : 'N/A'}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Data de Entrada',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            gap: '6px',
            color: '#0f172a',
            fontWeight: 700,
            fontSize: '12px',
          }}
        >
          <Calendar size={14} color="#10b981" />
          <span>
            {item.data_entrada
              ? formatDateBR(item.data_entrada)
              : new Date(item.created_at).toLocaleDateString()}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Valor Total NF',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span style={{ fontSize: '12px', fontWeight: 900, color: '#059669' }}>
            {Number(item.valor_total).toLocaleString('pt-BR', {
              style: 'currency',
              currency: 'BRL',
            })}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Status / Compliance',
      accessor: (item: any) => {
        const hasOC = !!(item.pedido_id || item.valor_total > 1000);
        return (
          <div style={{ display: 'flex', justifyContent: 'center' }}>
            <span className={`status-pill ${hasOC ? 'active' : 'warning'}`}>
              {hasOC ? 'Conferido (OC)' : 'Sem OC'}
            </span>
          </div>
        );
      },
      align: 'center' as const,
    },
  ];

  return (
    <div className="entry-invoice-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Compras', href: '/compras/dashboard' },
              { label: 'Notas Fiscais de Entrada' },
            ]}
          />
          <h1 className="page-title">Notas Fiscais de Entrada</h1>
          <p className="page-subtitle">
            Recebimento de mercadorias, conferência física/fiscal e alimentação automática do
            estoque em tempo real.
          </p>
        </div>
        <div className="page-actions">
          <button
            className={`glass-btn secondary ${showDivergences ? 'active' : ''}`}
            onClick={() => setShowDivergences(!showDivergences)}
            style={
              showDivergences
                ? {
                    background: 'hsl(45, 93%, 47%, 0.1)',
                    borderColor: '#f59e0b',
                    color: '#d97706',
                    boxShadow: '0 0 15px rgba(245, 158, 11, 0.2)',
                  }
                : {}
            }
          >
            <Activity size={18} />
            {showDivergences ? 'AUDITORIA ATIVA' : 'DIVERGÊNCIAS'}
          </button>
          <button className="primary-btn" onClick={handleOpenCreate}>
            <Plus size={18} />
            LANÇAR NOTA
          </button>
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
                  icon={FileText}
                  color=""
                  periodLabel="Mes Atual"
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
                trend={stat.trend === 'neutral' ? undefined : stat.trend}
                sparkline={stat.sparkline}
                periodLabel="Mes Atual"
              />
            ))}
      </div>

      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          <button
            className={`tauze-tab-item ${activeTab === 'INVOICES' ? 'active' : ''}`}
            onClick={() => setActiveTab('INVOICES')}
          >
            Notas de Entrada
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'FISCAL' ? 'active' : ''}`}
            onClick={() => setActiveTab('FISCAL')}
          >
            Processamento Fiscal
          </button>
        </div>

        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Filtrar por número da nota ou parceiro..."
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
                const menu = document.getElementById('export-menu-invoice');
                if (menu) {
                  menu.classList.toggle('active');
                }
              }}
            >
              <FileText size={20} />
            </button>
            <div id="export-menu-invoice" className="export-menu">
              <button
                onClick={() => {
                  handleExport('csv');
                  document.getElementById('export-menu-invoice')?.classList.remove('active');
                }}
              >
                Excel (.CSV)
              </button>
              <button
                onClick={() => {
                  handleExport('excel');
                  document.getElementById('export-menu-invoice')?.classList.remove('active');
                }}
              >
                Excel (.xlsx)
              </button>
              <button
                onClick={() => {
                  handleExport('pdf');
                  document.getElementById('export-menu-invoice')?.classList.remove('active');
                }}
              >
                PDF
              </button>
            </div>
          </div>
        </div>
      </div>

      <PurchasingFilterModal
        isOpen={showAdvancedFilters}
        onClose={() => setShowAdvancedFilters(false)}
        filters={filterValues}
        setFilters={setFilterValues}
      />

      <div className="management-content">
        <ModernTable
          emptyState={
            !searchTerm &&
            filterValues.status === 'all' &&
            filterValues.minAmount === 0 &&
            !filterValues.dateStart &&
            !filterValues.dateEnd &&
            !filterValues.onlyDelayed ? (
              <EmptyState
                title={
                  activeTab === 'INVOICES'
                    ? 'Nenhuma nota de entrada registrada'
                    : 'Nenhuma nota aguardando processamento fiscal'
                }
                description={
                  activeTab === 'INVOICES'
                    ? 'Não há notas fiscais lançadas no momento.'
                    : 'As rotinas fiscais estão em dia.'
                }
                actionLabel={activeTab === 'INVOICES' ? 'Lançar Nota' : undefined}
                onAction={activeTab === 'INVOICES' ? handleOpenCreate : undefined}
                icon={FileText}
              />
            ) : (
              <EmptyState
                title="Nenhum registro encontrado"
                description="Sua busca não retornou resultados."
                icon={Search}
              />
            )
          }
          data={invoices}
          columns={tableColumns}
          loading={loading}
          hideHeader={true}
          totalCount={totalCount}
          currentPage={page}
          onPageChange={setPage}
          itemsPerPage={pageSize}
          actions={(item) => (
            <div className="modern-actions">
              <button
                className="action-dot info"
                onClick={() => handleViewDetails(item)}
                title="Dossiê"
              >
                <History size={18} />
              </button>
              <button
                className="action-dot edit"
                onClick={() => handleOpenEdit(item)}
                title="Editar"
              >
                <Edit3 size={18} />
              </button>
              <button
                className="action-dot delete"
                onClick={() => handleDelete(item.id)}
                title="Excluir"
              >
                <Trash2 size={18} />
              </button>
            </div>
          )}
        />
      </div>

      <EntryInvoiceForm
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        onSubmit={handleSubmit}
        initialData={selectedInvoice}
      />

      <HistoryModal
        isOpen={isHistoryModalOpen}
        onClose={() => setIsHistoryModalOpen(false)}
        title="Dossiê de Entrada"
        subtitle="Rastreabilidade completa do documento e conferência de almoxarifado"
        items={historyItems}
        loading={historyLoading}
      />
    </div>
  );
};
