import React, { useState, useEffect, useMemo } from 'react';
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
  History,
  Filter,
  Activity,
} from 'lucide-react';
import { motion } from 'framer-motion';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { supabase } from '../../lib/supabase';
import { traduzErroEstoque } from '../../lib/estoqueErros';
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

      return data.map((inv) => ({
        ...inv,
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
    const doMes = invoices.filter((d: any) => String(d.data_emissao || '').startsWith(prefixoMes));
    const totalValor = doMes.reduce((acc: number, curr: any) => acc + Number(curr.valor_total || 0), 0);
    const totalRetencoes = doMes.reduce((acc: number, curr: any) => acc + Number(curr.retencoes || 0), 0);
    const semFinanceiro = doMes.filter((d: any) => !d.hasFinancialLink).length;
    const maiorNota = doMes.reduce((acc: number, d: any) => Math.max(acc, Number(d.valor_total || 0)), 0);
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
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  const saveMutation = useMutation({
    mutationFn: async (data: any) => {
      // O formulário traz "Gerado pela SEFAZ" como número padrão. Sem integração que o
      // substitua, gravar o texto repetiria o mesmo número em toda nota (a 2ª venda ao mesmo
      // cliente caía na trava de duplicidade). Gera um número interno sequencial.
      const numeroPadrao = (n?: string) => !n || n.trim() === '' || n === 'Gerado pela SEFAZ' || n === 'Automático';
      let numeroNota: string = data.invoice_number;
      if (numeroPadrao(numeroNota)) {
        const { data: recentes } = await supabase
          .from('notas_saida')
          .select('numero_nota')
          .eq('tenant_id', activeFarmId ? activeTenantId : insertPayload.tenant_id)
          .order('created_at', { ascending: false })
          .limit(500);
        const maior = (recentes || []).reduce((acc, r) => {
          const n = /^\d{1,9}$/.test(r.numero_nota || '') ? Number(r.numero_nota) : 0;
          return Math.max(acc, n);
        }, 0);
        numeroNota = String(maior + 1);
      }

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
      };
      // Venda de animais: valor e Funrural vêm do ACERTO do romaneio (servidor), não da digitação.
      let romaneio: any = null;
      if (data.romaneio_id) {
        const { data: rom, error: romErr } = await supabase
          .from('romaneios')
          .select('id, codigo, valor_bruto, valor_funrural, valor_liquido, acerto_data')
          .eq('id', data.romaneio_id)
          .eq('tenant_id', activeTenantId)
          .single();
        if (romErr || !rom) {
          throw new Error('Romaneio não encontrado.');
        }
        if (!rom.acerto_data || !(Number(rom.valor_bruto) > 0)) {
          throw new Error('O romaneio ainda não tem acerto com valor: faça o acerto antes de emitir a nota.');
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

      // Validate for duplicate invoice
      const { data: existing } = await supabase
        .from('notas_saida')
        .select('id')
        .eq('tenant_id', activeFarmId ? activeTenantId : insertPayload.tenant_id)
        .eq('cliente_id', payload.cliente_id)
        .eq('numero_nota', payload.numero_nota)
        .eq('serie', payload.serie || '')
        .eq('modelo_fiscal', payload.modelo_fiscal || '');

      if (existing && existing.length > 0) {
        if (existing.length > 0) {
          throw new Error(
            `Já existe uma Nota Fiscal cadastrada com o Número ${payload.numero_nota}, Série ${payload.serie || 's/n'} e Modelo ${payload.modelo_fiscal} para este Cliente. Valores duplicados não são permitidos.`
          );
        }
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
        (item: any) => item.produto_id && item.quantidade > 0 && item.is_storable && !item.deposito_id
      );
      if (semDeposito.length > 0) {
        throw new Error('Informe o depósito de saída de todos os itens de estoque antes de emitir a nota.');
      }

      const { data: notaCriada, error } = await supabase
        .from('notas_saida')
        .insert([{ ...payload, ...insertPayload }])
        .select('id')
        .single();
      if (error) {
        throw error;
      }

      if (romaneio) {
        // O romaneio já gerou o título a receber no acerto: a nota só se liga a ele (sem duplicar).
        const { error: ligaErr } = await supabase
          .from('contas_receber')
          .update({ nota_saida_id: notaCriada.id })
          .eq('tenant_id', activeTenantId)
          .eq('romaneio_id', romaneio.id);
        if (ligaErr) {
          await supabase.from('notas_saida').delete().eq('id', notaCriada.id);
          throw new Error(`Não foi possível ligar a nota ao título do romaneio (${ligaErr.message}).`);
        }
        return { isUpdate: false, payload, clientName };
      }

      // Itens da nota (antes só viravam baixa de estoque e se perdiam).
      const itensNota = (data.itens || [])
        .filter((item: any) => item.produto_id && item.quantidade > 0)
        .map((item: any) => ({
          tenant_id: activeFarmId ? activeTenantId : insertPayload.tenant_id,
          nota_id: notaCriada.id,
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
        }));
      if (itensNota.length > 0) {
        const { error: itensError } = await supabase.from('notas_saida_itens').insert(itensNota);
        if (itensError) {
          await supabase.from('notas_saida').delete().eq('id', notaCriada.id);
          throw new Error(
            `Não foi possível gravar os itens da nota (${itensError.message}). A nota não foi registrada.`
          );
        }
      }

      // Gerar Movimentações de Estoque (Saída)
      if (data.itens && data.itens.length > 0) {
        const movimentacoes = data.itens
          .filter((item: any) => item.produto_id && item.quantidade > 0 && item.is_storable)
          .map((item: any) => ({
            tenant_id: activeFarmId ? activeTenantId : insertPayload.tenant_id,
            fazenda_id: activeFarmId ? activeFarmId : insertPayload.fazenda_id,
            produto_id: item.produto_id,
            tipo: 'SAIDA',
            quantidade: item.embalagem_fator
              ? item.quantidade * item.embalagem_fator
              : item.quantidade,
            data_movimentacao: payload.data_emissao,
            // O sufixo com o id da nota deixa a origem única: o número padrão do formulário
            // ("Gerado pela SEFAZ") se repete entre notas e o estorno pegaria vendas alheias.
            origem_destino: `Nota Fiscal Saída ${payload.numero_nota} #${String(notaCriada?.id ?? '').slice(0, 8)}`,
            responsavel: 'Sistema',
            deposito_id: item.deposito_id || null,
            custo_unitario: item.embalagem_fator
              ? item.preco_unitario / item.embalagem_fator
              : item.preco_unitario || 0,
            origem: 'VENDA',
          }));

        if (movimentacoes.length > 0) {
          const { error: movError } = await supabase
            .from('movimentacoes_estoque')
            .insert(movimentacoes);
          if (movError) {
            // Sem a baixa de estoque a nota não pode existir (ex.: saldo insuficiente):
            // desfaz o cabeçalho e CONFERE que ele saiu (RLS sem permissão apaga 0 linhas sem erro).
            if (notaCriada?.id) {
              const { data: apagadas } = await supabase
                .from('notas_saida')
                .delete()
                .eq('id', notaCriada.id)
                .select('id');
              if (!apagadas || apagadas.length === 0) {
                throw new Error(
                  `${movError.message} — e a nota ${payload.numero_nota} ficou registrada sem baixa de estoque; exclua-a manualmente.`
                );
              }
            }
            throw movError;
          }
        }
      }

      // Gerar Contas a Receber
      if (data.generate_financial) {
        let contasReceber: any[] = [];

        if (data.payment_condition === 'vista') {
          contasReceber.push({
            tenant_id: activeFarmId ? activeTenantId : insertPayload.tenant_id,
            fazenda_id: activeFarmId ? activeFarmId : insertPayload.fazenda_id,
            cliente_id: payload.cliente_id,
            descricao: `NF Saída ${payload.numero_nota} - Parcela Única (À Vista)`,
            nota_saida_id: notaCriada.id,
            valor_total: data.valor_liquido || payload.valor_total,
            data_vencimento: payload.data_emissao,
            status: 'PENDENTE',
            metodo_recebimento: data.payment_method || 'Boleto',
          });
        } else if (data.installmentsList && data.installmentsList.length > 0) {
          contasReceber = data.installmentsList.map((inst: any) => ({
            tenant_id: activeFarmId ? activeTenantId : insertPayload.tenant_id,
            fazenda_id: activeFarmId ? activeFarmId : insertPayload.fazenda_id,
            cliente_id: payload.cliente_id,
            nota_saida_id: notaCriada.id,
            descricao: `NF Saída ${payload.numero_nota} - Parcela ${inst.id}`,
            valor_total: inst.value,
            data_vencimento: inst.dueDate,
            status: 'PENDENTE',
            metodo_recebimento: data.payment_method || 'Boleto',
          }));
        }

        if (contasReceber.length > 0) {
          const { error: finError } = await supabase.from('contas_receber').insert(contasReceber);
          if (finError) {
            // Nota sem título a receber não pode existir: devolve o estoque e apaga a nota.
            let desfeita = false;
            try {
              const { error: estErr } = await supabase.rpc('estornar_movimentacoes_por_origem', {
                p_tenant_id: activeFarmId ? activeTenantId : insertPayload.tenant_id,
                p_origem_destino: `Nota Fiscal Saída ${payload.numero_nota} #${String(notaCriada?.id ?? '').slice(0, 8)}`,
                p_tipo: 'SAIDA',
              });
              if (!estErr && notaCriada?.id) {
                const { data: apagadas } = await supabase
                  .from('notas_saida')
                  .delete()
                  .eq('id', notaCriada.id)
                  .select('id');
                desfeita = !!apagadas && apagadas.length > 0;
              }
            } catch {
              desfeita = false;
            }
            throw new Error(
              desfeita
                ? `Não foi possível gerar o contas a receber (${finError.message}). A nota foi desfeita e o estoque devolvido.`
                : `Não foi possível gerar o contas a receber (${finError.message}) e a nota ${payload.numero_nota} ficou registrada sem título: exclua-a e lance de novo.`
            );
          }
        }
      }

      // Nota registrada para um pedido: o pedido passa a entregue.
      let pedidoNaoAtualizado = false;
      if (payload.pedido_id) {
        const { data: atualizados, error: pedErr } = await supabase
          .from('pedidos_venda')
          .update({ status: 'delivered' })
          .eq('id', payload.pedido_id)
          .eq('tenant_id', activeTenantId)
          .eq('status', 'pending')
          .select('id');
        if (pedErr) {
          pedidoNaoAtualizado = true;
        } else if (!atualizados || atualizados.length === 0) {
          // 0 linhas: ou o pedido já não estava pendente, ou o RLS barrou (sem permissão
          // de escrita em pedidos). Só avisa no segundo caso.
          const { data: atual } = await supabase
            .from('pedidos_venda')
            .select('status')
            .eq('id', payload.pedido_id)
            .maybeSingle();
          pedidoNaoAtualizado = atual?.status === 'pending';
        }
      }

      return { isUpdate: false, payload, clientName, pedidoNaoAtualizado };
    },
    onSuccess: (result) => {
      queryClient.invalidateQueries({
        queryKey: ['invoices', activeFarmId, activeTenantId, isGlobalMode],
      });
      queryClient.invalidateQueries({ queryKey: ['pedidos-venda'] });
      setIsModalOpen(false);

      const isUpdate = result?.isUpdate;
      const payload = result?.payload;
      const clientName = result?.clientName;

      toast.success(isUpdate ? 'Nota fiscal atualizada com sucesso!' : 'Nota registrada com sucesso!');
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
      toast.error(`❌ Erro ao salvar nota fiscal: ${traduzErroEstoque(err.message)}`);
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
      toast.error(`❌ Erro ao excluir nota fiscal: ${err.message}`);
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

  const handleViewDetails = async (inv: any) => {
    setIsHistoryModalOpen(true);
    setHistoryLoading(true);
    setHistoryItems([]);
    const brl = (v: number) => Number(v || 0).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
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
              {Number(item.retencoes).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}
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
            Registro das notas de venda com baixa de estoque e contas a receber. A transmissão à SEFAZ
            ainda não está integrada: emita o documento fiscal no seu emissor e registre-o aqui.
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

      <OutputInvoiceForm
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        actionId={formActionId}
        onSubmit={handleSubmit}
        initialData={selectedInvoice}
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
