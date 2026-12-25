import { concordar } from '../../lib/concordar';
import { useState, useEffect } from 'react';
import { confirmar } from '../../lib/dialogos';
import { usePersistentState } from '../../hooks/usePersistentState';
import toast from 'react-hot-toast';
import { usePermissions } from '../../hooks/usePermissions';
import {
  Activity,
  Plus,
  Search,
  Filter,
  FileText,
  Building2,
  Calendar,
  DollarSign,
  CheckCircle2,
  Barcode,
  Trash2,
  Edit3,
  History,
  Undo2,
} from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { numerosEmPortugues } from '../../utils/numerosEmPortugues';
import { traduzErroEstoque } from '../../lib/estoqueErros';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useDebounce } from '../../hooks/useDebounce';
import { EntryInvoiceForm } from '../../components/Forms/EntryInvoiceForm';
import { apropriarNota } from './utils/apropriacaoNota';
import { DevolucaoModal } from './components/DevolucaoModal';
import { HistoryModal } from '../../components/Modals/HistoryModal';
import { ReformaCreditoModal } from '../../components/Modals/ReformaCreditoModal';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { PurchasingFilterModal } from './components/PurchasingFilterModal';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useConfirm } from '../../contexts/ConfirmContext';
import { hasDraftForKey } from '../../hooks/useFormDraft';
import { formatDateBR } from '../../utils/date';
import { historicoPorMes, media, percentual, somar } from '../../utils/historicoMensal';
import { mensagemErro } from '../../lib/mensagemErro';
import { lerTudo } from '../../utils/supabasePaging';
import { filtroNumeroOuParceiro } from './utils/filtrosCompras';

export const EntryInvoice: React.FC = () => {
  // Gravar/excluir seguem a matriz de permissões do perfil (o servidor também confere).
  const { can } = usePermissions();
  const podeEscrever = can('compras', 'write');
  const podeExcluir = can('compras', 'delete');
  const podeDevolver = can('compras', 'approve');
  const [notaDevolucao, setNotaDevolucao] = useState<any>(null);
  // EST-07: o botão só aparece quando o banco já tem a devolução
  const { data: temDevolucao = false } = useQuery({
    queryKey: ['tem_devolucao_compra'],
    retry: false,
    enabled: podeDevolver,
    queryFn: async () => {
      const { error } = await supabase
        .from('compras_devolucoes' as any)
        .select('id')
        .limit(1);
      return !error;
    },
  });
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
  const [selectedInvoice, setSelectedInvoice] = usePersistentState<any>(
    'EntryInvoice_selectedInvoice',
    null
  );
  const [isReformaOpen, setIsReformaOpen] = useState(false);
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

  // A lista, os cartões e a exportação usam o mesmo filtro.
  const consultarNotas = async (colunas: string, contar = false) => {
    let query: any = supabase
      .from('notas_entrada')
      .select(colunas, contar ? { count: 'exact' } : undefined)
      .eq('tenant_id', activeTenantId as string);
    query = applyFarmFilter(query);
    const busca = await filtroNumeroOuParceiro(activeTenantId, debouncedSearch, 'numero_nota');
    if (busca) {
      query = query.or(busca);
    }
    // Divergência entre a nota e o pedido, aceita por quem tem aprovação de Compras.
    if (showDivergences) {
      query = query.not('divergencias', 'is', null);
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
    // Dentro de um objeto: consulta devolvida solta por função assíncrona seria executada aqui.
    return { query: query.order('created_at', { ascending: false }).order('id') };
  };
  // '*' traz data de entrada, chave e observações: a edição e a coluna "Data de Entrada"
  // precisam delas (antes vinham indefinidas).
  const COLUNAS_DA_LISTA = '*, parceiros(nome, produtor_rural, tipo_pessoa)';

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
      showDivergences,
    ],
    queryFn: async () => {
      const from = (page - 1) * pageSize;
      const to = from + pageSize - 1;

      const { query } = await consultarNotas(COLUNAS_DA_LISTA, true);
      const { data, count, error } = await query.range(from, to);
      if (error) {
        throw error;
      }

      if (!data) {
        return { invoices: [], totalCount: 0 };
      }

      // Data already includes parceiros via JOIN - no need for separate query
      // FIN-09: quanto do título da nota já foi pago (Pago / Parcial / A pagar).
      const { data: pagto } = await supabase
        .from('vw_nota_entrada_pagamento')
        .select('nota_entrada_id, situacao')
        .in(
          'nota_entrada_id',
          data.map((d: any) => d.id)
        );
      const situacaoPorNota = new Map(
        (pagto || []).map((r) => [String(r.nota_entrada_id), String(r.situacao)])
      );
      const enriched = data.map((d: any) => ({
        ...d,
        pagamento: situacaoPorNota.get(d.id) || null,
        parceiros: d.parceiros || { nome: 'N/A' },
      }));

      return { invoices: enriched, totalCount: count || 0 };
    },
    enabled: isReady,
  });

  const { invoices } = queryData;
  const { totalCount } = queryData;

  // Cartões: todas as notas do filtro, não só a página que está na tela.
  const {
    data: todas = [],
    isLoading: carregandoCartoes,
    isError: erroCartoes,
  } = useQuery({
    queryKey: [
      'purchasing_invoices',
      'cartoes',
      activeFarmId,
      activeTenantId,
      isGlobalMode,
      debouncedSearch,
      filterValues,
      showDivergences,
    ],
    queryFn: async () => {
      const { query } = await consultarNotas(
        'id, valor_total, pedido_id, impostos_xml, data_emissao, created_at'
      );
      const { data, error } = await lerTudo<any>(query);
      if (error) {
        throw error;
      }
      return data;
    },
    enabled: isReady,
  });

  // Compute stats dynamically
  const totalValor = todas.reduce(
    (acc: number, curr: any) => acc + Number(curr.valor_total || 0),
    0
  );
  // Aderência ao pedido: notas lançadas contra um pedido de compra (vínculo real).
  const matchedWithOC = todas.filter((n: any) => !!n.pedido_id).length;
  // Impostos destacados no XML (ICMS, IPI, PIS, COFINS e, quando houver, CBS/IBS): crédito
  // potencial, a confirmar conforme o regime da empresa. Nota lançada à mão não tem o dado.
  const notasComImpostos = todas.filter((n: any) => n.impostos_xml);
  const impostosDe = (n: any) => {
    const i = n.impostos_xml || {};
    return (
      Number(i.vICMS || 0) +
      Number(i.vIPI || 0) +
      Number(i.vPIS || 0) +
      Number(i.vCOFINS || 0) +
      Number(i.vCBS || 0) +
      Number(i.vIBS || 0)
    );
  };
  const fiscalCredits = somar(notasComImpostos, impostosDe);
  const porMes = (calcular: (doMes: any[]) => number | null) =>
    historicoPorMes(todas, (n: any) => n.data_emissao || n.created_at, calcular);

  const stats = [
    {
      label: 'Notas Processadas',
      value: totalCount > 0 ? totalCount : '---',
      icon: FileText,
      color: '#10b981',
      progress: totalCount > 0 ? 100 : 0,
      change: totalCount > 0 ? 'Encontradas pelo filtro' : 'Sem notas',
      sparkline: porMes((doMes) => doMes.length),
      periodLabel: 'Mês a mês',
    },
    {
      label: 'Impostos Destacados (XML)',
      value:
        notasComImpostos.length > 0
          ? fiscalCredits.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })
          : '---',
      icon: DollarSign,
      color: '#3b82f6',
      progress:
        notasComImpostos.length > 0 && totalValor > 0
          ? Math.min(100, (fiscalCredits / totalValor) * 100)
          : 0,
      trend: 'neutral' as const,
      change:
        notasComImpostos.length > 0
          ? concordar(`${notasComImpostos.length} de ${todas.length} nota(s) com XML`)
          : 'Nenhuma nota com XML importado',
      sparkline: porMes((doMes) => somar(doMes, impostosDe)),
      periodLabel: 'Mês a mês',
    },
    {
      label: 'Aderência ao Pedido',
      value:
        todas.length > 0 ? `${((matchedWithOC / (todas.length || 1)) * 100).toFixed(0)}%` : '---',
      icon: CheckCircle2,
      color: '#166634',
      progress: todas.length > 0 ? (matchedWithOC / (todas.length || 1)) * 100 : 0,
      change: todas.length > 0 ? 'Notas com pedido vinculado' : 'Sem notas',
      sparkline: porMes((doMes) => percentual(doMes, (n) => !!n.pedido_id)),
      periodLabel: 'Mês a mês',
    },
    {
      label: 'Ticket Médio NF',
      value:
        todas.length > 0 && totalValor > 0
          ? (totalValor / todas.length).toLocaleString('pt-BR', {
              style: 'currency',
              currency: 'BRL',
            })
          : '---',
      icon: Barcode,
      color: '#f59e0b',
      progress: 0,
      change: todas.length > 0 ? 'Valor médio por nota' : 'Sem notas',
      sparkline: porMes((doMes) => media(doMes, (n) => n.valor_total)),
      periodLabel: 'Mês a mês',
    },
  ];

  const handleOpenCreate = () => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para criar em Compras.');
      return;
    }
    setSelectedInvoice(null);
    setIsModalOpen(true);
  };

  const handleOpenEdit = (invoice: any) => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para editar em Compras.');
      return;
    }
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
        // com recebimento conferido, o depósito é o da conferência
        const semDeposito = (data.recebimento_id ? [] : data.itens || []).filter(
          (item: any) =>
            item.produto_id && item.quantidade > 0 && item.is_storable && !item.deposito_id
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
        return null;
      }
      // Lançamento atômico no servidor: nota, itens (com lote e validade), entrada no estoque
      // com custo rateado (frete e despesas), custo do produto e parcelas — numa transação.
      // Se qualquer passo falha, nada fica gravado.
      const itens = (data.itens || []).map((item: any) => ({
        produto_id: item.produto_id || null,
        descricao: item.nome,
        quantidade: Number(item.quantidade) || 0,
        unidade: item.unidade || null,
        embalagem_fator: Number(item.embalagem_fator) || 1,
        preco_unitario: Number(item.preco_unitario) || 0,
        despesa_adicional: Number(item.despesa_adicional) || 0,
        desconto: Number(item.desconto) || 0,
        deposito_id: item.deposito_id || null,
        lote: item.lote || null,
        data_validade: item.data_validade || null,
        impostos_xml: item.xml_impostos || null,
      }));

      let contas: any[] = [];
      if (data.generate_financial) {
        if (data.payment_condition === 'vista') {
          contas = [
            {
              descricao: `NF ${payload.numero_nota} - Parcela Única (À Vista)`,
              valor_total: (data.valor_liquido || payload.valor_total) - (data.funrural_valor || 0),
              data_vencimento: payload.data_entrada || payload.data_emissao,
              metodo_pagamento: data.payment_method || 'Boleto',
            },
          ];
        } else if (data.installmentsList && data.installmentsList.length > 0) {
          contas = data.installmentsList.map((inst: any) => ({
            descricao: `NF ${payload.numero_nota} - Parcela ${inst.id}`,
            valor_total: inst.value,
            data_vencimento: inst.dueDate,
            metodo_pagamento: data.payment_method || 'Boleto',
          }));
        }
      }

      const notaId = crypto.randomUUID();
      const { data: resultado, error } = await supabase.rpc('rpc_registrar_nota_entrada', {
        p_tenant_id: activeFarm?.tenantId || activeTenantId,
        p_nota: {
          // id gerado aqui: a origem do razão e o estorno usam o id da nota (fornecedores
          // diferentes repetem o número da NF).
          id: notaId,
          fazenda_id: activeFarm?.id || activeFarmId,
          numero_nota: payload.numero_nota,
          serie: payload.serie,
          modelo_fiscal: payload.modelo_fiscal,
          fornecedor_id: payload.fornecedor_id,
          data_emissao: payload.data_emissao,
          data_entrada: payload.data_entrada,
          valor_total: payload.valor_total,
          valor_liquido: payload.valor_liquido,
          pedido_id: data.purchase_order_id || null,
          recebimento_id: data.recebimento_id || undefined,
          centro_custo: data.cost_center || null,
          categoria_id: data.financial_category_id || null,
          frete: data.frete || 0,
          outras_despesas: data.outras_despesas || 0,
          desconto: data.desconto || 0,
          funrural_aliquota: data.funrural_aliquota || 0,
          impostos_xml: data.impostos_xml || null,
          chave_xml: payload.chave_xml,
          observacoes: payload.observacoes,
          iss_retido: payload.iss_retido,
          irrf_retido: payload.irrf_retido,
          csll_retido: payload.csll_retido,
          pis_retido: payload.pis_retido,
          cofins_retido: payload.cofins_retido,
          inss_retido: payload.inss_retido,
          // COM-05: o aprovador pode lançar a nota com divergência do pedido (o servidor confere a permissão)
          aceitar_divergencias: data.aceitar_divergencias ? 'true' : undefined,
        },
        p_itens: itens,
        p_contas: contas,
      });
      if (error) {
        throw error;
      }
      // EST-29: a nota já está gravada; falha na apropriação só avisa (dá para ratear no Financeiro).
      if (data.destino_custo) {
        const falha = await apropriarNota(notaId, data.destino_custo);
        if (falha) {
          toast.error(`A nota foi lançada, mas o custo não foi apropriado: ${falha}.`);
        }
      }
      // CMP-01: com o mês da emissão fechado, o servidor lança as parcelas com a data da entrada.
      const { data: parcela } = await supabase
        .from('contas_pagar')
        .select('data_emissao')
        .eq('tenant_id', activeTenantId)
        .eq('nota_entrada_id', notaId)
        .limit(1)
        .maybeSingle();
      const lancadaEm = String(parcela?.data_emissao || '').slice(0, 10);
      const emissao = String(payload.data_emissao || '').slice(0, 10);
      return {
        ...(resultado as object),
        mes_fechado_lancada_em: lancadaEm && emissao && lancadaEm > emissao ? lancadaEm : null,
      } as {
        mes_fechado_lancada_em?: string | null;
        divergencias_recebimento?: unknown[];
        divergencia?: number;
        pedido_status?: string;
        aviso_parcelas?: { soma: number; esperado: number; diferenca: number } | null;
      } | null;
    },
    onSuccess: (res) => {
      queryClient.invalidateQueries({ queryKey: ['purchasing_invoices'] });
      setIsModalOpen(false);
      toast.success(selectedInvoice ? 'Nota fiscal atualizada!' : 'Nota fiscal lançada!');
      if (res?.mes_fechado_lancada_em) {
        toast(
          `O mês da emissão está fechado: a compra entrou no Financeiro com a data de entrada (${formatDateBR(res.mes_fechado_lancada_em)}).`,
          { icon: 'ℹ️', duration: 9000 }
        );
      }
      if (res?.pedido_status === 'partial') {
        toast(
          'Pedido recebido parcialmente: ainda faltam itens. Ele continua aberto para a próxima nota.',
          {
            icon: 'ℹ️',
            duration: 7000,
          }
        );
      }
      if (res?.divergencias_recebimento?.length) {
        toast('A nota diverge do que foi recebido. Resolva em Estoque > Recebimento de compras.', {
          icon: '⚠️',
          duration: 9000,
        });
      }
      // INT-30: a soma das parcelas não bate com o valor líquido da nota (só aviso; a nota já foi gravada)
      const avisoParcelas = res?.aviso_parcelas;
      if (avisoParcelas && Math.abs(Number(avisoParcelas.diferenca)) > 0.05) {
        const brl = (v: number) =>
          Number(v).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
        toast(
          `A soma das parcelas (${brl(avisoParcelas.soma)}) difere do valor líquido da nota (${brl(avisoParcelas.esperado)}) em ${brl(Math.abs(avisoParcelas.diferenca))}. Confira em Financeiro > Contas a Pagar.`,
          { icon: '⚠️', duration: 9000 }
        );
      }
      const divergencia = Number(res?.divergencia ?? 0);
      if (Math.abs(divergencia) > 0.05) {
        toast(
          `O total da nota difere da soma dos itens + frete e despesas em ${Math.abs(divergencia).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}. Confira se há impostos (IPI, ST) fora dos itens.`,
          { icon: '⚠️', duration: 8000 }
        );
      }
    },
    onError: (err: any) => {
      // quem aprova compras recebe a pergunta "lançar com divergência?" no handleSubmit
      if (/DIVERGENCIA_PEDIDO/.test(err?.message || '') && can('compras', 'approve')) {
        return;
      }
      const mensagem = traduzErroEstoque(err.message || '')
        // códigos técnicos do servidor (LOTE_OBRIGATORIO:, NOTA_DUPLICADA: ...)
        .replace(/^[A-Z_]{5,}:\s*/, '');
      if (/row-level security|violates row-level/i.test(mensagem)) {
        toast.error(
          'Seu perfil não tem permissão para lançar o contas a pagar desta nota. Nada foi gravado: peça ao financeiro ou desmarque "Gerar financeiro".'
        );
        return;
      }
      toast.error(`Erro ao salvar nota fiscal: ${mensagem}`);
    },
  });

  const handleSubmit = async (data: any) => {
    if (!activeFarm) {
      toast.error('Selecione uma fazenda específica para lançar a nota fiscal.');
      // Rejeita para o formulário continuar aberto com o que foi digitado.
      throw new Error('SEM_FAZENDA');
    }
    // mutateAsync: o formulário só fecha e limpa o rascunho (e os itens) se a gravação deu certo.
    try {
      await saveInvoiceMutation.mutateAsync(data);
    } catch (err: any) {
      const texto = String(err?.message || '');
      if (
        /DIVERGENCIA_PEDIDO/.test(texto) &&
        can('compras', 'approve') &&
        (await confirmar(
          `A nota diverge do pedido:\n${numerosEmPortugues(texto.replace(/^.*DIVERGENCIA_PEDIDO:\s*/, ''))}\n\nLançar com divergência? Ela fica registrada com o seu nome.`
        ))
      ) {
        await saveInvoiceMutation.mutateAsync({ ...data, aceitar_divergencias: true });
        return;
      }
      throw err;
    }
  };

  const deleteInvoiceMutation = useMutation({
    mutationFn: async (id: string) => {
      // Exclusão atômica no servidor: recusa se houver parcela paga, estorna o estoque (recusa se
      // já foi consumido), remove as parcelas em aberto e a nota, e devolve o custo da última
      // compra do produto ao valor da compra anterior. Qualquer falha desfaz tudo.
      const { data, error } = await supabase.rpc('rpc_excluir_nota_entrada', {
        p_tenant_id: activeTenantId,
        p_nota_id: id,
      });
      if (error) {
        throw new Error(
          `Não foi possível excluir a nota: ${error.message.replace(/^BLOQUEIO DE ESTORNO: /, '')}`
        );
      }
      return data;
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['purchasing_invoices'] });
      toast.success('Nota fiscal excluída!');
    },
    onError: (err: any) => {
      const msg = String(err?.message || '');
      toast.error(
        msg.includes('NOTA_COM_DEVOLUCAO')
          ? 'Esta nota tem devolução ou crédito do fornecedor registrado e não pode ser excluída.'
          : msg.includes('NOTA_COM_COMPENSACAO')
            ? 'Há adiantamento compensado nas parcelas desta nota. Estorne a compensação em Financeiro > Adiantamentos antes de excluir.'
            : msg.includes('NOTA_DE_COMPRA_DE_ANIMAIS')
              ? 'Esta nota foi gerada por uma compra de animais. Para desfazê-la, exclua (ou cancele) a compra em Rebanho > Compras.'
              : `Erro ao excluir nota fiscal: ${msg}`
      );
    },
  });

  const handleDelete = async (id: string) => {
    if (!podeExcluir) {
      toast.error('Seu perfil não tem permissão para excluir em Compras.');
      return;
    }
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

  const handleExport = async (format: 'csv' | 'excel' | 'pdf') => {
    // Todas as notas do filtro, não só a página que está na tela.
    let linhas: any[];
    try {
      const { query } = await consultarNotas(COLUNAS_DA_LISTA);
      const { data, error } = await lerTudo<any>(query);
      if (error) {
        throw error;
      }
      linhas = data;
    } catch (err) {
      toast.error(`Exportação cancelada: ${mensagemErro(err)}`);
      return;
    }
    // Impostos destacados no XML (valor do fornecedor, não o crédito apurado). Nota sem XML: vazio.
    const imp = (item: any, k: string) =>
      item.impostos_xml && item.impostos_xml[k] != null ? Number(item.impostos_xml[k]) : '';
    const exportData = linhas.map((item) => ({
      Numero_Nota: item.numero_nota,
      Fornecedor: item.parceiros?.nome || '-',
      Data_Emissao: item.data_emissao ? formatDateBR(item.data_emissao) : '-',
      Valor_Total: item.valor_total || 0,
      Pedido_Vinculado: item.pedido_id ? 'Sim' : 'Não',
      ICMS: imp(item, 'vICMS'),
      ST: imp(item, 'vST'),
      IPI: imp(item, 'vIPI'),
      PIS: imp(item, 'vPIS'),
      COFINS: imp(item, 'vCOFINS'),
      CBS: imp(item, 'vCBS'),
      IBS: imp(item, 'vIBS'),
      Produtor_Rural_PF:
        item.parceiros?.produtor_rural && item.parceiros?.tipo_pessoa === 'PF' ? 'Sim' : 'Não',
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
          <span className="main-text" style={{ fontWeight: 800, color: 'hsl(var(--text-main))' }}>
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
              color: 'hsl(var(--text-main))',
              display: 'flex',
              alignItems: 'center',
              gap: '4px',
            }}
          >
            <Building2 size={12} color="#94a3b8" />
            {item.parceiros?.nome || 'Fornecedor N/A'}
          </span>
          <span
            className="sub-meta"
            style={{
              color: '#94a3b8',
              fontSize: '9px',
              fontWeight: 700,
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
          <span>{item.data_emissao ? formatDateBR(item.data_emissao) : 'N/A'}</span>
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
            color: 'hsl(var(--text-main))',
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
      header: 'Pagamento',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          {item.pagamento ? (
            <span className={`status-pill ${item.pagamento === 'PAGO' ? 'active' : 'warning'}`}>
              {item.pagamento === 'PAGO'
                ? 'Pago'
                : item.pagamento === 'PARCIAL'
                  ? 'Pago em parte'
                  : 'A pagar'}
            </span>
          ) : (
            <span className="sub-meta">—</span>
          )}
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Status / Compliance',
      accessor: (item: any) => {
        const hasOC = !!item.pedido_id;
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
            title="Notas lançadas com diferença em relação ao pedido"
            onClick={() => {
              setShowDivergences(!showDivergences);
              setPage(1);
            }}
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
            {showDivergences ? 'Só com divergência' : 'Divergências'}
          </button>
          {podeEscrever && (
            <button className="primary-btn" onClick={handleOpenCreate}>
              <Plus size={18} />
              Lançar nota
            </button>
          )}
        </div>
      </header>

      <div className="next-gen-kpi-grid">
        {loading || carregandoCartoes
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
                  periodLabel="Pelo filtro"
                />
              ))
          : stats.map((stat, idx) => (
              <TauzeStatCard
                key={idx}
                label={stat.label}
                value={erroCartoes ? '---' : stat.value}
                icon={stat.icon}
                color={stat.color}
                progress={erroCartoes ? 0 : stat.progress}
                change={erroCartoes ? 'Não foi possível calcular' : stat.change || '---'}
                trend={stat.trend === 'neutral' ? undefined : stat.trend}
                sparkline={stat.sparkline}
                periodLabel="Pelo filtro"
              />
            ))}
      </div>

      <div className="tauze-controls-row">
        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Filtrar por número da nota ou parceiro..."
            value={searchTerm}
            onChange={(e) => {
              setSearchTerm(e.target.value);
              setPage(1);
            }}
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
          <button
            className="icon-btn-secondary"
            title="Parâmetros da reforma tributária e crédito nas compras"
            onClick={() => setIsReformaOpen(true)}
            style={{ fontSize: 11, fontWeight: 700, padding: '0 12px' }}
          >
            Reforma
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
        tela="notas"
        isOpen={showAdvancedFilters}
        onClose={() => setShowAdvancedFilters(false)}
        filters={filterValues}
        setFilters={(v: typeof filterValues) => {
          setFilterValues(v);
          setPage(1);
        }}
      />

      <div className="management-content">
        <ModernTable
          emptyState={
            !searchTerm &&
            !showDivergences &&
            filterValues.minAmount === 0 &&
            filterValues.maxAmount >= 100000 &&
            !filterValues.dateStart &&
            !filterValues.dateEnd ? (
              <EmptyState
                title="Nenhuma nota de entrada registrada"
                description="Não há notas fiscais lançadas no momento."
                actionLabel="Lançar Nota"
                onAction={podeEscrever ? handleOpenCreate : undefined}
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
              {podeEscrever && (
                <button
                  className="action-dot edit"
                  onClick={() => handleOpenEdit(item)}
                  title="Editar"
                >
                  <Edit3 size={18} />
                </button>
              )}
              {podeDevolver && temDevolucao && (
                <button
                  className="action-dot info"
                  onClick={() => setNotaDevolucao(item)}
                  title="Devolver ao fornecedor"
                >
                  <Undo2 size={18} />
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
      </div>

      {notaDevolucao && (
        <DevolucaoModal nota={notaDevolucao} onClose={() => setNotaDevolucao(null)} />
      )}

      <EntryInvoiceForm
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        onSubmit={handleSubmit}
        initialData={selectedInvoice}
      />

      <ReformaCreditoModal isOpen={isReformaOpen} onClose={() => setIsReformaOpen(false)} />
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
