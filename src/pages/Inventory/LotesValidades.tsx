import React, { useMemo, useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useSearchParams } from 'react-router-dom';
import toast from 'react-hot-toast';
import {
  Search,
  Trash2,
  ClipboardCheck,
  Boxes,
  AlertTriangle,
  CalendarClock,
  HelpCircle,
} from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { usePermissions } from '../../hooks/usePermissions';
import { useConfirm } from '../../contexts/ConfirmContext';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { formatDateBR, getTodayStr } from '../../utils/date';
import { traduzErroEstoque } from '../../lib/estoqueErros';
import { registrarMovimentacoes } from '../../lib/movimentacaoEstoque';
import { lerTudo } from '../../utils/supabasePaging';
import { BotaoExportar } from '../../components/DataTable/BotaoExportar';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { CartoesSemDados } from '../../components/Cards/CartoesSemDados';

export type FaixaValidade = 'todas' | 'vencido' | 'ate30' | 'f31_60' | 'f61_90' | 'acima90' | 'sem';

/** Faixa de vencimento de um lote a partir dos dias que faltam (null = sem validade). */
export function faixaDeValidade(dias: number | null | undefined): Exclude<FaixaValidade, 'todas'> {
  if (dias === null || dias === undefined) {
    return 'sem';
  }
  if (dias < 0) {
    return 'vencido';
  }
  if (dias <= 30) {
    return 'ate30';
  }
  if (dias <= 60) {
    return 'f31_60';
  }
  if (dias <= 90) {
    return 'f61_90';
  }
  return 'acima90';
}

const FAIXAS: { key: FaixaValidade; label: string }[] = [
  { key: 'todas', label: 'Todos' },
  { key: 'vencido', label: 'Vencidos' },
  { key: 'ate30', label: 'Até 30 dias' },
  { key: 'f31_60', label: '31 a 60' },
  { key: 'f61_90', label: '61 a 90' },
  { key: 'acima90', label: 'Acima de 90' },
  { key: 'sem', label: 'Sem validade' },
];

const moeda = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
const qtd = (v: number) => Number(v).toLocaleString('pt-BR', { maximumFractionDigits: 3 });

export const LotesValidades: React.FC = () => {
  const { activeTenantId, activeFarmId, isGlobalMode } = useFarmFilter();
  const { can } = usePermissions();
  const { confirm } = useConfirm();
  const queryClient = useQueryClient();
  const podeEscrever = can('logistica', 'write');
  const [params, setParams] = useSearchParams();
  const faixa = (params.get('faixa') as FaixaValidade) || 'todas';
  const [busca, setBusca] = useState('');
  const [baixando, setBaixando] = useState<string | null>(null);

  const setFaixa = (f: FaixaValidade) =>
    setParams(
      (prev) => {
        const n = new URLSearchParams(prev);
        n.set('faixa', f);
        return n;
      },
      { replace: true }
    );

  const { data: linhas = [], isLoading } = useQuery({
    queryKey: ['lotes_validades', activeTenantId, activeFarmId, isGlobalMode],
    queryFn: async () => {
      const { data: lotes, error } = await lerTudo<any>(
        supabase
          .rpc('get_lotes_estoque', {
            p_tenant_id: activeTenantId,
            p_fazenda_id: isGlobalMode ? null : activeFarmId,
            p_produto_id: null,
          })
          .order('produto_id')
          .order('deposito_id')
          .order('validade', { nullsFirst: false })
          .order('lote')
      );
      if (error) {
        throw error;
      }
      const [deps, saldos] = await Promise.all([
        supabase.from('depositos').select('id, nome, fazenda_id').eq('tenant_id', activeTenantId),
        lerTudo<any>(
          supabase
            .from('saldos_estoque')
            .select('produto_id, deposito_id, custo_medio')
            .eq('tenant_id', activeTenantId)
            .order('produto_id')
            .order('deposito_id')
        ),
      ]);
      const nomeDep: Record<string, any> = {};
      (deps.data || []).forEach((d: any) => (nomeDep[d.id] = d));
      const custo: Record<string, number> = {};
      (saldos.data || []).forEach(
        (s: any) => (custo[`${s.produto_id}|${s.deposito_id}`] = Number(s.custo_medio || 0))
      );
      return ((lotes as any[]) || [])
        .filter((l) => Number(l.quantidade) > 0)
        .map((l) => ({
          ...l,
          // A RPC não devolve id; a tabela usa este campo como chave da linha.
          id: `${l.produto_id}|${l.deposito_id}|${l.lote}`,
          deposito_nome: nomeDep[l.deposito_id]?.nome || '—',
          fazenda_id: nomeDep[l.deposito_id]?.fazenda_id,
          valor: Number(l.quantidade) * (custo[`${l.produto_id}|${l.deposito_id}`] || 0),
          faixa: faixaDeValidade(l.dias_para_vencer),
        }));
    },
    enabled: !!activeTenantId && (isGlobalMode || !!activeFarmId),
  });

  const contagem = useMemo(() => {
    const c: Record<string, number> = { todas: linhas.length };
    linhas.forEach((l: any) => (c[l.faixa] = (c[l.faixa] || 0) + 1));
    return c;
  }, [linhas]);

  const filtradas = useMemo(
    () =>
      linhas
        .filter((l: any) => faixa === 'todas' || l.faixa === faixa)
        .filter(
          (l: any) =>
            !busca ||
            `${l.produto_nome} ${l.lote} ${l.deposito_nome}`
              .toLowerCase()
              .includes(busca.toLowerCase())
        )
        .sort((a: any, b: any) => (a.dias_para_vencer ?? 99999) - (b.dias_para_vencer ?? 99999)),
    [linhas, faixa, busca]
  );

  const darBaixa = async (l: any) => {
    const ok = await confirm({
      title: 'Dar baixa por vencimento',
      description: `Baixar ${qtd(l.quantidade)} de "${l.produto_nome}" (lote ${l.lote}, ${l.deposito_nome}) como perda por vencimento?`,
      confirmText: 'Dar baixa',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!ok) {
      return;
    }
    setBaixando(l.id);
    try {
      const { data: u } = await supabase.auth.getUser();
      const hoje = getTodayStr();
      await registrarMovimentacoes([
        {
          produto_id: l.produto_id,
          tipo: 'SAIDA',
          quantidade: Number(l.quantidade),
          deposito_id: l.deposito_id,
          data_movimentacao: hoje,
          origem_destino: 'Vencimento | baixa de lote vencido',
          motivo: 'Vencimento',
          retirado_por: u?.user?.email || 'Sistema',
          responsavel: u?.user?.email || 'Sistema',
          lote: l.lote,
          data_validade: l.validade,
          fazenda_id: l.fazenda_id,
          tenant_id: activeTenantId,
        },
      ]);
      toast.success('Baixa por vencimento registrada.');
      queryClient.invalidateQueries({ queryKey: ['lotes_validades'] });
      queryClient.invalidateQueries({ queryKey: ['inventory_products'] });
    } catch (e: any) {
      toast.error(`Não foi possível dar baixa: ${traduzErroEstoque(e?.message)}`);
    } finally {
      setBaixando(null);
    }
  };

  const soma = (f?: string) =>
    linhas.reduce((s: number, l: any) => (!f || l.faixa === f ? s + l.valor : s), 0);

  const exportar = (formato: 'csv' | 'excel' | 'pdf') => {
    const dados = filtradas.map((l: any) => ({
      Produto: l.produto_nome,
      Deposito: l.deposito_nome,
      Lote: l.lote,
      Validade: l.validade ? formatDateBR(l.validade) : 'Sem validade',
      Dias_para_vencer: l.dias_para_vencer ?? '',
      Quantidade: Number(l.quantidade),
      Valor: Number(l.valor.toFixed(2)),
    }));
    if (dados.length === 0) {
      toast.error('Nada para exportar com este filtro.');
      return;
    }
    if (formato === 'csv') {
      exportToCSV(dados, 'lotes_e_validades');
    } else if (formato === 'excel') {
      exportToExcel(dados, 'lotes_e_validades');
    } else {
      exportToPDF(dados, 'lotes_e_validades', 'Lotes e validades');
    }
  };

  const corDias = (l: any) =>
    l.faixa === 'vencido' ? '#dc2626' : l.faixa === 'ate30' ? '#d97706' : 'hsl(var(--text-main))';

  const columns = [
    {
      header: 'Produto',
      accessor: (l: any) => <span style={{ fontWeight: 800 }}>{l.produto_nome}</span>,
      align: 'left' as const,
    },
    { header: 'Depósito', accessor: (l: any) => l.deposito_nome, align: 'left' as const },
    { header: 'Lote', accessor: (l: any) => l.lote, align: 'left' as const },
    {
      header: 'Validade',
      accessor: (l: any) => (l.validade ? formatDateBR(l.validade) : 'Sem validade'),
      align: 'center' as const,
    },
    {
      header: 'Vence em',
      accessor: (l: any) => (
        <span style={{ fontWeight: 800, color: corDias(l) }}>
          {l.dias_para_vencer === null
            ? '—'
            : l.dias_para_vencer < 0
              ? `venceu há ${-l.dias_para_vencer} d`
              : `${l.dias_para_vencer} d`}
        </span>
      ),
      align: 'center' as const,
    },
    { header: 'Quantidade', accessor: (l: any) => qtd(l.quantidade), align: 'right' as const },
    { header: 'Valor', accessor: (l: any) => moeda(l.valor), align: 'right' as const },
  ];

  return (
    <div className="management-page">
      <header className="page-header">
        <Breadcrumb
          paths={[{ label: 'Estoque', href: '/estoque/dashboard' }, { label: 'Lotes e validades' }]}
        />
        <h1 className="page-title">Lotes e validades</h1>
        <p className="page-subtitle">Lotes com saldo em estoque, por faixa de vencimento.</p>
      </header>
      {!isLoading && linhas.length > 0 ? (
        <div className="next-gen-kpi-grid">
          <TauzeStatCard
            label="Lotes com saldo"
            value={linhas.length}
            subtitle={`${moeda(soma())} em estoque`}
            icon={Boxes}
            color="#3b82f6"
          />
          <TauzeStatCard
            label="Vencidos"
            value={contagem.vencido || 0}
            subtitle={`${moeda(soma('vencido'))} para dar baixa`}
            icon={AlertTriangle}
            color="#ef4444"
          />
          <TauzeStatCard
            label="Vencem em 30 dias"
            value={contagem.ate30 || 0}
            subtitle={`${moeda(soma('ate30'))} em risco`}
            icon={CalendarClock}
            color="#f59e0b"
          />
          <TauzeStatCard
            label="Sem validade"
            value={contagem.sem || 0}
            subtitle="Lotes sem data informada"
            icon={HelpCircle}
            color="#64748b"
          />
        </div>
      ) : (
        <CartoesSemDados
          rotulos={['Lotes com saldo', 'Vencidos', 'Vencem em 30 dias', 'Sem validade']}
          carregando={isLoading}
        />
      )}

      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          {FAIXAS.map((f) => (
            <button
              key={f.key}
              className={`tauze-tab-item ${faixa === f.key ? 'active' : ''}`}
              onClick={() => setFaixa(f.key)}
            >
              {f.label} ({contagem[f.key] || 0})
            </button>
          ))}
        </div>
        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Buscar por produto, lote ou depósito..."
            value={busca}
            onChange={(e) => setBusca(e.target.value)}
          />
        </div>
        <BotaoExportar aoExportar={exportar} />
      </div>

      <div className="management-content">
        <ModernTable
          mobileCards
          emptyState={
            <EmptyState
              title="Nenhum lote nesta faixa"
              description="Só entram aqui os lotes com saldo. Produtos que controlam lote e validade aparecem assim que entram no estoque."
              icon={ClipboardCheck}
            />
          }
          data={filtradas}
          columns={columns}
          loading={isLoading}
          hideHeader={true}
          searchPlaceholder="Filtrar lotes..."
          actions={(l: any) =>
            podeEscrever && l.faixa === 'vencido' ? (
              <div className="modern-actions">
                <button
                  className="action-dot delete"
                  title="Dar baixa por vencimento"
                  disabled={baixando === l.id}
                  onClick={() => darBaixa(l)}
                >
                  <Trash2 size={18} />
                </button>
              </div>
            ) : null
          }
        />
      </div>
    </div>
  );
};
