import React, { useState, useEffect, useMemo, useRef } from 'react';
import { formatCurrency } from '../../utils/format';
import { usePersistentState } from '../../hooks/usePersistentState';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';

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
  FileText,
  Plus,
  Search,
  Download,
  ExternalLink,
  CheckCircle2,
  AlertCircle,
  Clock,
  Building2,
  Calendar,
  DollarSign,
  ChevronRight,
  MoreVertical,
  ShieldCheck,
  Trash2,
  Ban,
  Printer,
  History,
  Filter,
  Activity,
} from 'lucide-react';
import { motion } from 'framer-motion';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { supabase } from '../../lib/supabase';
import { traduzErroVendas } from '../../lib/vendasErros';
import { useTenant } from '../../contexts/TenantContext';
import { OutputInvoiceForm } from '../../components/Forms/OutputInvoiceForm';
import { HistoryModal } from '../../components/Modals/HistoryModal';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { OutputInvoiceFilterModal } from './components/OutputInvoiceFilterModal';
import { EmptyState } from '../../components/Feedback/EmptyState';
import toast from 'react-hot-toast';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useConfirm } from '../../contexts/ConfirmContext';
import { hasDraftForKey } from '../../hooks/useFormDraft';
import { formatDateBR } from '../../utils/date';
import { usePermissions } from '../../hooks/usePermissions';

export const Invoices: React.FC = () => {
  const { can } = usePermissions();
  const podeEscrever = can('comercial', 'write');
  const podeExcluir = can('comercial', 'delete');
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
  const [searchParams, setSearchParams] = useSearchParams();
  const activeTab = (searchParams.get('tab') as 'ISSUED' | 'CANCELED') || 'ISSUED';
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
  const [selectedInvoice, setSelectedInvoice] = useState<any>(null);
  // VEN-03: "Faturar" no pedido chega aqui com ?pedido=<id> e abre a nota já ligada a ele.
  const [pedidoParaFaturar, setPedidoParaFaturar] = useState<string | null>(null);
  const [isHistoryModalOpen, setIsHistoryModalOpen] = usePersistentState(
    'Invoices_isHistoryModalOpen',
    false
  );
  const [historyItems, setHistoryItems] = useState<any[]>([]);
  const [historyLoading, setHistoryLoading] = useState(false);
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'Invoices_showAdvancedFilters',
    false
  );
  const [filterValues, setFilterValues] = useState({
    status: 'all',
    minAmount: 0,
    maxAmount: 1000000,
    dateStart: '',
    dateEnd: '',
    onlyConciliated: false,
  });

  // Auto-reabrir: restaura formulário se existe rascunho (usuário navegou sem cancelar)
  useEffect(() => {
    if (!activeTenantId || isModalOpen) {
      return;
    }
    if (hasDraftForKey(`output_invoice_form_${activeTenantId}`)) {
      queueMicrotask(() => setIsModalOpen(true));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId]);

  const {
    data: invoices = [],
    isLoading: loading,
    error,
  } = useQuery({
    queryKey: ['invoices', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      let query = supabase
        .from('notas_saida')
        .select('*, parceiros(nome)')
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

      // Vínculo financeiro REAL: a nota só tem financeiro se existir título gerado por ela
      // (o elo é a descrição "NF Saída <número> - Parcela ..." + cliente, como na exclusão).
      const { data: titulos } = await supabase
        .from('contas_receber')
        .select('cliente_id, descricao, nota_saida_id')
        .eq('tenant_id', activeTenantId)
        .or('nota_saida_id.not.is.null,descricao.ilike.NF Saída %')
        .limit(5000);
      const comFinanceiro = new Set(
        (titulos || []).map((t) => {
          if (t.nota_saida_id) {
            return `id|${t.nota_saida_id}`;
          }
          const m = /^NF Saída (.+?) - Parcela/.exec(t.descricao || '');
          return m ? `${t.cliente_id}|${m[1]}` : '';
        })
      );

      // FIN-09: quanto do título da nota já foi recebido (Recebido / Parcial / Em aberto).
      const { data: receb } = await supabase
        .from('vw_nota_saida_recebimento')
        .select('nota_saida_id, situacao')
        .in(
          'nota_saida_id',
          data.map((n) => n.id)
        );
      const situacaoPorNota = new Map(
        (receb || []).map((r) => [String(r.nota_saida_id), String(r.situacao)])
      );

      return data.map((inv) => ({
        ...inv,
        recebimento: situacaoPorNota.get(inv.id) || null,
        parceiros: inv.parceiros || { nome: 'N/A' },
        retencoes:
          Number(inv.iss_retido || 0) +
          Number(inv.irrf_retido || 0) +
          Number(inv.csll_retido || 0) +
          Number(inv.pis_retido || 0) +
          Number(inv.cofins_retido || 0) +
          Number(inv.inss_retido || 0),
        hasFinancialLink:
          comFinanceiro.has(`id|${inv.id}`) ||
          comFinanceiro.has(`${inv.cliente_id}|${inv.numero_nota}`),
      }));
    },
    enabled: isGlobalMode ? !!activeTenantId : !!activeFarmId,
  });

  const stats = useMemo(() => {
    if (!invoices || invoices.length === 0) {
      return [
        {
          label: 'Faturamento Bruto',
          value: '---',
          icon: DollarSign,
          color: '#10b981',
          progress: 0,
          change: 'Sem dados',
          trend: 'up' as const,
          sparkline: [],
        },
        {
          label: 'Retenções na Fonte',
          value: '---',
          icon: ShieldCheck,
          color: '#ef4444',
          progress: 0,
          change: 'Sem dados',
          sparkline: [],
        },
        {
          label: 'Notas Registradas',
          value: '---',
          icon: CheckCircle2,
          color: '#3b82f6',
          progress: 0,
          change: 'Sem dados',
          sparkline: [],
        },
        {
          label: 'Nota de Maior Valor',
          value: '---',
          icon: Activity,
          color: '#f59e0b',
          progress: 0,
          change: 'Sem dados',
          sparkline: [],
        },
      ];
    }
    // Indicadores do MÊS ATUAL (o rótulo do cartão diz "Mês Atual"; antes somava as 500 notas).
    const hoje = new Date();
    const prefixoMes = `${hoje.getFullYear()}-${String(hoje.getMonth() + 1).padStart(2, '0')}`;
    const doMes = invoices.filter(
      (d: any) => d.status !== 'canceled' && String(d.data_emissao || '').startsWith(prefixoMes)
    );
    const totalValor = doMes.reduce(
      (acc: number, curr: any) => acc + Number(curr.valor_total || 0),
      0
    );
    const totalRetencoes = doMes.reduce(
      (acc: number, curr: any) => acc + Number(curr.retencoes || 0),
      0
    );
    const semFinanceiro = doMes.filter((d: any) => !d.hasFinancialLink).length;
    const maiorNota = doMes.reduce(
      (acc: number, d: any) => Math.max(acc, Number(d.valor_total || 0)),
      0
    );
    const serie = buildSparkline(invoices || [], 'data_emissao', 'valor_total');

    return [
      {
        label: 'Faturamento Bruto',
        value:
          totalValor > 0
            ? totalValor.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })
            : '---',
        icon: DollarSign,
        color: '#10b981',
        progress: totalValor > 0 ? 100 : 0,
        change: totalValor > 0 ? 'Notas registradas no mês' : 'Sem notas no mês',
        trend: 'up' as const,
        sparkline: serie,
      },
      {
        label: 'Retenções na Fonte',
        value:
          totalRetencoes > 0
            ? totalRetencoes.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })
            : 'R$ 0,00',
        icon: ShieldCheck,
        color: '#ef4444',
        progress: totalValor > 0 ? (totalRetencoes / totalValor) * 100 : 0,
        change:
          totalValor > 0
            ? `${((totalRetencoes / totalValor) * 100).toFixed(1)}% do faturamento (informado nas notas)`
            : 'Sem dados',
        sparkline: serie,
      },
      {
        label: 'Notas Registradas',
        value: String(doMes.length),
        icon: CheckCircle2,
        color: '#3b82f6',
        progress: doMes.length > 0 ? ((doMes.length - semFinanceiro) / doMes.length) * 100 : 0,
        change:
          doMes.length === 0
            ? 'Sem notas no mês'
            : semFinanceiro > 0
              ? `${semFinanceiro} sem título a receber`
              : 'Todas com título a receber',
        sparkline: serie,
      },
      {
        label: 'Nota de Maior Valor',
        value:
          maiorNota > 0
            ? maiorNota.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })
            : '---',
        icon: Activity,
        color: '#f59e0b',
        progress: 0,
        change: doMes.length > 0 ? 'Maior nota do mês' : 'Sem dados',
        sparkline: serie,
      },
    ];
  }, [invoices]);

  const handleOpenCreate = () => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para esta ação em Vendas.');
      return;
    }
    if (!canCreate) {
      toast.error(
        'Selecione uma unidade específica (fazenda) para registrar uma nota. No modo Visão Global não há fazenda emitente.'
      );
      return;
    }
    setSelectedInvoice(null);
    setPedidoParaFaturar(null);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  const pedidoDaUrl = searchParams.get('pedido');
  useEffect(() => {
    if (!pedidoDaUrl || !podeEscrever || !canCreate) {
      return;
    }
    queueMicrotask(() => {
      setSelectedInvoice(null);
      setPedidoParaFaturar(pedidoDaUrl);
      setFormActionId(Date.now());
      setIsModalOpen(true);
      setSearchParams(
        (prev) => {
          const n = new URLSearchParams(prev);
          n.delete('pedido');
          return n;
        },
        { replace: true }
      );
    });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [pedidoDaUrl, podeEscrever, canCreate]);

  const chaveIdem = useRef<string>(crypto.randomUUID());
  const saveMutation = useMutation({
    mutationFn: async (data: any) => {
      // O formulário traz "Gerado pela SEFAZ"/"Automático" como número padrão: vazio = o servidor
      // gera o próximo número da empresa (sequência atômica, sem repetir entre usuários).
      const numeroPadrao = (n?: string) =>
        !n || n.trim() === '' || n === 'Gerado pela SEFAZ' || n === 'Automático';
      const numeroNota: string = numeroPadrao(data.invoice_number)
        ? ''
        : data.invoice_number.trim();

      const payload = {
        numero_nota: numeroNota,
        serie: data.series,
        cliente_id: data.client_id,
        natureza_operacao: data.nature_of_operation,
        data_emissao: data.date,
        valor_total: parseFloat(data.total_value),
        transportadora: data.transport_company || null,
        observacoes:
          [
            data.description?.trim(),
            [
              data.freight_type ? `Frete: ${data.freight_type}` : '',
              data.vehicle_plate ? `Placa: ${data.vehicle_plate}` : '',
              data.gross_weight ? `Peso bruto: ${data.gross_weight} kg` : '',
            ]
              .filter(Boolean)
              .join(' | '),
          ]
            .filter(Boolean)
            .join('\n') || null,
        status: 'authorized',
        iss_retido: data.iss_retido,
        irrf_retido: data.irrf_retido,
        csll_retido: data.csll_retido,
        pis_retido: data.pis_retido,
        cofins_retido: data.cofins_retido,
        inss_retido: data.inss_retido,
        valor_liquido: data.valor_liquido,
        modelo_fiscal: data.modelo_fiscal,
        pedido_id: data.sales_order_id || null,
        romaneio_id: data.romaneio_id || null,
        contrato_id: data.contrato_id || null,
      };
      // Venda de animais: valor e Funrural vêm do ACERTO do romaneio (servidor), não da digitação.
      let romaneio: any = null;
      if (data.romaneio_id) {
        const { data: rom, error: romErr } = await supabase
          .from('romaneios')
          .select('id, codigo, valor_bruto, valor_funrural, valor_liquido, acerto_data, gta_numero')
          .eq('id', data.romaneio_id)
          .eq('tenant_id', activeTenantId)
          .single();
        if (romErr || !rom) {
          throw new Error('Romaneio não encontrado.');
        }
        if (!rom.acerto_data || !(Number(rom.valor_bruto) > 0)) {
          throw new Error(
            'O romaneio ainda não tem acerto com valor: faça o acerto antes de emitir a nota.'
          );
        }
        if (!String(rom.gta_numero || '').trim()) {
          throw new Error(
            `O romaneio ${rom.codigo} não tem GTA: informe o número da GTA no romaneio antes de emitir a nota.`
          );
        }
        const { count: jaTem } = await supabase
          .from('notas_saida')
          .select('id', { count: 'exact', head: true })
          .eq('tenant_id', activeTenantId)
          .eq('romaneio_id', rom.id);
        if ((jaTem ?? 0) > 0) {
          throw new Error(`O romaneio ${rom.codigo} já tem nota de saída.`);
        }
        romaneio = rom;
        Object.assign(payload, {
          valor_total: Number(rom.valor_bruto),
          funrural_retido: Number(rom.valor_funrural || 0),
          valor_liquido: Number(rom.valor_liquido ?? rom.valor_bruto),
          natureza_operacao: 'Venda de Animais (Romaneio)',
        });
      }

      // Get client name for analytics
      let clientName = 'N/A';
      if (payload.cliente_id) {
        const { data: clientData } = await supabase
          .from('parceiros')
          .select('nome')
          .eq('tenant_id', activeTenantId)
          .eq('id', payload.cliente_id)
          .single();
        if (clientData) {
          clientName = clientData.nome;
        }
      }

      // Item de estoque sem depósito não baixa saldo (o razão passou a recusar): barra antes
      // de gravar a nota.
      const semDeposito = (data.itens || []).filter(
        (item: any) =>
          item.produto_id && item.quantidade > 0 && item.is_storable && !item.deposito_id
      );
      if (semDeposito.length > 0) {
        throw new Error(
          'Informe o depósito de saída de todos os itens de estoque antes de emitir a nota.'
        );
      }

      // Tudo em UMA transação no servidor: nota + itens + baixa de estoque + títulos (+ pedido
      // entregue). Falhou em qualquer ponto, nada fica gravado. O servidor também confere
      // número duplicado e limite de crédito.
      const tenantNota = activeFarmId ? activeTenantId : insertPayload.tenant_id;
      const fazendaNota = activeFarmId ? activeFarmId : insertPayload.fazenda_id;

      let itensRpc: any[] = [];
      let titulosRpc: any[] = [];
      if (!romaneio) {
        itensRpc = (data.itens || [])
          .filter((item: any) => item.produto_id && item.quantidade > 0)
          .map((item: any) => ({
            produto_id: item.produto_id,
            deposito_id: item.deposito_id || null,
            descricao: item.nome || null,
            ncm: item.xml_ncm || null,
            quantidade: Number(item.quantidade),
            unidade: item.unidade || null,
            preco_unitario: Number(item.preco_unitario || 0),
            desconto: Number(item.desconto || 0),
            despesa_adicional: Number(item.despesa_adicional || 0),
            total: Number(item.total || 0),
            is_storable: !!item.is_storable,
            embalagem_fator: item.embalagem_fator || null,
          }));
        if (data.generate_financial) {
          if (data.payment_condition === 'vista') {
            titulosRpc.push({
              descricao: 'Parcela Única (À Vista)',
              valor_total: data.valor_liquido || payload.valor_total,
              data_vencimento: payload.data_emissao,
              metodo_recebimento: data.payment_method || 'Boleto',
            });
          } else if (data.installmentsList && data.installmentsList.length > 0) {
            titulosRpc = data.installmentsList.map((inst: any) => ({
              descricao: `Parcela ${inst.id}`,
              valor_total: inst.value,
              data_vencimento: inst.dueDate,
              metodo_recebimento: data.payment_method || 'Boleto',
            }));
          }
        }
      }

      const { data: rpcRes, error: rpcErr } = await supabase.rpc('registrar_nota_saida_idem', {
        p_chave: chaveIdem.current,
        p_nota: { ...payload, tenant_id: tenantNota, fazenda_id: fazendaNota },
        p_itens: itensRpc,
        p_titulos: titulosRpc,
      });
      if (rpcErr) {
        throw rpcErr;
      }
      payload.numero_nota = rpcRes?.numero_nota || payload.numero_nota;
      const pedidoNaoAtualizado = !!payload.pedido_id && rpcRes?.pedido_atualizado === false;

      const avisoDivergencia = (rpcRes?.aviso_divergencia ?? null) as {
        valor_nota: number;
        base_acerto: number;
        base_origem: string;
        diferenca: number;
      } | null;

      return { isUpdate: false, payload, clientName, pedidoNaoAtualizado, avisoDivergencia };
    },
    onSuccess: (result) => {
      // PCT-38/INT-20: nota nova = chave nova (reenvio da mesma nota reaproveita a chave)
      chaveIdem.current = crypto.randomUUID();
      queryClient.invalidateQueries({
        queryKey: ['invoices', activeFarmId, activeTenantId, isGlobalMode],
      });
      queryClient.invalidateQueries({ queryKey: ['pedidos-venda'] });
      setIsModalOpen(false);

      const isUpdate = result?.isUpdate;
      const payload = result?.payload;
      const clientName = result?.clientName;

      toast.success(
        isUpdate ? 'Nota fiscal atualizada com sucesso!' : 'Nota registrada com sucesso!'
      );
      // PCT-38/INT-22: só avisa; a nota do produtor sai pelo valor da venda e o líquido só aparece no acerto
      if (result && 'avisoDivergencia' in result && result.avisoDivergencia) {
        const a = result.avisoDivergencia;
        toast(
          `O valor da nota (${formatCurrency(a.valor_nota)}) difere do ${a.base_origem === 'acerto' ? 'bruto + bonificações do acerto' : 'valor estimado do romaneio'} (${formatCurrency(a.base_acerto)}): diferença de ${formatCurrency(a.diferenca)}. A nota foi registrada e a divergência ficou anotada.`,
          { icon: '⚠️', duration: 10000 }
        );
      }
      if (result && 'pedidoNaoAtualizado' in result && result.pedidoNaoAtualizado) {
        toast(
          'A nota foi registrada, mas o pedido de origem continua pendente: seu perfil não pode alterar pedidos. Peça a quem tem permissão para marcá-lo como entregue.',
          { icon: '⚠️', duration: 8000 }
        );
      }

      // Track sale completion event (only for new invoices)
      if (!isUpdate && payload) {
        import('../../lib/analytics').then(({ analytics }) => {
          analytics.saleCompleted({
            valor: payload.valor_liquido || payload.valor_total,
            cliente: clientName || 'N/A',
            tipo: payload.natureza_operacao || 'Venda',
          });
        });
      }
    },
    onError: (err: any) => {
      toast.error(`❌ Erro ao salvar nota fiscal: ${traduzErroVendas(err)}`);
    },
  });

  const handleSubmit = async (data: any) => {
    if (!canCreate) {
      toast.error(
        '⚠️ Selecione uma unidade específica para registrar uma nota fiscal. No modo Visão Global, a fazenda emitente deve ser definida.'
      );
      return false;
    }
    // Aguarda a gravação: o formulário só fecha (e apaga o rascunho) se deu certo.
    try {
      await saveMutation.mutateAsync(data);
      return true;
    } catch {
      return false;
    }
  };

  const deleteMutation = useMutation({
    mutationFn: async (id: string) => {
      // 1. Fetch invoice details to find associated records
      const { data: invoice } = await supabase
        .from('notas_saida')
        .select('numero_nota, cliente_id, romaneio_id')
        .eq('tenant_id', activeTenantId)
        .eq('id', id)
        .single();

      if (!invoice) {
        throw new Error('Nota fiscal não encontrada');
      }

      if (invoice.romaneio_id) {
        // Nota de venda de animais: o título pertence ao romaneio; só desfaz a ligação.
        const { error: desligaErr } = await supabase
          .from('contas_receber')
          .update({ nota_saida_id: null })
          .eq('tenant_id', activeTenantId)
          .eq('nota_saida_id', id);
        if (desligaErr) {
          throw desligaErr;
        }
      } else if (invoice.numero_nota) {
        // 1.5. Check if any associated contas a receber is already paid
        const [porId, porTexto] = await Promise.all([
          supabase
            .from('contas_receber')
            .select('status')
            .eq('tenant_id', activeTenantId)
            .eq('nota_saida_id', id),
          supabase
            .from('contas_receber')
            .select('status')
            .eq('tenant_id', activeTenantId)
            .eq('cliente_id', invoice.cliente_id)
            .is('nota_saida_id', null)
            .ilike('descricao', `NF Saída ${invoice.numero_nota} - Parcela%`),
        ]);
        const fetchFinError = porId.error || porTexto.error;
        const financeRecords = [...(porId.data || []), ...(porTexto.data || [])];

        if (fetchFinError) {
          throw fetchFinError;
        }

        if (
          financeRecords &&
          financeRecords.some(
            (r) =>
              r.status &&
              (r.status.toUpperCase() === 'PAGO' || r.status.toUpperCase() === 'RECEBIDO')
          )
        ) {
          throw new Error(
            'Não é possível excluir a nota fiscal pois existem parcelas já recebidas. Cancele o recebimento no financeiro primeiro.'
          );
        }

        // 2. Devolve o estoque da nota por estorno ANTES de apagar o financeiro (o razão é
        // imutável: DELETE é bloqueado e o erro era engolido, deixando o estoque baixado
        // depois de excluir a nota). Se falhar, nada é excluído.
        // Origem com o id da nota; notas antigas (sem sufixo) só são buscadas pelo formato legado
        // quando o número é real, nunca pelo texto padrão repetido entre notas.
        const origens = [`Nota Fiscal Saída ${invoice.numero_nota} #${id.slice(0, 8)}`];
        const { count: mesmoNumero } = await supabase
          .from('notas_saida')
          .select('id', { count: 'exact', head: true })
          .eq('tenant_id', activeTenantId)
          .eq('numero_nota', invoice.numero_nota);
        if (invoice.numero_nota !== 'Gerado pela SEFAZ' || (mesmoNumero ?? 0) <= 1) {
          origens.push(`Nota Fiscal Saída ${invoice.numero_nota}`);
        }
        let estornoError: { message: string } | null = null;
        for (const origem of origens) {
          const { error: e } = await supabase.rpc('estornar_movimentacoes_por_origem', {
            p_tenant_id: activeTenantId,
            p_origem_destino: origem,
            p_tipo: 'SAIDA',
          });
          if (e) {
            estornoError = e;
            break;
          }
        }
        if (estornoError) {
          // O servidor só devolve o estoque de nota de saída pelo cancelamento (cancelar_nota_saida).
          if (estornoError.message.includes('ESTORNO_PELO_DOCUMENTO')) {
            throw new Error(
              'Esta nota baixou estoque. Use "Cancelar nota": ela devolve o estoque e cancela os títulos a receber.'
            );
          }
          throw new Error(
            `Não foi possível devolver o estoque da nota: ${estornoError.message.replace(/^BLOQUEIO DE ESTORNO: /, '')}`
          );
        }

        // 3. Delete associated contas a receber
        const delId = await supabase
          .from('contas_receber')
          .delete()
          .eq('tenant_id', activeTenantId)
          .eq('nota_saida_id', id);
        const delTexto = await supabase
          .from('contas_receber')
          .delete()
          .eq('tenant_id', activeTenantId)
          .eq('cliente_id', invoice.cliente_id)
          .is('nota_saida_id', null)
          .ilike('descricao', `NF Saída ${invoice.numero_nota} - Parcela%`);
        const finError = delId.error || delTexto.error;

        if (finError) {
          throw new Error(
            `O estoque da nota foi devolvido, mas os títulos a receber não puderam ser excluídos: ${finError.message}`
          );
        }
      }

      // 4. Delete the invoice
      const { data: apagadas, error } = await supabase
        .from('notas_saida')
        .delete()
        .eq('id', id)
        .select('id');
      if (error) {
        throw error;
      }
      if (!apagadas || apagadas.length === 0) {
        throw new Error(
          'A nota não foi excluída: seu perfil não tem permissão de exclusão em Vendas (o estoque já pode ter sido devolvido).'
        );
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({
        queryKey: ['invoices', activeFarmId, activeTenantId, isGlobalMode],
      });
      toast.success('Nota fiscal excluída com sucesso!');
    },
    onError: (err: any) => {
      toast.error(`❌ Erro ao excluir nota fiscal: ${traduzErroVendas(err)}`);
    },
  });

  const handleDelete = async (id: string) => {
    if (!podeExcluir) {
      toast.error('Seu perfil não tem permissão para esta ação em Vendas.');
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
    deleteMutation.mutate(id);
  };

  // Cancelamento INTERNO (sem SEFAZ): estorna estoque, cancela títulos pendentes, registra o
  // evento e devolve o pedido para pendente. Feito numa transação no servidor.
  const [cancelTarget, setCancelTarget] = React.useState<any | null>(null);
  const [cancelMotivo, setCancelMotivo] = React.useState('');

  const cancelMutation = useMutation({
    mutationFn: async ({ id, motivo }: { id: string; motivo: string }) => {
      const { error } = await supabase.rpc('cancelar_nota_saida', {
        p_nota_id: id,
        p_motivo: motivo,
      });
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['invoices'] });
      queryClient.invalidateQueries({ queryKey: ['pedidos-venda'] });
      queryClient.invalidateQueries({ queryKey: ['contas_receber'] });
      setCancelTarget(null);
      setCancelMotivo('');
      toast.success('Nota cancelada: estoque devolvido e títulos pendentes cancelados.');
    },
    onError: (err: any) =>
      toast.error(
        `❌ ${err.message ? traduzErroVendas(err) : 'Não foi possível cancelar a nota.'}`
      ),
  });

  const handleAbrirCancelamento = (inv: any) => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para esta ação em Vendas.');
      return;
    }
    setCancelMotivo('');
    setCancelTarget(inv);
  };

  // Espelho para impressão (documento interno, SEM valor fiscal).
  const handleImprimir = async (inv: any) => {
    const [{ data: itens }, { data: titulos }] = await Promise.all([
      supabase
        .from('notas_saida_itens')
        .select('descricao, quantidade, unidade, preco_unitario, desconto, total')
        .eq('nota_id', inv.id)
        .order('created_at'),
      supabase
        .from('contas_receber')
        .select('descricao, valor_total, data_vencimento, status')
        .eq('nota_saida_id', inv.id)
        .order('data_vencimento'),
    ]);
    const brl = (v: any) =>
      Number(v || 0).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
    const esc = (v: any) =>
      String(v ?? '').replace(
        /[&<>"]/g,
        (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c] as string
      );
    const linhasItens = (itens || [])
      .map(
        (i: any) =>
          `<tr><td>${esc(i.descricao)}</td><td>${esc(i.quantidade)} ${esc(i.unidade)}</td><td>${brl(i.preco_unitario)}</td><td>${brl(i.total)}</td></tr>`
      )
      .join('');
    const linhasTitulos = (titulos || [])
      .map(
        (t: any) =>
          `<tr><td>${esc(t.descricao)}</td><td>${esc(formatDateBR(t.data_vencimento))}</td><td>${brl(t.valor_total)}</td><td>${esc(t.status)}</td></tr>`
      )
      .join('');
    const w = window.open('', '_blank', 'width=900,height=700');
    if (!w) {
      toast.error('O navegador bloqueou a janela de impressão. Libere pop-ups para este site.');
      return;
    }
    w.document
      .write(`<!doctype html><html><head><meta charset="utf-8"><title>Nota ${esc(inv.numero_nota)}</title>
<style>body{font-family:Arial,sans-serif;padding:24px;color:#111}h1{font-size:18px;margin:0}table{width:100%;border-collapse:collapse;margin:12px 0}
td,th{border:1px solid #ccc;padding:6px;font-size:12px;text-align:left}.aviso{margin-top:16px;font-size:11px;color:#a00;font-weight:bold}</style></head><body>
<h1>Nota de saída ${esc(inv.numero_nota)}${inv.serie ? ` • série ${esc(inv.serie)}` : ''}${inv.status === 'canceled' ? ' (CANCELADA)' : ''}</h1>
<p>Cliente: ${esc(inv.parceiros?.nome || '-')}<br>Emissão: ${esc(formatDateBR(inv.data_emissao))} • Natureza: ${esc(inv.natureza_operacao || '-')}<br>
Valor total: ${brl(inv.valor_total)} • Líquido: ${brl(inv.valor_liquido)}</p>
<h3>Itens</h3><table><tr><th>Descrição</th><th>Qtd</th><th>Preço</th><th>Total</th></tr>${linhasItens || '<tr><td colspan="4">Sem itens gravados (venda de animais pelo romaneio)</td></tr>'}</table>
<h3>Títulos a receber</h3><table><tr><th>Descrição</th><th>Vencimento</th><th>Valor</th><th>Situação</th></tr>${linhasTitulos || '<tr><td colspan="4">Sem títulos</td></tr>'}</table>
<p class="aviso">DOCUMENTO INTERNO — SEM VALOR FISCAL. Não substitui a NF-e.</p>
<script>window.onload=function(){window.print()}</script></body></html>`);
    w.document.close();
  };

  const handleViewDetails = async (inv: any) => {
    setIsHistoryModalOpen(true);
    setHistoryLoading(true);
    setHistoryItems([]);
    const brl = (v: number) =>
      Number(v || 0).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
    try {
      const origem = `Nota Fiscal Saída ${inv.numero_nota} #${String(inv.id).slice(0, 8)}`;
      const [movRes, titRes, titLegado] = await Promise.all([
        supabase
          .from('movimentacoes_estoque')
          .select('quantidade')
          .eq('tenant_id', activeTenantId)
          .eq('origem_destino', origem)
          .eq('tipo', 'SAIDA'),
        supabase
          .from('contas_receber')
          .select('descricao, valor_total, data_vencimento, status')
          .eq('tenant_id', activeTenantId)
          .eq('nota_saida_id', inv.id)
          .order('data_vencimento'),
        supabase
          .from('contas_receber')
          .select('descricao, valor_total, data_vencimento, status')
          .eq('tenant_id', activeTenantId)
          .eq('cliente_id', inv.cliente_id)
          .is('nota_saida_id', null)
          .ilike('descricao', `NF Saída ${inv.numero_nota} - Parcela%`)
          .order('data_vencimento'),
      ]);
      const movs = movRes.data || [];
      const titulos = [...(titRes.data || []), ...(titLegado.data || [])];
      const itens: any[] = [
        {
          id: 'nota',
          date: inv.data_emissao,
          title: `Nota ${inv.numero_nota} (série ${inv.serie || '-'})`,
          subtitle: `${inv.parceiros?.nome || 'N/A'} • ${inv.natureza_operacao || 'Venda'} • registro interno, sem transmissão à SEFAZ`,
          value: brl(inv.valor_total),
          status: 'info',
        },
        movs.length > 0
          ? {
              id: 'estoque',
              date: inv.data_emissao,
              title: 'Saída de estoque',
              subtitle: `${movs.length} lançamento(s), ${movs.reduce((a: number, m: any) => a + Number(m.quantidade || 0), 0).toLocaleString('pt-BR')} na unidade base`,
              value: 'Baixado',
              status: 'success',
            }
          : {
              id: 'estoque',
              date: inv.data_emissao,
              title: 'Saída de estoque',
              subtitle: 'Nenhuma baixa de estoque vinculada a esta nota',
              value: '—',
              status: 'warning',
            },
      ];
      if (titulos.length === 0) {
        itens.push({
          id: 'sem-titulo',
          date: inv.data_emissao,
          title: 'Contas a receber',
          subtitle: 'Nenhum título gerado por esta nota',
          value: '—',
          status: 'warning',
        });
      } else {
        titulos.forEach((t: any, i: number) => {
          const recebido = ['RECEBIDO', 'PAGO'].includes(String(t.status || '').toUpperCase());
          itens.push({
            id: `titulo-${i}`,
            date: t.data_vencimento,
            title: t.descricao,
            subtitle: `Vencimento ${formatDateBR(t.data_vencimento)} • ${recebido ? 'Recebido' : 'A receber'}`,
            value: brl(t.valor_total),
            status: recebido ? 'success' : 'info',
          });
        });
      }
      if (inv.romaneio_id) {
        const { data: mg } = await supabase.rpc('margem_romaneio', { p_romaneio: inv.romaneio_id });
        if (mg && Number(mg.animais) > 0) {
          const semCusto = Number(mg.animais_sem_custo || 0);
          itens.push({
            id: 'margem-gado',
            date: inv.data_emissao,
            title: `Margem sobre o custo de aquisição: ${mg.margem_pct ?? '—'}%`,
            subtitle: `Receita ${brl(mg.receita)} − custo de aquisição ${brl(mg.custo_aquisicao)} (${mg.animais} cab.)${
              semCusto > 0 ? ` • ${semCusto} animal(is) sem custo cadastrado` : ''
            }`,
            value: brl(mg.margem),
            status: Number(mg.margem) >= 0 && semCusto === 0 ? 'success' : 'warning',
          });
          // Custo total do motor único (aquisição + nutrição + sanidade + maquinário/frete + outros), o mesmo
          // do painel e do dossiê do animal; vale antes e depois de concluir o romaneio.
          if (Number(mg.custo_total) > Number(mg.custo_aquisicao)) {
            const partes = [
              `aquisição ${brl(mg.custo_aquisicao)}`,
              Number(mg.custo_nutricao) > 0 ? `nutrição ${brl(mg.custo_nutricao)}` : null,
              Number(mg.custo_sanidade) > 0 ? `sanidade ${brl(mg.custo_sanidade)}` : null,
              Number(mg.custo_maquinario) > 0
                ? `maquinário e frete ${brl(mg.custo_maquinario)}`
                : null,
              Number(mg.custo_outros) > 0 ? `outros ${brl(mg.custo_outros)}` : null,
            ].filter(Boolean);
            itens.push({
              id: 'margem-gado-completa',
              date: inv.data_emissao,
              title: `Margem sobre o custo total: ${mg.margem_completa_pct ?? '—'}%`,
              subtitle: `Receita ${brl(mg.receita)} − custo total ${brl(mg.custo_total)} (${partes.join(' + ')})${
                Number(mg.custo_perdas) > 0
                  ? ` • inclui ${brl(mg.custo_perdas)} de animais perdidos`
                  : ''
              }`,
              value: brl(mg.margem_completa),
              status: Number(mg.margem_completa) >= 0 ? 'success' : 'warning',
            });
          }
        }
      }
      setHistoryItems(itens);
    } catch (e: any) {
      toast.error(`Não foi possível carregar o dossiê: ${e?.message || 'erro desconhecido'}`);
    } finally {
      setHistoryLoading(false);
    }
  };

  const handleExport = (format: 'csv' | 'excel' | 'pdf') => {
    const filteredData = invoices.filter((inv) => {
      const matchesSearch =
        (inv.numero_nota || '').toLowerCase().includes(searchTerm.toLowerCase()) ||
        (inv.parceiros?.nome || '').toLowerCase().includes(searchTerm.toLowerCase());
      const matchesStatus =
        filterValues.status === 'all' ||
        inv.status === filterValues.status ||
        (filterValues.status === 'pending' && inv.status !== 'authorized');
      const matchesAmount =
        filterValues.maxAmount >= 1000000 || Number(inv.valor_total) <= filterValues.maxAmount;
      const matchesConciliation = filterValues.onlyConciliated ? inv.hasFinancialLink : true;
      const matchesDate =
        (!filterValues.dateStart ||
          new Date(inv.data_emissao) >= new Date(filterValues.dateStart)) &&
        (!filterValues.dateEnd || new Date(inv.data_emissao) <= new Date(filterValues.dateEnd));
      return matchesSearch && matchesStatus && matchesAmount && matchesConciliation && matchesDate;
    });

    const exportData = filteredData.map((item) => ({
      Nota: `NF ${item.numero_nota}`,
      Serie: item.serie,
      Parceiro: item.parceiros?.nome || 'N/A',
      Natureza: item.natureza_operacao,
      Data_Emissao: formatDateBR(item.data_emissao),
      Valor_Total: Number(item.valor_total || 0),
      Retencoes: Number(item.retencoes || 0),
      Financeiro: item.hasFinancialLink ? 'Com título' : 'Sem título',
      Status: item.status === 'canceled' ? 'Cancelada' : 'Registrada',
    }));

    if (format === 'csv') {
      exportToCSV(exportData, 'notas_saida');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'notas_saida');
    } else if (format === 'pdf') {
      exportToPDF(exportData, 'notas_saida', 'Relatório de Notas Fiscais de Saída');
    }
  };

  const columns = [
    {
      header: 'Status',
      accessor: (item: any) => (
        <span className={`status-pill ${item.status === 'canceled' ? 'pending' : 'success'}`}>
          {item.status === 'canceled' ? 'Cancelada' : 'Registrada'}
        </span>
      ),
      align: 'center' as const,
    },
    {
      header: 'Número / Série',
      accessor: (item: any) => (
        <div className="table-cell-title text-left">
          <span className="main-text font-bold text-slate-800">NF {item.numero_nota}</span>
          <div className="sub-meta uppercase font-bold text-[10px] tracking-wider text-slate-500">
            Série {item.serie}
          </div>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Parceiro / Natureza',
      accessor: (item: any) => (
        <div className="table-cell-title text-left">
          <div className="flex items-center gap-2">
            <Building2 size={14} className="text-slate-400" />
            <span className="main-text font-bold text-slate-800">
              {item.parceiros?.nome || 'N/A'}
            </span>
          </div>
          <div className="sub-meta uppercase font-black text-[9px] tracking-wider text-indigo-600 bg-indigo-50 px-1 rounded border border-indigo-100 w-fit">
            {item.natureza_operacao}
          </div>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Emissão',
      accessor: (item: any) => (
        <div className="table-cell-meta flex items-center justify-center gap-1 text-slate-600 font-semibold">
          <Calendar size={14} />
          <span>{formatDateBR(item.data_emissao)}</span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Valor / Retenções',
      accessor: (item: any) => (
        <div className="flex flex-col items-end">
          <span className="main-text font-bold text-slate-900">
            {Number(item.valor_total).toLocaleString('pt-BR', {
              style: 'currency',
              currency: 'BRL',
            })}
          </span>
          {Number(item.retencoes || 0) > 0 && (
            <span className="text-[10px] font-black text-rose-600 flex items-center gap-1">
              <ShieldCheck size={10} /> Retenções{' '}
              {Number(item.retencoes).toLocaleString('pt-BR', {
                style: 'currency',
                currency: 'BRL',
              })}
            </span>
          )}
        </div>
      ),
      align: 'right' as const,
    },
    {
      header: 'Financeiro',
      accessor: (item: any) => (
        <div className="flex justify-center">
          {item.hasFinancialLink ? (
            <div className="text-emerald-600 bg-emerald-50 px-1.5 py-0.5 rounded-full border border-emerald-100 text-[9px] font-black flex items-center gap-1">
              <CheckCircle2 size={10} /> COM TÍTULO
              {item.recebimento === 'RECEBIDO' && ' · RECEBIDO'}
              {item.recebimento === 'PARCIAL' && ' · PARCIAL'}
              {item.recebimento === 'EM_ABERTO' && ' · A RECEBER'}
            </div>
          ) : (
            <div className="text-amber-600 bg-amber-50 px-1.5 py-0.5 rounded-full border border-amber-100 text-[9px] font-black">
              SEM TÍTULO
            </div>
          )}
        </div>
      ),
      align: 'center' as const,
    },
  ];

  return (
    <div className="invoice-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Vendas', href: '/vendas/dashboard' },
              { label: 'Notas Fiscais de Saída' },
            ]}
          />
          <h1 className="page-title">Notas Fiscais de Saída</h1>
          <p className="page-subtitle">
            Registro das notas de venda com baixa de estoque e contas a receber. A transmissão à
            SEFAZ ainda não está integrada: emita o documento fiscal no seu emissor e registre-o
            aqui.
          </p>
        </div>
        <div className="page-actions">
          {podeEscrever && (
            <button className="primary-btn" onClick={handleOpenCreate}>
              <Plus size={18} />
              REGISTRAR NOTA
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
                  icon={FileText}
                  color=""
                  periodLabel="Mês Atual"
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
                trend={stat.trend}
                sparkline={stat.sparkline}
                periodLabel="Mês Atual"
              />
            ))}
      </div>
      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          <button
            className={`tauze-tab-item ${activeTab === 'ISSUED' ? 'active' : ''}`}
            onClick={() => setActiveTab('ISSUED')}
          >
            Registradas
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'CANCELED' ? 'active' : ''}`}
            onClick={() => setActiveTab('CANCELED')}
          >
            Canceladas
          </button>
        </div>

        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Pesquisar por número ou parceiro..."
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
                const menu = document.getElementById('export-menu-invoices');
                if (menu) {
                  menu.classList.toggle('active');
                }
              }}
            >
              <FileText size={20} />
            </button>
            <div id="export-menu-invoices" className="export-menu">
              <button
                onClick={() => {
                  handleExport('csv');
                  document.getElementById('export-menu-invoices')?.classList.remove('active');
                }}
              >
                Excel (.CSV)
              </button>
              <button
                onClick={() => {
                  handleExport('excel');
                  document.getElementById('export-menu-invoices')?.classList.remove('active');
                }}
              >
                Excel (.xlsx)
              </button>
              <button
                onClick={() => {
                  handleExport('pdf');
                  document.getElementById('export-menu-invoices')?.classList.remove('active');
                }}
              >
                PDF
              </button>
            </div>
          </div>
        </div>
      </div>

      <OutputInvoiceFilterModal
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
            filterValues.maxAmount === 1000000 &&
            !filterValues.dateStart &&
            !filterValues.dateEnd &&
            !filterValues.onlyConciliated ? (
              <EmptyState
                title={
                  activeTab === 'ISSUED'
                    ? 'Nenhuma nota fiscal registrada'
                    : 'Nenhuma nota fiscal cancelada'
                }
                description={
                  activeTab === 'ISSUED'
                    ? 'Você ainda não registrou notas fiscais de saída.'
                    : 'Não há histórico de notas fiscais canceladas.'
                }
                actionLabel={activeTab === 'ISSUED' ? 'Registrar Nota' : undefined}
                onAction={activeTab === 'ISSUED' ? handleOpenCreate : undefined}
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
          data={invoices.filter((inv) => {
            const matchesSearch =
              (inv.numero_nota || '').toLowerCase().includes(searchTerm.toLowerCase()) ||
              (inv.parceiros?.nome || '').toLowerCase().includes(searchTerm.toLowerCase());

            const matchesTab =
              activeTab === 'ISSUED' ? inv.status !== 'canceled' : inv.status === 'canceled';

            const matchesStatus =
              filterValues.status === 'all' ||
              inv.status === filterValues.status ||
              (filterValues.status === 'pending' && inv.status !== 'authorized');
            const matchesAmount =
              filterValues.maxAmount >= 1000000 ||
              Number(inv.valor_total) <= filterValues.maxAmount;
            const matchesConciliation = filterValues.onlyConciliated ? inv.hasFinancialLink : true;
            const matchesDate =
              (!filterValues.dateStart ||
                new Date(inv.data_emissao) >= new Date(filterValues.dateStart)) &&
              (!filterValues.dateEnd ||
                new Date(inv.data_emissao) <= new Date(filterValues.dateEnd));

            return (
              matchesSearch &&
              matchesTab &&
              matchesStatus &&
              matchesAmount &&
              matchesConciliation &&
              matchesDate
            );
          })}
          columns={columns}
          loading={loading}
          hideHeader={true}
          actions={(item) => (
            <div className="modern-actions">
              <button
                className="action-dot info"
                onClick={() => handleViewDetails(item)}
                title="Detalhes"
              >
                <History size={18} />
              </button>
              <button
                className="action-dot info"
                onClick={() => handleImprimir(item)}
                title="Imprimir espelho (sem valor fiscal)"
              >
                <Printer size={18} />
              </button>
              {podeEscrever && item.status !== 'canceled' && (
                <button
                  className="action-dot delete"
                  onClick={() => handleAbrirCancelamento(item)}
                  title="Cancelar nota"
                >
                  <Ban size={18} />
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

      {cancelTarget && (
        <div
          style={{
            position: 'fixed',
            inset: 0,
            background: 'rgba(15,23,42,0.5)',
            zIndex: 1000,
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
          }}
          onClick={() => setCancelTarget(null)}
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
              Cancelar nota {cancelTarget.numero_nota}
            </h3>
            <p style={{ fontSize: 13, color: 'hsl(var(--text-muted))' }}>
              O estoque vendido volta, os títulos pendentes são cancelados e o pedido de origem
              volta a pendente. A nota fica na aba Canceladas, com o motivo registrado.
            </p>
            <textarea
              autoFocus
              rows={3}
              placeholder="Motivo do cancelamento (mínimo 5 caracteres)"
              value={cancelMotivo}
              onChange={(e) => setCancelMotivo(e.target.value)}
              style={{
                width: '100%',
                padding: 8,
                borderRadius: 8,
                border: '1px solid hsl(var(--border))',
              }}
            />
            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8, marginTop: 12 }}>
              <button className="secondary-btn" onClick={() => setCancelTarget(null)}>
                Voltar
              </button>
              <button
                className="primary-btn"
                disabled={cancelMutation.isPending || cancelMotivo.trim().length < 5}
                onClick={() =>
                  cancelMutation.mutate({ id: cancelTarget.id, motivo: cancelMotivo.trim() })
                }
              >
                {cancelMutation.isPending ? 'Cancelando...' : 'Cancelar nota'}
              </button>
            </div>
          </div>
        </div>
      )}

      <OutputInvoiceForm
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        actionId={formActionId}
        onSubmit={handleSubmit}
        initialData={selectedInvoice}
        pedidoId={pedidoParaFaturar}
      />

      <HistoryModal
        isOpen={isHistoryModalOpen}
        onClose={() => setIsHistoryModalOpen(false)}
        title="Dossiê Fiscal"
        subtitle="Estoque e financeiro gerados por esta nota"
        items={historyItems}
        loading={historyLoading}
      />
    </div>
  );
};
