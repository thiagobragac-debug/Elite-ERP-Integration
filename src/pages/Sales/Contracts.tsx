import { quantia } from '../../utils/format';
import { concordar } from '../../lib/concordar';
import { traduzErroVendas } from '../../lib/vendasErros';
import React, { useState, useEffect, useMemo } from 'react';
import { usePersistentState } from '../../hooks/usePersistentState';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import {
  ShieldCheck,
  Plus,
  Search,
  Filter,
  Calendar,
  FileText,
  BarChart2,
  TrendingUp,
  DollarSign,
  Trash2,
  Edit3,
  Layers,
  Check,
  X,
  Scale,
} from 'lucide-react';
import { useSearchParams } from 'react-router-dom';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { supabase } from '../../lib/supabase';
import { ContractForm } from '../../components/Forms/ContractForm';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { ContractExecutionModal } from './components/ContractExecutionModal';
import { HedgeSimulationModal } from './components/HedgeSimulationModal';
import { ContractFilterModal } from './components/ContractFilterModal';
import { EmptyState } from '../../components/Feedback/EmptyState';
import toast from 'react-hot-toast';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useConfirm } from '../../contexts/ConfirmContext';
import { hasDraftForKey } from '../../hooks/useFormDraft';
import { somarDiasData, formatDateBR } from '../../utils/date';
import {
  colunasDoObjeto,
  moedaDoContrato,
  objetoDoContrato,
  valorNaMoeda,
} from '../../utils/contratoObjeto';
import { usePermissions } from '../../hooks/usePermissions';
import { useAuth } from '../../contexts/AuthContext';
import { useBoiGordoCepea } from '../../hooks/useMarketData';
import { dataBR, formatarCotacao, valorAMercado } from '../../lib/marketIndicators';
import { historicoNoFimDoMes, percentual, somar } from '../../utils/historicoMensal';
import { CampoNumero } from '../../components/Form/CampoNumero';

const newActionId = () => Date.now();

// Contrato de preço fixo vale o valor_total; o "a fixar" vale o que já foi fixado (VEN-05).
const valorContratado = (c: any): number =>
  c.isFixed ? Number(c.valor_total || 0) : Number(c.valor_fixado || 0);

export const Contracts: React.FC = () => {
  const { data: boiCepea } = useBoiGordoCepea();
  const { can } = usePermissions();
  const podeEscrever = can('comercial_pedidos', 'write');
  const podeExcluir = can('comercial_pedidos', 'delete');
  const podeAprovar = can('comercial_pedidos', 'approve');
  const { user } = useAuth();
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
  const [searchTerm, setSearchTerm] = useState('');
  const queryClient = useQueryClient();
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [formActionId, setFormActionId] = useState<number>(0);
  const [executionContract, setExecutionContract] = useState<any | null>(null);
  const [isHedgeModalOpen, setIsHedgeModalOpen] = usePersistentState(
    'Contracts_isHedgeModalOpen',
    false
  );
  const [searchParams, setSearchParams] = useSearchParams();
  const activeTab = (searchParams.get('tab') as 'ACTIVE' | 'COMPLETED') || 'ACTIVE';
  const setActiveTab = (tab: string) => {
    setSearchParams(
      (prev) => {
        const n = new URLSearchParams(prev);
        n.set('tab', tab);
        return n;
      },
      { replace: true }
    );
    // A situação do filtro e a aba andam juntas: "Encerrados" na aba dos vigentes dava lista vazia.
    const daAba = tab === 'ACTIVE' ? 'active' : 'completed';
    gravarFiltros((v) => (v.status === 'all' || v.status === daAba ? v : { ...v, status: 'all' }));
  };
  const [selectedContract, setSelectedContract] = useState<any>(null);
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'Contracts_showAdvancedFilters',
    false
  );
  const [filterValues, gravarFiltros] = useState({
    status: 'all',
    priceType: 'all',
    dateStart: '',
    dateEnd: '',
  });
  const setFilterValues = (valores: typeof filterValues) => {
    if (valores.status !== 'all') {
      setActiveTab(valores.status === 'active' ? 'ACTIVE' : 'COMPLETED');
    }
    gravarFiltros(valores);
  };

  // Auto-reabrir: restaura formulário se existe rascunho (usuário navegou sem cancelar)
  useEffect(() => {
    if (!activeTenantId || isModalOpen) {
      return;
    }
    if (hasDraftForKey(`contract_form_${activeTenantId}`)) {
      queueMicrotask(() => setIsModalOpen(true));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId]);

  const {
    data: contracts = [],
    isLoading: loading,
    error,
  } = useQuery({
    queryKey: ['contracts', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      let query = supabase
        .from('contratos')
        .select('*, parceiros!contratos_cliente_id_fkey(nome), contratos_fixacoes(quantidade)')
        .eq('tenant_id', activeTenantId)
        .order('created_at', { ascending: false })
        .limit(500);
      query = applyFarmFilter(query);
      const { data, error } = await query;
      if (error) {
        throw error;
      }
      if (!data || data.length === 0) {
        return [];
      }

      // Data already includes parceiros via JOIN - no need for separate query
      return data.map((c: any) => {
        const objeto = objetoDoContrato(c);
        // Preço fixo vem do mecanismo gravado; contrato antigo (sem objeto) cai no valor > 0.
        const isFixed = objeto ? objeto.mecanismo === 'fixed' : Number(c.valor_total) > 0;
        const parceiroNome = c.parceiros?.nome || 'N/A';
        return {
          ...c,
          parceiros: { nome: parceiroNome },
          objeto,
          isFixed,
          priceType: isFixed
            ? 'PREÇO FIXO'
            : objeto?.mecanismo === 'exchange'
              ? 'REF. BOLSA'
              : 'A FIXAR',
        };
      });
    },
    enabled: isGlobalMode ? !!activeTenantId : !!activeFarmId,
  });

  const stats = useMemo(() => {
    if (!contracts || contracts.length === 0) {
      return [
        {
          label: 'Contratos Vigentes',
          value: '0',
          icon: TrendingUp,
          color: '#10b981',
          progress: 0,
          change: 'Sem contratos',
          sparkline: [],
        },
        {
          label: 'Valor Contratado',
          value: 'R$ 0,00',
          icon: DollarSign,
          color: '#3b82f6',
          progress: 0,
          change: 'Sem contratos',
          sparkline: [],
        },
        {
          label: 'Fixação de Preço',
          value: '0/0',
          icon: ShieldCheck,
          color: '#f59e0b',
          progress: 0,
          change: 'Sem contratos',
          sparkline: [],
        },
        {
          label: 'A Vencer em 30 dias',
          value: '0',
          icon: BarChart2,
          color: '#ef4444',
          progress: 0,
          change: 'Sem contratos',
          sparkline: [],
        },
      ];
    }
    const vigentes = contracts.filter((c: any) => c.status === 'active');
    // Real e dólar não se somam: cada moeda tem o seu total.
    const totalEm = (moeda: 'BRL' | 'USD') =>
      vigentes
        .filter((c: any) => moedaDoContrato(c) === moeda)
        .reduce((acc: number, c: any) => acc + valorContratado(c), 0);
    const valorVigente = totalEm('BRL');
    const valorEmDolar = totalEm('USD');
    const fixados = vigentes.filter((c: any) => c.isFixed).length;
    const hoje = new Date();
    const limite = new Date(hoje);
    limite.setDate(hoje.getDate() + 30);
    const hojeIso = new Date(hoje.getTime() - hoje.getTimezoneOffset() * 60000)
      .toISOString()
      .split('T')[0];
    const limiteIso = new Date(limite.getTime() - limite.getTimezoneOffset() * 60000)
      .toISOString()
      .split('T')[0];
    const aVencer = vigentes.filter(
      (c: any) => c.data_fim && c.data_fim >= hojeIso && c.data_fim <= limiteIso
    ).length;
    const vencidos = vigentes.filter((c: any) => c.data_fim && c.data_fim < hojeIso).length;
    const vigentesNoFimDoMes = (calcular: (lista: any[], fim: string) => number | null) =>
      historicoNoFimDoMes(
        contracts,
        (c: any) => c.created_at,
        (c: any) => (c.status === 'active' ? null : c.encerrado_em || c.data_fim || c.created_at),
        calcular
      );
    const moedaDoCartao = valorVigente === 0 && valorEmDolar > 0 ? 'USD' : 'BRL';

    return [
      {
        label: 'Contratos Vigentes',
        value: String(vigentes.length),
        icon: TrendingUp,
        color: '#10b981',
        progress: contracts.length > 0 ? (vigentes.length / contracts.length) * 100 : 0,
        change: `${vigentes.length} de ${contracts.length} no total`,
        sparkline: vigentesNoFimDoMes((lista) => lista.length),
        periodLabel: 'Mês a mês',
      },
      {
        label: 'Valor Contratado',
        value:
          valorVigente === 0 && valorEmDolar > 0
            ? valorNaMoeda(valorEmDolar, 'USD')
            : valorNaMoeda(valorVigente, 'BRL'),
        icon: DollarSign,
        color: '#3b82f6',
        progress: valorVigente + valorEmDolar > 0 ? 100 : 0,
        change:
          valorVigente > 0 && valorEmDolar > 0
            ? `Mais ${valorNaMoeda(valorEmDolar, 'USD')} em dólar`
            : 'Preço fixo + volume já fixado',
        sparkline: vigentesNoFimDoMes((lista) =>
          somar(
            lista.filter((c) => moedaDoContrato(c) === moedaDoCartao),
            valorContratado
          )
        ),
        periodLabel: 'Mês a mês',
      },
      {
        label: 'Fixação de Preço',
        value: `${fixados}/${vigentes.length}`,
        icon: ShieldCheck,
        color: '#f59e0b',
        progress: vigentes.length > 0 ? (fixados / vigentes.length) * 100 : 0,
        change:
          vigentes.length - fixados > 0
            ? `${vigentes.length - fixados} a fixar`
            : 'Todos com preço fixado',
        sparkline: vigentesNoFimDoMes((lista) => percentual(lista, (c) => c.isFixed)),
        periodLabel: 'Mês a mês',
      },
      {
        label: 'A Vencer em 30 dias',
        value: String(aVencer),
        icon: BarChart2,
        color: '#ef4444',
        progress: vigentes.length > 0 ? (aVencer / vigentes.length) * 100 : 0,
        change:
          vencidos > 0 ? concordar(`${vencidos} vigente(s) com prazo vencido`) : 'Nenhum vencido',
        sparkline: vigentesNoFimDoMes(
          (lista, fim) =>
            lista.filter(
              (c) => c.data_fim && c.data_fim >= fim && c.data_fim <= somarDiasData(fim, 30)
            ).length
        ),
        periodLabel: 'Mês a mês',
      },
    ];
  }, [contracts]);

  // MER-11: "Fechar negócio" em Mercado › Ofertas chega aqui com comprador, preço e prazo no link e abre o
  // contrato já preenchido (vira rascunho; nada é gravado até o usuário confirmar).
  useEffect(() => {
    if (searchParams.get('novo') !== '1' || !activeTenantId) {
      return;
    }
    const p = searchParams;
    const preco = Number(p.get('preco'));
    const rascunho = {
      tipo: 'Venda de Gado (Futuro)',
      cliente_id: p.get('cliente') || '',
      product_name: p.get('produto') || 'Boi gordo',
      product_price: Number.isFinite(preco) && preco > 0 ? preco : 0,
      product_unit: p.get('unidade') === '@' ? '@' : undefined,
      prazo_pagamento_dias: p.get('prazo') || '',
      praca: p.get('praca') || '',
      oferta_id: p.get('oferta') || undefined,
    };
    // permissões e fazenda ativa chegam depois do primeiro desenho: espera, em vez de recusar à toa
    if (!podeEscrever || !canCreate) {
      if (isGlobalMode) {
        toast.error(
          'Selecione uma unidade específica (fazenda) para registrar o contrato. Em “Todas as fazendas” não há fazenda contratante.'
        );
      }
      return;
    }
    const limpo = new URLSearchParams(searchParams);
    ['novo', 'produto', 'preco', 'unidade', 'prazo', 'cliente', 'praca', 'oferta'].forEach((c) =>
      limpo.delete(c)
    );
    setSearchParams(limpo, { replace: true });
    queueMicrotask(() => {
      setSelectedContract(rascunho);
      setFormActionId(newActionId());
      setIsModalOpen(true);
    });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId, searchParams, podeEscrever, canCreate]);

  // MER-04: a calculadora da B3 não abre mais contrato de venda; a posição de hedge é registrada em Mercado › Hedge na B3.

  const handleOpenCreate = () => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para esta ação em Vendas.');
      return;
    }
    if (!canCreate) {
      toast.error(
        'Selecione uma unidade específica (fazenda) para registrar um contrato. Em “Todas as fazendas” não há fazenda contratante.'
      );
      return;
    }
    setSelectedContract(null);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  const handleOpenEdit = (contract: any) => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para esta ação em Vendas.');
      return;
    }
    setSelectedContract(contract);
    setFormActionId(newActionId());
    setIsModalOpen(true);
  };

  /** O número identifica o contrato nas notas e no acerto: dois iguais não se distinguem. */
  const numeroRepetido = async (numero: string): Promise<boolean> => {
    let consulta = supabase
      .from('contratos')
      .select('id')
      .eq('tenant_id', activeTenantId)
      .eq('numero_contrato', numero)
      .limit(1);
    if (selectedContract?.id) {
      consulta = consulta.neq('id', selectedContract.id);
    }
    const { data, error } = await consulta;
    if (error) {
      throw error;
    }
    return (data || []).length > 0;
  };

  const saveMutation = useMutation({
    mutationFn: async (data: any) => {
      if (!data.party_id) {
        throw new Error('Selecione o parceiro do contrato.');
      }
      if (!data.end_date) {
        throw new Error('Informe a data limite de entrega / vencimento.');
      }
      const pct = (v: unknown, rotulo: string) => {
        if (v === '' || v === null || v === undefined) {
          return null;
        }
        const n = Number(v);
        if (!Number.isFinite(n) || n < 0 || n > 100) {
          throw new Error(`${rotulo} deve ficar entre 0 e 100.`);
        }
        return n;
      };
      const numOuNulo = (v: unknown) =>
        v === '' || v === null || v === undefined ? null : Number(v);
      if (data.entrega_inicio && data.entrega_fim && data.entrega_fim < data.entrega_inicio) {
        throw new Error('O fim da janela de entrega não pode ser anterior ao início.');
      }
      if (data.start_date && data.end_date < data.start_date) {
        throw new Error('A data de vencimento não pode ser anterior à data de início.');
      }
      const valorTotal = data.price_mechanism === 'fixed' ? Number(data.total_value) || 0 : 0;
      if (data.price_mechanism === 'fixed' && !(valorTotal > 0)) {
        throw new Error(
          'Contrato de preço fixo precisa de valor: informe volume e preço (ou o valor total).'
        );
      }
      const payload: any = {
        numero_contrato: String(data.contract_number || '').trim(),
        tipo: data.type,
        data_inicio: data.start_date,
        data_fim: data.end_date,
        valor_total: valorTotal,
        status: data.status || 'active',
        descricao: String(data.description || '').trim(),
        entrega_inicio: data.entrega_inicio || null,
        entrega_fim: data.entrega_fim || null,
        tolerancia_pct: pct(data.tolerancia_pct, 'A tolerância'),
        multa_pct: pct(data.multa_pct, 'A multa'),
        base_preco: data.base_preco || null,
        rendimento_minimo_pct: pct(data.rendimento_minimo_pct, 'O rendimento mínimo'),
        praca: String(data.praca || '').trim() || null,
        indexador: data.indexador || null,
        indexador_vencimento: String(data.indexador_vencimento || '').trim() || null,
        diferencial_base: numOuNulo(data.diferencial_base),
        prazo_pagamento_dias: numOuNulo(data.prazo_pagamento_dias),
        categoria_animal: String(data.categoria_animal || '').trim() || null,
        ...colunasDoObjeto({
          produto: data.product_name || '',
          quantidade: Number(data.product_quantity) || 0,
          unidade: data.product_unit || 'UN',
          preco: Number(data.product_price) || 0,
          moeda: data.currency === 'USD' ? 'USD' : 'BRL',
          mecanismo: data.price_mechanism || 'fixed',
        }),
        // O parceiro é cliente OU fornecedor: ao trocar, limpa o outro lado.
        cliente_id: data.party_type === 'client' ? data.party_id : null,
        fornecedor_id: data.party_type === 'supplier' ? data.party_id : null,
      };
      if (!payload.numero_contrato) {
        throw new Error('Informe o número do contrato.');
      }
      if (await numeroRepetido(payload.numero_contrato)) {
        throw new Error(
          `Já existe outro contrato com o número ${payload.numero_contrato}. Use um número diferente.`
        );
      }

      if (selectedContract?.id) {
        const { data: atualizados, error } = await supabase
          .from('contratos')
          .update(payload)
          .eq('id', selectedContract.id)
          .eq('tenant_id', activeTenantId)
          .select('id');
        if (error) {
          throw error;
        }
        if (!atualizados || atualizados.length === 0) {
          throw new Error(
            'O contrato não foi alterado: seu perfil não tem permissão de edição em Vendas.'
          );
        }
        return { isUpdate: true, enviadoAprovacao: false };
      }

      const { data: newRecord, error } = await supabase
        .from('contratos')
        .insert([{ ...payload, ...insertPayload }])
        .select()
        .eq('tenant_id', activeTenantId)
        .single();
      if (error) {
        throw error;
      }

      // FRO-19: contrato aberto por "Fechar negócio" marca a oferta como aceita. O contrato já está salvo: uma
      // falha aqui só avisa.
      if (selectedContract?.oferta_id && newRecord?.id) {
        const { error: erroOferta } = await supabase.rpc('mercado_aceitar_oferta' as any, {
          p_oferta: selectedContract.oferta_id,
          p_contrato: newRecord.id,
        });
        if (erroOferta) {
          toast.error('Contrato salvo, mas a oferta não foi marcada como aceita.');
        }
      }

      // A alçada do contrato é decidida pelo servidor (valor de corte em Vendas): ele marca o contrato como
      // pendente e quem tem a ação aprovar decide em Contratos. Aqui só se lê o que voltou.
      return { isUpdate: false, enviadoAprovacao: newRecord?.aprovacao === 'PENDENTE' };
    },
    onSuccess: (result) => {
      queryClient.invalidateQueries({
        queryKey: ['contracts', activeFarmId, activeTenantId, isGlobalMode],
      });
      setIsModalOpen(false);
      toast.success(
        result?.isUpdate
          ? 'Contrato atualizado com sucesso!'
          : result?.enviadoAprovacao
            ? 'Contrato registrado: aguarda a aprovação de quem tem essa permissão.'
            : 'Contrato registrado com sucesso!'
      );
    },
    onError: (err: any) => {
      toast.error(`Erro ao salvar contrato: ${traduzErroVendas(err)}`);
    },
  });

  const handleSubmit = async (data: any) => {
    if (!canCreate && !selectedContract?.id) {
      toast.error(
        'Selecione uma unidade específica para registrar um novo contrato. Em “Todas as fazendas”, a fazenda contratante deve ser definida.'
      );
      return false;
    }
    // Aguarda a gravação: o painel só fecha (e o rascunho só é apagado) se deu certo.
    try {
      await saveMutation.mutateAsync(data);
      return true;
    } catch {
      return false;
    }
  };

  const deleteMutation = useMutation({
    mutationFn: async (id: string) => {
      const { data: apagados, error } = await supabase
        .from('contratos')
        .delete()
        .eq('id', id)
        .eq('tenant_id', activeTenantId)
        .select('id');
      if (error) {
        throw error;
      }
      if (!apagados || apagados.length === 0) {
        throw new Error(
          'O contrato não foi excluído: seu perfil não tem permissão de exclusão em Vendas.'
        );
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({
        queryKey: ['contracts', activeFarmId, activeTenantId, isGlobalMode],
      });
      toast.success('Contrato excluído com sucesso!');
    },
    onError: (err: any) => {
      toast.error(`Erro ao excluir contrato: ${traduzErroVendas(err)}`);
    },
  });

  const handleDelete = async (id: string) => {
    if (!podeExcluir) {
      toast.error('Seu perfil não tem permissão para esta ação em Vendas.');
      return;
    }
    const isConfirmed = await confirm({
      title: 'Atenção',
      description: 'Deseja excluir este contrato?',
      confirmText: 'Confirmar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }
    deleteMutation.mutate(id);
  };

  const handleExport = (format: 'csv' | 'excel' | 'pdf') => {
    const filteredData = contracts.filter((c) => {
      const matchesSearch =
        (c.numero_contrato || '').toLowerCase().includes(searchTerm.toLowerCase()) ||
        (c.parceiros?.nome || c.fornecedores?.nome || '')
          .toLowerCase()
          .includes(searchTerm.toLowerCase());
      const matchesTab = activeTab === 'ACTIVE' ? c.status === 'active' : c.status === 'completed';
      const matchesStatus = filterValues.status === 'all' || c.status === filterValues.status;
      const matchesPriceType =
        filterValues.priceType === 'all' || c.priceType === filterValues.priceType;
      const matchesDate =
        (!filterValues.dateStart || new Date(c.data_inicio) >= new Date(filterValues.dateStart)) &&
        (!filterValues.dateEnd || new Date(c.data_inicio) <= new Date(filterValues.dateEnd));
      return matchesSearch && matchesTab && matchesStatus && matchesPriceType && matchesDate;
    });

    const exportData = filteredData.map((item) => ({
      ID: `#${item.id?.slice(0, 8).toUpperCase()}`,
      Contraparte: item.parceiros?.nome || item.fornecedores?.nome || 'N/A',
      Vigencia: `${formatDateBR(item.data_inicio)} - ${formatDateBR(item.data_fim)}`,
      Tipo: item.tipo || '',
      Objeto: item.objeto
        ? `${item.objeto.produto} ${item.objeto.quantidade ? quantia(item.objeto.quantidade) : ''} ${item.objeto.unidade}`.trim()
        : '',
      Tipo_Preco: item.priceType,
      Moeda: moedaDoContrato(item) === 'USD' ? 'US$' : 'R$',
      Valor_Total: Number(item.valor_total || 0),
      Status: item.status === 'active' ? 'Vigente' : 'Concluído',
    }));

    if (format === 'csv') {
      exportToCSV(exportData, 'contratos_venda');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'contratos_venda');
    } else if (format === 'pdf') {
      exportToPDF(exportData, 'contratos_venda', 'Relatório de Contratos e Hedge de Venda');
    }
  };

  // Aprovação por alçada: o servidor decide quem precisa aprovar; aqui só se mostra e se age.
  const [rejeitando, setRejeitando] = useState<any | null>(null);
  const [motivoRejeicao, setMotivoRejeicao] = useState('');
  const [alcadaAberta, setAlcadaAberta] = useState(false);
  const [alcadaTexto, setAlcadaTexto] = useState('');

  const { data: alcadaAtual } = useQuery({
    queryKey: ['vendas_config_alcada', activeTenantId],
    queryFn: async () => {
      const { data } = await supabase
        .from('vendas_config')
        .select('contrato_alcada_valor')
        .eq('tenant_id', activeTenantId)
        .maybeSingle();
      return data?.contrato_alcada_valor != null ? Number(data.contrato_alcada_valor) : null;
    },
    enabled: !!activeTenantId,
  });

  const decidirMutation = useMutation({
    mutationFn: async ({
      id,
      aprovar,
      motivo,
    }: {
      id: string;
      aprovar: boolean;
      motivo?: string;
    }) => {
      const { error } = await supabase.rpc('decidir_contrato', {
        p_id: id,
        p_aprovar: aprovar,
        p_motivo: motivo || null,
      });
      if (error) {
        throw error;
      }
      return aprovar;
    },
    onSuccess: (aprovou) => {
      queryClient.invalidateQueries({ queryKey: ['contracts'] });
      setRejeitando(null);
      setMotivoRejeicao('');
      toast.success(aprovou ? 'Contrato aprovado.' : 'Contrato rejeitado.');
    },
    onError: (err: any) =>
      toast.error(
        `${err.message ? traduzErroVendas(err) : 'Não foi possível registrar a decisão.'}`
      ),
  });

  const alcadaMutation = useMutation({
    mutationFn: async (valor: number | null) => {
      const { error } = await supabase.rpc('definir_alcada_contrato', { p_valor: valor });
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['vendas_config_alcada'] });
      setAlcadaAberta(false);
      toast.success('Alçada de aprovação atualizada.');
    },
    onError: (err: any) =>
      toast.error(`${err.message ? traduzErroVendas(err) : 'Não foi possível salvar a alçada.'}`),
  });

  const columns = [
    {
      header: 'Contrato / Contraparte',
      accessor: (item: any) => (
        <div
          className="table-cell-title text-left"
          style={{ display: 'flex', flexDirection: 'column', gap: '2px' }}
        >
          <span className="main-text font-bold text-slate-800">
            #{item.id?.slice(0, 8).toUpperCase()}
          </span>
          <span className="sub-meta font-bold text-[10px] text-slate-500">
            {item.parceiros?.nome || 'Cliente não identificado'}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Vigência / Prazo',
      accessor: (item: any) => (
        <div className="table-cell-meta flex flex-col items-center justify-center gap-1 font-semibold text-slate-600">
          <div style={{ display: 'flex', alignItems: 'center', gap: '4px', fontSize: '11px' }}>
            <Calendar size={12} />
            <span>
              {formatDateBR(item.data_inicio)} - {formatDateBR(item.data_fim)}
            </span>
          </div>
          <span className="sub-meta" style={{ fontSize: '9px', color: '#94a3b8', fontWeight: 700 }}>
            Nº do contrato: {item.numero_contrato || 'N/A'}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Objeto / Preço',
      accessor: (item: any) => (
        <div className="flex flex-col gap-1 text-left">
          <span className="font-bold text-slate-800" style={{ fontSize: '12px' }}>
            {item.objeto?.produto || item.tipo || '—'}
          </span>
          <span className="text-[10px] font-bold text-slate-500">
            {item.objeto?.quantidade
              ? `${Number(item.objeto.quantidade).toLocaleString('pt-BR')} ${item.objeto.unidade}`
              : 'Volume não informado'}
            {item.objeto?.preco
              ? ` • ${item.objeto.moeda} ${Number(item.objeto.preco).toLocaleString('pt-BR', { minimumFractionDigits: 2 })}/${item.objeto.unidade}`
              : ''}
          </span>
          <span
            className={`text-[10px] font-black px-1.5 py-0.5 rounded border inline-block w-fit ${
              item.isFixed
                ? 'bg-emerald-50 text-emerald-700 border-emerald-100'
                : 'bg-amber-50 text-amber-700 border-amber-100'
            }`}
          >
            {item.priceType}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Valor Contratado',
      accessor: (item: any) => (
        <div className="flex flex-col items-end gap-1">
          <span className="font-bold text-slate-900" style={{ fontSize: '13px' }}>
            {valorNaMoeda(valorContratado(item), moedaDoContrato(item))}
          </span>
          <span
            className="sub-meta"
            style={{
              fontSize: '9px',
              color: '#94a3b8',
              fontWeight: 700,
            }}
          >
            Valor Total
          </span>
          {(() => {
            const jaFixado = (item.contratos_fixacoes || []).reduce(
              (a: number, f: any) => a + Number(f.quantidade || 0),
              0
            );
            const diferencial = Number(item.diferencial_base) || 0;
            // só o volume que ainda falta fixar está exposto ao mercado
            const m = item.isFixed
              ? null
              : valorAMercado(
                  Number(item.objeto?.quantidade || 0) - jaFixado,
                  item.objeto?.unidade,
                  item.objeto?.produto,
                  boiCepea ? Number(boiCepea.value) : null,
                  diferencial
                );
            return m && boiCepea ? (
              <span
                className="text-[10px] font-bold text-amber-700"
                title={`Volume a fixar × ${formatarCotacao(m.precoArroba)} (boi gordo CEPEA/B3 de ${dataBR(boiCepea.date)}${diferencial ? `, com o diferencial de base de ${formatarCotacao(diferencial)}` : ''}). Estimativa: este preço ainda não foi fixado.`}
              >
                A fixar, a mercado:{' '}
                {m.valor.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}
              </span>
            ) : null;
          })()}
        </div>
      ),
      align: 'right' as const,
    },
    {
      header: 'Status',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <div style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', gap: 4 }}>
            <span className={`status-pill ${item.status === 'active' ? 'active' : 'info'}`}>
              {item.status === 'active' ? 'Vigente' : 'Concluído'}
            </span>
            {item.status !== 'active' && item.encerramento_motivo && (
              <span
                className="status-pill info"
                style={{ fontSize: 9 }}
                title={item.encerramento_obs || ''}
              >
                {item.encerramento_motivo === 'ENTREGA' ? 'Por entrega' : 'Encerrado à mão'}
              </span>
            )}
            {item.aprovacao && item.aprovacao !== 'APROVADO' && (
              <span
                className="status-pill danger"
                title={item.aprovacao_motivo || ''}
                style={{ fontSize: 9 }}
              >
                {item.aprovacao === 'PENDENTE' ? 'Aguarda aprovação' : 'Rejeitado'}
              </span>
            )}
          </div>
        </div>
      ),
      align: 'center' as const,
    },
  ];

  return (
    <div className="contract-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[{ label: 'Vendas', href: '/vendas/dashboard' }, { label: 'Contratos & Hedge' }]}
          />
          <h1 className="page-title">Contratos & Hedge</h1>
          <p className="page-subtitle">
            Gestão de instrumentos contratuais, fixação de preços futuros e rastreabilidade de
            compromissos.
          </p>
        </div>
        <div className="page-actions">
          {podeAprovar && (
            <button
              className="glass-btn secondary"
              onClick={() => {
                setAlcadaTexto(alcadaAtual != null ? String(alcadaAtual) : '');
                setAlcadaAberta(true);
              }}
              title="Valor a partir do qual o contrato precisa de aprovação"
            >
              <Scale size={18} />
              Alçada
            </button>
          )}
          <button className="glass-btn secondary" onClick={() => setIsHedgeModalOpen(true)}>
            <BarChart2 size={18} />
            Simulação hedge
          </button>
          {podeEscrever && (
            <button className="primary-btn" onClick={handleOpenCreate}>
              <Plus size={18} />
              Novo contrato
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
                  icon={ShieldCheck}
                  color=""
                  periodLabel="Periodo Atual"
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
                sparkline={stat.sparkline}
                periodLabel="Periodo Atual"
              />
            ))}
      </div>

      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          <button
            className={`tauze-tab-item ${activeTab === 'ACTIVE' ? 'active' : ''}`}
            onClick={() => setActiveTab('ACTIVE')}
          >
            Vigentes
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'COMPLETED' ? 'active' : ''}`}
            onClick={() => setActiveTab('COMPLETED')}
          >
            Encerrados
          </button>
        </div>

        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Buscar por número do contrato ou contraparte..."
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
                const menu = document.getElementById('export-menu-contracts');
                if (menu) {
                  menu.classList.toggle('active');
                }
              }}
            >
              <FileText size={20} />
            </button>
            <div id="export-menu-contracts" className="export-menu">
              <button
                onClick={() => {
                  handleExport('csv');
                  document.getElementById('export-menu-contracts')?.classList.remove('active');
                }}
              >
                Excel (.CSV)
              </button>
              <button
                onClick={() => {
                  handleExport('excel');
                  document.getElementById('export-menu-contracts')?.classList.remove('active');
                }}
              >
                Excel (.xlsx)
              </button>
              <button
                onClick={() => {
                  handleExport('pdf');
                  document.getElementById('export-menu-contracts')?.classList.remove('active');
                }}
              >
                PDF
              </button>
            </div>
          </div>
        </div>
      </div>

      <ContractFilterModal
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
            filterValues.priceType === 'all' &&
            !filterValues.dateStart &&
            !filterValues.dateEnd ? (
              <EmptyState
                title={
                  activeTab === 'ACTIVE' ? 'Nenhum contrato vigente' : 'Nenhum contrato encerrado'
                }
                description={
                  activeTab === 'ACTIVE'
                    ? 'Você não possui contratos de venda ou hedge ativos no momento.'
                    : 'Não há histórico de contratos encerrados.'
                }
                actionLabel={activeTab === 'ACTIVE' && podeEscrever ? 'Novo Contrato' : undefined}
                onAction={activeTab === 'ACTIVE' && podeEscrever ? handleOpenCreate : undefined}
                icon={ShieldCheck}
              />
            ) : (
              <EmptyState
                title="Nenhum registro encontrado"
                description="Sua busca não retornou resultados."
                icon={Search}
              />
            )
          }
          data={contracts.filter((c) => {
            const matchesSearch =
              (c.numero_contrato || '').toLowerCase().includes(searchTerm.toLowerCase()) ||
              (c.parceiros?.nome || c.fornecedores?.nome || '')
                .toLowerCase()
                .includes(searchTerm.toLowerCase());
            const matchesTab =
              activeTab === 'ACTIVE' ? c.status === 'active' : c.status === 'completed';

            const matchesStatus = filterValues.status === 'all' || c.status === filterValues.status;
            const matchesPriceType =
              filterValues.priceType === 'all' || c.priceType === filterValues.priceType;
            const matchesDate =
              (!filterValues.dateStart ||
                new Date(c.data_inicio) >= new Date(filterValues.dateStart)) &&
              (!filterValues.dateEnd || new Date(c.data_inicio) <= new Date(filterValues.dateEnd));

            return matchesSearch && matchesTab && matchesStatus && matchesPriceType && matchesDate;
          })}
          columns={columns}
          loading={loading}
          hideHeader={true}
          actions={(item) => (
            <div className="modern-actions">
              <button
                className="action-dot info"
                onClick={() => setExecutionContract(item)}
                title="Execução: entregas e fixações"
              >
                <Layers size={18} />
              </button>
              {podeAprovar &&
                item.aprovacao === 'PENDENTE' &&
                item.aprovacao_solicitada_por !== user?.id && (
                  <>
                    <button
                      className="action-dot success"
                      onClick={() => decidirMutation.mutate({ id: item.id, aprovar: true })}
                      title="Aprovar contrato"
                    >
                      <Check size={18} />
                    </button>
                    <button
                      className="action-dot delete"
                      onClick={() => {
                        setMotivoRejeicao('');
                        setRejeitando(item);
                      }}
                      title="Rejeitar contrato"
                    >
                      <X size={18} />
                    </button>
                  </>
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

      <ContractForm
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        actionId={formActionId}
        onSubmit={handleSubmit}
        initialData={selectedContract}
      />

      <HedgeSimulationModal isOpen={isHedgeModalOpen} onClose={() => setIsHedgeModalOpen(false)} />

      {rejeitando && (
        <div
          role="dialog"
          aria-modal="true"
          aria-label="Rejeitar contrato"
          style={{
            position: 'fixed',
            inset: 0,
            background: 'rgba(15,23,42,0.5)',
            zIndex: 1000,
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
          }}
          onClick={() => setRejeitando(null)}
        >
          <div
            style={{
              background: 'hsl(var(--bg-card, 0 0% 100%))',
              borderRadius: 12,
              padding: 24,
              width: 440,
              maxWidth: '92vw',
            }}
            onClick={(e) => e.stopPropagation()}
          >
            <h3 style={{ margin: 0, fontSize: 16, fontWeight: 800 }}>Rejeitar contrato</h3>
            <p style={{ fontSize: 13, color: 'hsl(var(--text-muted))' }}>
              O contrato fica como rejeitado, com o motivo registrado. Editar valor, volume ou preço
              o reenvia para aprovação.
            </p>
            <textarea
              autoFocus
              rows={3}
              placeholder="Motivo da rejeição (mínimo 5 caracteres)"
              value={motivoRejeicao}
              onChange={(e) => setMotivoRejeicao(e.target.value)}
              style={{
                width: '100%',
                padding: 8,
                borderRadius: 8,
                border: '1px solid hsl(var(--border))',
              }}
            />
            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8, marginTop: 12 }}>
              <button className="secondary-btn" onClick={() => setRejeitando(null)}>
                Voltar
              </button>
              <button
                className="primary-btn"
                disabled={decidirMutation.isPending || motivoRejeicao.trim().length < 5}
                onClick={() =>
                  decidirMutation.mutate({
                    id: rejeitando.id,
                    aprovar: false,
                    motivo: motivoRejeicao.trim(),
                  })
                }
              >
                Rejeitar contrato
              </button>
            </div>
          </div>
        </div>
      )}

      {alcadaAberta && (
        <div
          role="dialog"
          aria-modal="true"
          aria-label="Alçada de aprovação de contratos"
          style={{
            position: 'fixed',
            inset: 0,
            background: 'rgba(15,23,42,0.5)',
            zIndex: 1000,
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
          }}
          onClick={() => setAlcadaAberta(false)}
        >
          <div
            style={{
              background: 'hsl(var(--bg-card, 0 0% 100%))',
              borderRadius: 12,
              padding: 24,
              width: 440,
              maxWidth: '92vw',
            }}
            onClick={(e) => e.stopPropagation()}
          >
            <h3 style={{ margin: 0, fontSize: 16, fontWeight: 800 }}>
              Alçada de aprovação de contratos
            </h3>
            <p style={{ fontSize: 13, color: 'hsl(var(--text-muted))' }}>
              Contratos de venda com valor igual ou acima deste valor ficam pendentes até outra
              pessoa com permissão de aprovar liberá-los. No contrato com preço a fixar, vale o
              volume vezes o preço de referência; sem esse preço, sempre pede aprovação. Vazio ou
              zero desliga a aprovação.
            </p>
            <CampoNumero
              className="tauze-input"
              min="0"
              placeholder="Valor de corte (R$) — vazio = sem aprovação"
              value={alcadaTexto}
              onChange={(e) => setAlcadaTexto(e.target.value)}
              style={{ width: '100%' }}
            />
            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8, marginTop: 12 }}>
              <button className="secondary-btn" onClick={() => setAlcadaAberta(false)}>
                Voltar
              </button>
              <button
                className="primary-btn"
                disabled={alcadaMutation.isPending}
                onClick={() =>
                  alcadaMutation.mutate(alcadaTexto.trim() === '' ? null : Number(alcadaTexto))
                }
              >
                Salvar alçada
              </button>
            </div>
          </div>
        </div>
      )}

      <ContractExecutionModal
        isOpen={!!executionContract}
        onClose={() => setExecutionContract(null)}
        contrato={executionContract}
        podeEscrever={podeEscrever}
        podeExcluir={podeExcluir}
        onAlterado={() => queryClient.invalidateQueries({ queryKey: ['contracts'] })}
      />
    </div>
  );
};
