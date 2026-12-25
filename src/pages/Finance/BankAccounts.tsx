import {
  DICA_SEM_FAZENDA,
  SEM_FAZENDA,
  filtroDeContas,
  semFazenda,
} from '../../lib/vinculoDaFazenda';
import { CartoesCarregando } from '../../components/Feedback/CartoesCarregando';
import { decimal } from '../../utils/format';
import React, { useState, useEffect } from 'react';
import { usePersistentState } from '../../hooks/usePersistentState';

import { useSearchParams, useNavigate } from 'react-router-dom';
import { traduzirErroFinanceiro } from './titulos';
import { usePermissions } from '../../hooks/usePermissions';
import { TransferenciaPanel } from './components/TransferenciaPanel';
import {
  Building2,
  Plus,
  Search,
  Filter,
  Wallet,
  CreditCard,
  MapPin,
  TrendingUp,
  Trash2,
  Power,
  Edit3,
  Layout,
  FileText,
  Building,
  Landmark,
  ArrowRightLeft,
  LayoutGrid,
  List as ListIcon,
  Clock,
} from 'lucide-react';
import { motion } from 'framer-motion';
import { atualizarCadastro } from '../../lib/cadastrosAtualizados';
import { supabase } from '../../lib/supabase';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { BankAccountForm } from '../../components/Forms/BankAccountForm';
import { HistoryModal } from '../../components/Modals/HistoryModal';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { BankAccountFilterModal } from './components/BankAccountFilterModal';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { useViewMode } from '../../hooks/useViewMode';

import { useTenant } from '../../contexts/TenantContext';
import { useServerPagination } from '../../hooks/useServerPagination';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';

import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { useConfirm } from '../../contexts/ConfirmContext';
import { hasDraftForKey } from '../../hooks/useFormDraft';
import { montarCamposOpcionais, nomeDaConta } from '../../utils/lcdprCadastro';
import { hojeBrasilia } from '../../utils/date';
import { lerTudo } from '../../utils/supabasePaging';
import {
  diaDe,
  historicoNoFimDoMes,
  media,
  somar,
  ultimosMeses,
} from '../../utils/historicoMensal';

export const BankAccounts: React.FC = () => {
  const { confirm } = useConfirm();
  const navigate = useNavigate();
  const { can } = usePermissions();
  const canWrite = can('financeiro', 'write');
  const [isTransferOpen, setIsTransferOpen] = useState(false);
  const {
    activeFarm,
    isGlobalMode,
    activeFarmId,
    activeTenantId,
    applyFarmFilter,
    canCreate,
    insertPayload,
  } = useFarmFilter();
  const { activeCompany, companies } = useTenant();
  const { page, pageSize, totalCount, setTotalCount, setPage, getRange } = useServerPagination(10);
  const [searchTerm, setSearchTerm] = useState('');
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [formActionId, setFormActionId] = useState<number>(0);
  const [searchParams, setSearchParams] = useSearchParams();
  const activeTab = (searchParams.get('tab') as 'BALANCES' | 'CASHFLOW') || 'BALANCES';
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
  const [selectedAccount, setSelectedAccount] = useState<any>(null);
  const [isHistoryModalOpen, setIsHistoryModalOpen] = usePersistentState(
    'BankAccounts_isHistoryModalOpen',
    false
  );
  const [historyItems, setHistoryItems] = useState<any[]>([]);
  const [historyLoading, setHistoryLoading] = useState(false);
  const [viewMode, setViewMode] = useViewMode('finance-bank-accounts', 'grid');
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'BankAccounts_showAdvancedFilters',
    false
  );
  const [filterValues, setFilterValues] = useState({
    type: 'all',
    balanceStatus: 'all',
    institution: 'all',
  });

  // Auto-reabrir: restaura formulário se existe rascunho (usuário navegou sem cancelar)
  useEffect(() => {
    if (!activeTenantId || isModalOpen) {
      return;
    }
    if (hasDraftForKey(`bank_account_form_${activeTenantId}`)) {
      queueMicrotask(() => setIsModalOpen(true));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId]);

  const queryClient = useQueryClient();

  const isReady = isGlobalMode ? !!activeTenantId : !!activeFarm;

  const {
    data: accounts = [],
    isLoading: loading,
    error: queryError,
  } = useQuery({
    queryKey: ['contas-bancarias', activeTenantId, activeCompany?.id, activeFarm?.id, isGlobalMode],
    queryFn: async () => {
      if (!isReady || !activeTenantId) {
        return [];
      }

      let query = supabase
        .from('contas_bancarias')
        .select('*')
        .eq('tenant_id', activeTenantId)
        .order('banco', { ascending: true })
        .eq('tenant_id', activeTenantId);

      if (!isGlobalMode && activeFarm?.id) {
        query = query.or(filtroDeContas(activeFarm.id, activeCompany?.id));
      }

      const { data, error } = await query;
      if (error) {
        throw error;
      }
      return data || [];
    },
    enabled: isReady && !!activeTenantId,
  });

  const nomeDoVinculo = (conta: any): string => {
    if (conta.is_global) {
      return 'Uso global';
    }
    if (semFazenda(conta)) {
      return SEM_FAZENDA;
    }
    const empresa = companies.find((c: any) => c.id === conta.unidade_id)?.name;
    const fazenda = conta.fazenda_id === activeFarm?.id ? activeFarm?.name : undefined;
    return empresa || fazenda || 'De outra fazenda';
  };
  const corDoVinculo = (conta: any): React.CSSProperties =>
    semFazenda(conta)
      ? { background: 'hsl(38 92% 50% / 0.14)', color: '#b45309' }
      : conta.is_global
        ? { background: 'hsl(var(--brand) / 0.1)', color: 'hsl(var(--brand))' }
        : { background: 'hsl(var(--text-muted) / 0.1)', color: 'hsl(var(--text-muted))' };

  // Só para as barras dos cartões: o que se moveu nos últimos meses. Os números não esperam por isto.
  const idsDasContas = accounts.map((a: any) => a.id as string).sort();
  const { data: movimentos } = useQuery({
    queryKey: ['contas-bancarias', 'movimentos', activeTenantId, idsDasContas.join()],
    queryFn: async () => {
      const { data, error } = await lerTudo<any>(
        supabase
          .from('movimentos_bancarios')
          .select('conta_bancaria_id, data, tipo, valor')
          .eq('tenant_id', activeTenantId)
          .in('conta_bancaria_id', idsDasContas)
          .gte('data', `${ultimosMeses()[0].chave}-01`)
          .order('id')
      );
      if (error) {
        throw error;
      }
      return data ?? [];
    },
    enabled: !!activeTenantId && idsDasContas.length > 0,
  });

  if (queryError) {
    console.error('[BankAccounts] Error fetching accounts:', queryError);
  }

  const stats = React.useMemo(() => {
    if (!accounts || accounts.length === 0) {
      return [
        {
          label: 'Disponível (saldo + limite)',
          value: '---',
          icon: Wallet,
          color: '#10b981',
          progress: 0,
          change: 'Sem contas',
          periodLabel: 'Agora',
          sparkline: [],
        },
        {
          label: 'Uso do limite de crédito',
          value: '---',
          icon: CreditCard,
          color: '#ef4444',
          progress: 0,
          change: 'Sem limites cadastrados',
          periodLabel: 'Agora',
          sparkline: [],
        },
        {
          label: 'Contas cadastradas',
          value: '---',
          icon: Building,
          color: '#3b82f6',
          progress: 0,
          change: 'Sem contas',
          periodLabel: 'Agora',
          sparkline: [],
        },
        {
          label: 'Rendimento médio',
          value: '---',
          icon: TrendingUp,
          color: '#f59e0b',
          progress: 0,
          trend: 'neutral' as const,
          change: 'Sem taxa cadastrada',
          periodLabel: 'Agora',
          sparkline: [],
        },
      ];
    }

    const totalSaldos = accounts.reduce((acc, curr) => acc + Number(curr.saldo_atual || 0), 0);
    const totalLimites = accounts.reduce((acc, curr) => acc + Number(curr.limite_credito || 0), 0);
    const liquidezTotal = totalSaldos + totalLimites;

    // saldo no fim do mês = saldo de hoje menos o que se moveu depois
    const noFimDoMes = (calcular: (saldo: number, limite: number) => number | null) =>
      movimentos
        ? historicoNoFimDoMes(
            accounts,
            (a: any) => a.created_at,
            null,
            (contas, fim) => {
              if (contas.length === 0) {
                return null;
              }
              const ids = new Set(contas.map((a: any) => a.id));
              const depois = movimentos.filter(
                (m) => ids.has(m.conta_bancaria_id) && (diaDe(m.data) ?? '') > fim
              );
              const saldo =
                somar(contas, (a: any) => a.saldo_atual) -
                somar(depois, (m) => (m.tipo === 'CREDITO' ? 1 : -1) * Number(m.valor || 0));
              return calcular(
                saldo,
                somar(contas, (a: any) => a.limite_credito)
              );
            }
          )
        : [];
    const dasContas = (calcular: (contas: any[]) => number | null) =>
      historicoNoFimDoMes(accounts, (a: any) => a.created_at, null, calcular);

    const withBenchmark = accounts.filter((a) => a.benchmark_rendimento);
    const avgBenchmark =
      withBenchmark.length > 0
        ? withBenchmark.reduce((acc, a) => acc + Number(a.benchmark_rendimento || 0), 0) /
          withBenchmark.length
        : 0;

    return [
      {
        label: 'Disponível (saldo + limite)',
        value: liquidezTotal.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' }),
        icon: Wallet,
        color: '#10b981',
        progress: 100,
        change: 'Somando todas as contas',
        periodLabel: 'Mês a mês',
        sparkline: noFimDoMes((saldo, limite) => saldo + limite),
      },
      {
        label: 'Uso do limite de crédito',
        value:
          totalLimites > 0
            ? `${decimal((Math.abs(Math.min(0, totalSaldos)) / totalLimites) * 100, 1)}%`
            : '---',
        icon: CreditCard,
        color: '#ef4444',
        progress: totalLimites > 0 ? (Math.abs(Math.min(0, totalSaldos)) / totalLimites) * 100 : 0,
        change:
          totalLimites > 0
            ? `de ${totalLimites.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}`
            : 'Sem limites cadastrados',
        periodLabel: 'Mês a mês',
        sparkline: noFimDoMes((saldo, limite) =>
          limite > 0 ? (Math.abs(Math.min(0, saldo)) / limite) * 100 : null
        ),
      },
      {
        label: 'Contas cadastradas',
        value: accounts.length > 0 ? accounts.length : '---',
        icon: Building,
        color: '#3b82f6',
        progress: accounts.length > 0 ? 100 : 0,
        change: accounts.length > 0 ? 'Bancos e caixas' : 'Sem contas',
        periodLabel: 'Mês a mês',
        sparkline: dasContas((contas) => contas.length),
      },
      {
        label: 'Rendimento médio',
        value: avgBenchmark > 0 ? `${decimal(avgBenchmark, 2)}%` : '---',
        icon: TrendingUp,
        color: '#f59e0b',
        progress: Math.min(100, avgBenchmark * 10),
        trend: 'neutral' as const,
        change: withBenchmark.length > 0 ? 'Média das taxas' : 'Sem taxa cadastrada',
        periodLabel: 'Mês a mês',
        sparkline: dasContas((contas) =>
          media(
            contas.filter((a) => a.benchmark_rendimento),
            (a) => a.benchmark_rendimento
          )
        ),
      },
    ];
  }, [accounts, movimentos]);

  const handleOpenCreate = () => {
    setSelectedAccount(null);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  const handleOpenEdit = (acc: any) => {
    setSelectedAccount(acc);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  const saveMutation = useMutation({
    mutationFn: async (formData: any) => {
      if (!activeTenantId) {
        throw new Error('Tenant ID is required');
      }

      // LCDPR (migration 20261209110000): só vai preenchido, ou null se a coluna já existe na linha
      const camposLcdpr = montarCamposOpcionais(
        { codigo_banco: formData.tipo === 'CAIXA' ? '' : formData.codigo_banco },
        selectedAccount
      );

      const num = (v: unknown) => Number(String(v ?? '').replace(',', '.'));
      const nome = nomeDaConta(formData);
      const emDinheiro = formData.tipo === 'CAIXA';
      if (!nome) {
        throw new Error(
          emDinheiro ? 'Dê um nome ao caixa.' : 'Informe o banco ou a instituição da conta.'
        );
      }
      const saldoDigitado = num(formData.saldo_inicial === '' ? 0 : formData.saldo_inicial);
      if (!Number.isFinite(saldoDigitado)) {
        throw new Error('Informe um saldo válido.');
      }
      const limite = num(formData.limite_credito === '' ? 0 : formData.limite_credito);
      if (!Number.isFinite(limite) || limite < 0) {
        throw new Error('O limite de crédito não pode ser negativo.');
      }
      const benchmark =
        formData.benchmark_rendimento === '' || formData.benchmark_rendimento == null
          ? null
          : num(formData.benchmark_rendimento);

      // O saldo NÃO vai no UPDATE: só muda por baixa, estorno ou ajuste (que entra no extrato).
      const payload = {
        banco: nome,
        agencia: emDinheiro ? '' : formData.agencia,
        conta: emDinheiro ? '' : formData.conta,
        tipo: formData.tipo,
        limite_credito: emDinheiro ? 0 : limite,
        benchmark_rendimento: Number.isFinite(benchmark as number) ? benchmark : null,
        descricao: formData.descricao,
        tenant_id: activeTenantId,
        unidade_id: formData.is_global ? null : formData.unidade_id || activeCompany?.id || null,
        is_global: formData.is_global || false,
        ...camposLcdpr,
      };

      if (selectedAccount) {
        const { error } = await supabase
          .from('contas_bancarias')
          .update(payload)
          .eq('id', selectedAccount.id)
          .eq('tenant_id', activeTenantId);
        if (error) {
          throw error;
        }
        if (Math.abs(saldoDigitado - Number(selectedAccount.saldo_atual || 0)) >= 0.005) {
          const { error: eAjuste } = await supabase.rpc('financeiro_ajustar_saldo_conta', {
            p_conta_id: selectedAccount.id,
            p_novo_saldo: saldoDigitado,
            p_motivo: 'Ajuste de saldo informado no cadastro da conta',
          });
          if (eAjuste) {
            throw eAjuste;
          }
        }
        return null;
      }

      const { error } = await supabase.from('contas_bancarias').insert([
        {
          ...payload,
          saldo_atual: saldoDigitado,
          saldo_inicial_data: formData.saldo_inicial_data || null,
        },
      ]);
      if (error) {
        throw error;
      }
      return null;
    },
    onSuccess: () => {
      atualizarCadastro(queryClient, 'contas_bancarias');
      setIsModalOpen(false);
      toast.success('Conta bancária salva com sucesso!');
    },
  });

  // FIN-19: conta que não se usa mais é desativada (some dos seletores), não apagada: o extrato continua.
  const ativaMutation = useMutation({
    mutationFn: async ({ id, ativa }: { id: string; ativa: boolean }) => {
      const { error } = await supabase
        .from('contas_bancarias')
        .update({ ativa })
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
      return ativa;
    },
    onSuccess: (ativa) => {
      atualizarCadastro(queryClient, 'contas_bancarias');
      toast.success(
        ativa ? 'Conta reativada.' : 'Conta desativada: não aparece mais nos seletores.'
      );
    },
    onError: (err: any) => toast.error(traduzirErroFinanceiro(err)),
  });

  const handleAlternarAtiva = async (acc: any) => {
    const desativar = acc.ativa !== false;
    if (desativar) {
      const ok = await confirm({
        title: 'Desativar conta',
        description:
          'A conta deixa de aparecer ao lançar pagamentos, recebimentos e transferências. O extrato e o saldo continuam consultáveis e você pode reativá-la depois.',
        confirmText: 'Desativar',
        cancelText: 'Cancelar',
        variant: 'danger',
      });
      if (!ok) {
        return;
      }
    }
    ativaMutation.mutate({ id: acc.id, ativa: !desativar });
  };

  const deleteMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('contas_bancarias')
        .delete()
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      atualizarCadastro(queryClient, 'contas_bancarias');
      toast.success('Conta bancária excluída com sucesso!');
    },
    onError: (err: any) => {
      console.error('[BankAccounts] Erro ao excluir conta:', err);
      toast.error(traduzirErroFinanceiro(err));
    },
  });

  /** O formulário só limpa o rascunho se o salvamento der certo; o erro aparece como aviso. */
  const handleSubmit = async (formData: any) => {
    try {
      await saveMutation.mutateAsync(formData);
    } catch (err) {
      console.error('[BankAccounts] Erro ao salvar conta:', err);
      toast.error(traduzirErroFinanceiro(err));
      throw err;
    }
  };

  const handleExport = (format: 'csv' | 'excel' | 'pdf') => {
    const filteredData = accounts.filter((acc) => {
      const matchesSearch =
        (acc.banco || '').toLowerCase().includes(searchTerm.toLowerCase()) ||
        String(acc.agencia || '')
          .toLowerCase()
          .includes(searchTerm.toLowerCase()) ||
        (acc.conta || '').toLowerCase().includes(searchTerm.toLowerCase());
      const matchesTab = activeTab === 'BALANCES' ? true : acc.saldo_atual > 0;
      const matchesType = filterValues.type === 'all' || acc.tipo === filterValues.type;
      const matchesBalance =
        filterValues.balanceStatus === 'all' ||
        (filterValues.balanceStatus === 'positive' ? acc.saldo_atual >= 0 : acc.saldo_atual < 0);
      const matchesInst =
        filterValues.institution === 'all' ||
        (acc.banco || '').toLowerCase().includes(filterValues.institution.toLowerCase());
      return matchesSearch && matchesTab && matchesType && matchesBalance && matchesInst;
    });

    const exportData = filteredData.map((item) => ({
      Banco: item.banco,
      Agencia: item.agencia,
      Conta: item.conta,
      Tipo: item.tipo || 'CONTA CORRENTE',
      Saldo: item.saldo_atual || 0,
      Limite: item.limite_credito || 0,
      Descricao: item.descricao || '-',
    }));

    if (format === 'csv') {
      exportToCSV(exportData, 'contas_bancarias');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'contas_bancarias');
    } else if (format === 'pdf') {
      exportToPDF(exportData, 'contas_bancarias', 'Relatório de Tesouraria - Contas Bancárias');
    }
  };

  const handleDelete = async (id: string) => {
    const isConfirmed = await confirm({
      title: 'Atenção',
      description: 'Tem certeza que deseja excluir esta conta?',
      confirmText: 'Confirmar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }
    deleteMutation.mutate(id);
  };

  const handleViewStatement = async (acc: any) => {
    setIsHistoryModalOpen(true);
    setHistoryLoading(true);

    setHistoryItems([]);
    const brl = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
    try {
      // Extrato real: cada baixa, estorno e ajuste de saldo da conta (mais recente primeiro).
      const { data, error } = await supabase
        .from('movimentos_bancarios')
        .select('id, data, tipo, valor, descricao, origem, created_at')
        .eq('tenant_id', activeTenantId)
        .eq('conta_bancaria_id', acc.id)
        .order('data', { ascending: false })
        .order('created_at', { ascending: false })
        .limit(100);

      if (error) {
        throw error;
      }

      const itens = (data || []).map((t: any) => ({
        id: t.id,
        date: t.data,
        title: t.descricao,
        subtitle:
          (
            {
              PAGAR: 'Pagamento de conta',
              RECEBER: 'Recebimento de conta',
              ESTORNO: 'Estorno',
              AJUSTE: 'Ajuste de saldo',
              SALDO_INICIAL: 'Saldo inicial',
              TRANSFERENCIA: 'Transferência entre contas',
            } as Record<string, string>
          )[t.origem] || t.origem,
        value: `${t.tipo === 'CREDITO' ? '+' : '−'} ${brl(Number(t.valor))}`,
        status: t.tipo === 'CREDITO' ? ('success' as const) : ('warning' as const),
      }));
      setHistoryItems(
        itens.length > 0
          ? itens
          : [
              {
                id: 'vazio',
                date: hojeBrasilia(),
                title: 'Sem movimentações',
                subtitle: 'Pagamentos e recebimentos baixados nesta conta aparecem aqui.',
                value: brl(Number(acc.saldo_atual || 0)),
                status: 'info' as const,
              },
            ]
      );
    } catch (err) {
      console.error('[BankAccounts] Erro ao carregar o extrato:', err);
      toast.error('Não foi possível carregar o extrato da conta.');
      setIsHistoryModalOpen(false);
    } finally {
      setHistoryLoading(false);
    }
  };

  const tableColumns = [
    {
      header: 'Banco / Instituição',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span className="main-text" style={{ fontWeight: 800, color: 'hsl(var(--text-main))' }}>
            {item.banco}
            {item.ativa === false && (
              <span className="status-pill info" style={{ marginLeft: 8 }}>
                Inativa
              </span>
            )}
          </span>
          <span
            className="sub-meta"
            style={{ color: '#64748b', fontSize: '10px', fontWeight: 600 }}
          >
            ID: {item.id?.slice(0, 8).toUpperCase() || 'N/A'}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Agência & Conta',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            flexDirection: 'column',
            gap: '2px',
            alignItems: 'center',
            justifyContent: 'center',
          }}
        >
          <span style={{ fontSize: '12px', fontWeight: 600, color: 'hsl(var(--text-main))' }}>
            Cc: {item.conta}
          </span>
          <span
            className="sub-meta"
            style={{
              color: '#94a3b8',
              fontSize: '9px',
              fontWeight: 700,
            }}
          >
            Ag: {item.agencia}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Tipo de Conta',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            flexDirection: 'column',
            gap: '4px',
            alignItems: 'center',
            justifyContent: 'center',
          }}
        >
          <span
            style={{
              fontSize: '12px',
              fontWeight: 700,
              color: 'hsl(var(--text-muted))',
            }}
          >
            {item.tipo || 'Corrente'}
          </span>
          <span
            style={{
              fontSize: '9px',
              fontWeight: 800,
              padding: '2px 6px',
              borderRadius: '4px',
              ...corDoVinculo(item),
            }}
            title={semFazenda(item) ? DICA_SEM_FAZENDA : undefined}
          >
            {nomeDoVinculo(item)}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Limite Crédito',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span style={{ fontSize: '12px', fontWeight: 700, color: '#64748b' }}>
            {Number(item.limite_credito || 0).toLocaleString('pt-BR', {
              style: 'currency',
              currency: 'BRL',
            })}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Uso do Limite',
      accessor: (item: any) => {
        const utilPercent =
          item.saldo_atual < 0 && item.limite_credito > 0
            ? Math.min(100, (Math.abs(item.saldo_atual) / item.limite_credito) * 100)
            : 0;

        return item.limite_credito > 0 ? (
          <div
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: '4px',
              minWidth: '120px',
              margin: '0 auto',
            }}
          >
            <div
              style={{
                display: 'flex',
                justifyContent: 'space-between',
                alignItems: 'center',
                fontSize: '10px',
                fontWeight: 900,
                color: '#64748b',
              }}
            >
              <span>Ocupação</span>
              <span style={{ color: utilPercent > 80 ? '#f43f5e' : '#10b981' }}>
                {utilPercent.toFixed(0)}%
              </span>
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
                  transition: 'width 0.5s',
                  backgroundColor: utilPercent > 80 ? '#f43f5e' : '#10b981',
                  width: `${utilPercent}%`,
                }}
              />
            </div>
          </div>
        ) : (
          <span
            style={{
              fontSize: '10px',
              fontWeight: 700,
              color: '#94a3b8',
            }}
          >
            Sem Limite
          </span>
        );
      },
      align: 'center' as const,
    },
    {
      header: 'Saldo Disponível',
      accessor: (item: any) => (
        <div
          style={{
            width: '100%',
            textAlign: 'right',
            fontWeight: 900,
            color: item.saldo_atual >= 0 ? '#059669' : '#e11d48',
          }}
        >
          {Number(item.saldo_atual).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}
        </div>
      ),
      align: 'right' as const,
    },
  ];

  return (
    <div className="bank-accounts-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Financeiro', href: '/financeiro/intelligence' },
              { label: 'Contas Bancárias' },
            ]}
          />
          <h1 className="page-title">Contas Bancárias</h1>
          <p className="page-subtitle" style={{ marginTop: '8px' }}>
            Centralização de saldos bancários, monitoramento de custódia e controle de liquidez.
          </p>
        </div>
        <div className="page-actions">
          <button
            className="glass-btn secondary"
            onClick={() => navigate('/financeiro/credito-rural')}
          >
            <Landmark size={18} />
            Crédito rural
          </button>
          <button
            className="glass-btn secondary"
            onClick={() => navigate('/financeiro/conciliacao')}
          >
            <Layout size={18} />
            Conciliação
          </button>
          {canWrite && (
            <button className="glass-btn secondary" onClick={() => setIsTransferOpen(true)}>
              <ArrowRightLeft size={18} />
              Transferir
            </button>
          )}
          {canWrite && (
            <button className="primary-btn" onClick={handleOpenCreate}>
              <Plus size={18} />
              Nova conta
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
                  icon={Wallet}
                  color=""
                  periodLabel="Mês Atual"
                />
              ))
          : (stats || []).map((stat, idx) => (
              <TauzeStatCard
                key={idx}
                label={stat.label}
                value={stat.value}
                icon={stat.icon}
                color={stat.color}
                progress={stat.progress}
                change={stat.change || '---'}
                trend={stat.trend as 'up' | 'down' | undefined}
                sparkline={stat.sparkline}
                periodLabel={stat.periodLabel}
              />
            ))}
      </div>

      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          <button
            className={`tauze-tab-item ${activeTab === 'BALANCES' ? 'active' : ''}`}
            onClick={() => setActiveTab('BALANCES')}
          >
            Saldos Consolidados
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'CASHFLOW' ? 'active' : ''}`}
            onClick={() => setActiveTab('CASHFLOW')}
          >
            Com saldo positivo
          </button>
        </div>

        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Pesquisar por banco, agência ou conta..."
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
                const menu = document.getElementById('export-menu-bank');
                if (menu) {
                  menu.classList.toggle('active');
                }
              }}
            >
              <FileText size={20} />
            </button>
            <div id="export-menu-bank" className="export-menu">
              <button
                onClick={() => {
                  handleExport('csv');
                  document.getElementById('export-menu-bank')?.classList.remove('active');
                }}
              >
                Excel (.CSV)
              </button>
              <button
                onClick={() => {
                  handleExport('excel');
                  document.getElementById('export-menu-bank')?.classList.remove('active');
                }}
              >
                Excel (.xlsx)
              </button>
              <button
                onClick={() => {
                  handleExport('pdf');
                  document.getElementById('export-menu-bank')?.classList.remove('active');
                }}
              >
                PDF
              </button>
            </div>
          </div>
        </div>

        <BankAccountFilterModal
          isOpen={showAdvancedFilters}
          onClose={() => setShowAdvancedFilters(false)}
          filters={filterValues}
          setFilters={
            setFilterValues as unknown as (
              f: import('../../types/pages').GenericFilterValues
            ) => void
          }
        />
      </div>

      <div className="management-content">
        {viewMode === 'list' ? (
          <ModernTable
            emptyState={
              accounts.length === 0 ? (
                <EmptyState
                  title="Nenhuma conta bancária"
                  description="Você ainda não possui contas bancárias cadastradas para esta unidade. Comece adicionando sua primeira conta para gerir a tesouraria."
                  actionLabel="Nova Conta"
                  onAction={handleOpenCreate}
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
            data={accounts.filter((acc) => {
              const matchesSearch =
                (acc.banco || '').toLowerCase().includes(searchTerm.toLowerCase()) ||
                String(acc.agencia || '')
                  .toLowerCase()
                  .includes(searchTerm.toLowerCase()) ||
                (acc.conta || '').toLowerCase().includes(searchTerm.toLowerCase());
              const matchesTab = activeTab === 'BALANCES' ? true : acc.saldo_atual > 0;

              const matchesType = filterValues.type === 'all' || acc.tipo === filterValues.type;
              const matchesBalance =
                filterValues.balanceStatus === 'all' ||
                (filterValues.balanceStatus === 'positive'
                  ? acc.saldo_atual >= 0
                  : acc.saldo_atual < 0);
              const matchesInst =
                filterValues.institution === 'all' ||
                (acc.banco || '').toLowerCase().includes(filterValues.institution.toLowerCase());

              return matchesSearch && matchesTab && matchesType && matchesBalance && matchesInst;
            })}
            columns={tableColumns}
            loading={loading}
            hideHeader={true}
            actions={(item) => (
              <div className="modern-actions">
                <button
                  className="action-dot info"
                  onClick={() => handleViewStatement(item)}
                  title="Extrato"
                >
                  <FileText size={18} />
                </button>
                {canWrite && (
                  <button
                    className="action-dot edit"
                    onClick={() => handleOpenEdit(item)}
                    title="Editar"
                  >
                    <Edit3 size={18} />
                  </button>
                )}
                {canWrite && (
                  <button
                    className="action-dot info"
                    onClick={() => handleAlternarAtiva(item)}
                    title={item.ativa === false ? 'Reativar conta' : 'Desativar conta'}
                  >
                    <Power size={18} />
                  </button>
                )}
                {canWrite && (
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
            {(() => {
              const filteredAccounts = accounts.filter((acc) => {
                const matchesSearch =
                  (acc.banco || '').toLowerCase().includes(searchTerm.toLowerCase()) ||
                  String(acc.agencia || '')
                    .toLowerCase()
                    .includes(searchTerm.toLowerCase()) ||
                  (acc.conta || '').toLowerCase().includes(searchTerm.toLowerCase());
                const matchesTab = activeTab === 'BALANCES' ? true : acc.saldo_atual > 0;

                const matchesType = filterValues.type === 'all' || acc.tipo === filterValues.type;
                const matchesBalance =
                  filterValues.balanceStatus === 'all' ||
                  (filterValues.balanceStatus === 'positive'
                    ? acc.saldo_atual >= 0
                    : acc.saldo_atual < 0);
                const matchesInst =
                  filterValues.institution === 'all' ||
                  (acc.banco || '').toLowerCase().includes(filterValues.institution.toLowerCase());

                return matchesSearch && matchesTab && matchesType && matchesBalance && matchesInst;
              });

              if (loading) {
                return <CartoesCarregando />;
              }
              if (filteredAccounts.length === 0) {
                return (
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
                      <Building2 size={22} style={{ color: 'hsl(var(--brand))' }} />
                    </div>
                    <h3
                      style={{
                        fontSize: '14px',
                        fontWeight: 800,
                        color: 'hsl(var(--text-main))',
                        margin: 0,
                      }}
                    >
                      Nenhuma conta bancária encontrada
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
                      Não há contas que correspondam aos filtros atuais.
                    </p>
                    {!searchTerm && (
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
                        <span>Nova conta</span>
                      </button>
                    )}
                  </div>
                );
              }

              return filteredAccounts.map((acc) => (
                <motion.div
                  key={acc.id}
                  initial={{ opacity: 0, y: 10 }}
                  animate={{ opacity: 1, y: 0 }}
                  className="cartao-lista active"
                >
                  <div className="card-left-section">
                    <div className="card-avatar">
                      <Building2 size={32} />
                    </div>
                    <div className="card-bottom-actions">
                      <button
                        className="action-icon-btn info"
                        onClick={() => handleViewStatement(acc)}
                        title="Extrato"
                      >
                        <FileText size={14} />
                      </button>
                      {canWrite && (
                        <button
                          className="action-icon-btn edit"
                          onClick={() => handleOpenEdit(acc)}
                          title="Editar"
                        >
                          <Edit3 size={14} />
                        </button>
                      )}
                      {canWrite && (
                        <button
                          className="action-icon-btn edit"
                          onClick={() => handleAlternarAtiva(acc)}
                          title={acc.ativa === false ? 'Reativar conta' : 'Desativar conta'}
                        >
                          <Power size={14} />
                        </button>
                      )}
                      {canWrite && (
                        <button
                          className="action-icon-btn delete"
                          onClick={() => handleDelete(acc.id)}
                          title="Excluir"
                        >
                          <Trash2 size={14} />
                        </button>
                      )}
                    </div>
                  </div>

                  <div className="card-main-content">
                    <div className="card-header-info">
                      <h3 title={acc.banco}>{acc.banco}</h3>
                      <div
                        style={{
                          display: 'flex',
                          gap: '8px',
                          alignItems: 'center',
                          marginTop: '4px',
                        }}
                      >
                        <span className="card-role-badge">{acc.tipo || 'CONTA CORRENTE'}</span>
                        {acc.ativa === false && <span className="card-role-badge">Inativa</span>}
                      </div>
                    </div>

                    <div className="card-meta-grid">
                      <div className="meta-item">
                        <Wallet size={14} className="meta-icon" />
                        <span
                          style={{
                            fontWeight: 800,
                            color: acc.saldo_atual >= 0 ? 'hsl(var(--brand))' : '#ef4444',
                            fontSize: '14px',
                          }}
                        >
                          {Number(acc.saldo_atual).toLocaleString('pt-BR', {
                            style: 'currency',
                            currency: 'BRL',
                          })}
                        </span>
                      </div>

                      {acc.limite_credito > 0 && (
                        <div className="limit-utilization-area">
                          <div className="limit-header">
                            <span>Uso do Limite</span>
                            <span>
                              {acc.saldo_atual < 0
                                ? ((Math.abs(acc.saldo_atual) / acc.limite_credito) * 100).toFixed(
                                    0
                                  )
                                : 0}
                              %
                            </span>
                          </div>
                          <div className="limit-bar-bg">
                            <div
                              className="limit-bar-fill"
                              style={{
                                width: `${acc.saldo_atual < 0 ? Math.min(100, (Math.abs(acc.saldo_atual) / acc.limite_credito) * 100) : 0}%`,
                                background: '#ef4444',
                              }}
                            />
                          </div>
                        </div>
                      )}

                      <div className="meta-item">
                        <CreditCard size={14} className="meta-icon" />
                        <span>
                          Ag: {acc.agencia} | Cc: {acc.conta}
                        </span>
                      </div>

                      <div className="meta-item">
                        <MapPin size={14} className="meta-icon" />
                        <span
                          className="card-role-badge"
                          style={corDoVinculo(acc)}
                          title={semFazenda(acc) ? DICA_SEM_FAZENDA : undefined}
                        >
                          {nomeDoVinculo(acc)}
                        </span>
                      </div>
                    </div>
                    <div
                      className="card-footer-meta"
                      style={{
                        display: 'flex',
                        justifyContent: 'space-between',
                        alignItems: 'center',
                        gap: '8px',
                        borderTop: '1px dashed rgba(148, 163, 184, 0.15)',
                        paddingTop: '6px',
                        marginTop: '12px',
                      }}
                    >
                      <div
                        className="meta-item"
                        style={{
                          display: 'flex',
                          alignItems: 'center',
                          gap: '4px',
                          fontSize: '10px',
                          fontWeight: 800,
                          color: '#10b981',
                        }}
                      >
                        <Clock size={12} style={{ color: '#10b981' }} />
                        <span>Saldo atualizado manualmente</span>
                      </div>
                    </div>
                  </div>
                </motion.div>
              ));
            })()}
            <button className="cartao-novo" onClick={handleOpenCreate}>
              <Plus size={32} />
              <span>Nova conta</span>
            </button>
          </motion.div>
        )}
      </div>

      <style>{`
        .limit-utilization-area {
          margin: 2px 0;
          display: flex;
          flex-direction: column;
          gap: 4px;
        }

        .limit-header {
          display: flex;
          justify-content: space-between;
          font-size: 10px;
          font-weight: 800;
          color: hsl(var(--text-muted));
        }

        .limit-bar-bg {
          height: 4px;
          background: hsl(var(--bg-main));
          border-radius: 100px;
          overflow: hidden;
        }

        .limit-bar-fill {
          height: 100%;
          border-radius: 100px;
          transition: 1s cubic-bezier(0.4, 0, 0.2, 1);
        }
      `}</style>

      <BankAccountForm
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        actionId={formActionId}
        onSubmit={handleSubmit}
        initialData={selectedAccount}
      />

      <TransferenciaPanel
        isOpen={isTransferOpen}
        onClose={() => setIsTransferOpen(false)}
        onDone={() => {
          atualizarCadastro(queryClient, 'contas_bancarias');
        }}
      />
      <HistoryModal
        isOpen={isHistoryModalOpen}
        onClose={() => setIsHistoryModalOpen(false)}
        title="Dossiê Financeiro"
        subtitle="Rastreabilidade de saldos e movimentações bancárias"
        items={historyItems}
        loading={historyLoading}
      />
    </div>
  );
};
