import { concordar } from '../../lib/concordar';
import React, { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { BookOpen, Boxes, Scale, DollarSign, ArrowLeftRight } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { formatDateBR } from '../../utils/date';
import { rotuloTipoKardex, situacaoLote } from '../../lib/estoqueConsultas';
import { lerTudo } from '../../utils/supabasePaging';
import { BotaoExportar } from '../../components/DataTable/BotaoExportar';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { CartoesSemDados } from '../../components/Cards/CartoesSemDados';

const moeda = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
const qtd = (v: number) => Number(v).toLocaleString('pt-BR', { maximumFractionDigits: 3 });

interface LinhaKardex {
  id: number;
  data_movimentacao: string;
  tipo: string;
  origem_destino: string | null;
  lote: string | null;
  quantidade: number | null;
  custo_unitario: number | null;
  saldo: number;
  custo_medio: number;
  valor_saldo: number;
}

/** Ficha do item (EST-23): kardex por produto e depósito, lotes e saldos por depósito. */
export const FichaItem: React.FC = () => {
  const { activeTenantId, activeFarmId, isGlobalMode } = useFarmFilter();
  const [produtoId, setProdutoId] = useState('');
  const [depositoId, setDepositoId] = useState('');
  const [de, setDe] = useState('');
  const [ate, setAte] = useState('');

  const { data: produtos = [] } = useQuery({
    queryKey: ['ficha_produtos', activeTenantId],
    enabled: !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await lerTudo<any>(
        supabase
          .from('produtos')
          .select('id, nome, unidade')
          .eq('tenant_id', activeTenantId)
          .is('deleted_at', null)
          .eq('is_storable', true)
          .order('nome')
          .order('id')
      );
      if (error) {
        throw error;
      }
      return (data || []) as { id: string; nome: string; unidade: string }[];
    },
  });

  const { data: depositos = [] } = useQuery({
    queryKey: ['ficha_depositos', activeTenantId, activeFarmId, isGlobalMode],
    enabled: !!activeTenantId,
    queryFn: async () => {
      let q = supabase
        .from('depositos')
        .select('id, nome, fazenda_id')
        .eq('tenant_id', activeTenantId)
        .is('deleted_at', null)
        .order('nome');
      if (!isGlobalMode && activeFarmId) {
        q = q.eq('fazenda_id', activeFarmId);
      }
      const { data, error } = await q;
      if (error) {
        throw error;
      }
      return (data || []) as { id: string; nome: string }[];
    },
  });

  const produto = produtos.find((p) => p.id === produtoId);

  const { data: saldos = [] } = useQuery({
    queryKey: ['ficha_saldos', activeTenantId, produtoId],
    enabled: !!activeTenantId && !!produtoId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('saldos_estoque')
        .select('deposito_id, quantidade, custo_medio')
        .eq('tenant_id', activeTenantId)
        .eq('produto_id', produtoId);
      if (error) {
        throw error;
      }
      return (data || []) as { deposito_id: string; quantidade: number; custo_medio: number }[];
    },
  });

  const { data: kardex = [], isLoading: carregandoKardex } = useQuery({
    queryKey: ['ficha_kardex', activeTenantId, produtoId, depositoId, de, ate],
    enabled: !!activeTenantId && !!produtoId && !!depositoId,
    queryFn: async () => {
      const { data, error } = await lerTudo<any>(
        supabase
          .rpc('get_kardex', {
            p_tenant_id: activeTenantId,
            p_produto_id: produtoId,
            p_deposito_id: depositoId,
            p_de: de || null,
            p_ate: ate || null,
          })
          .order('ordem')
      );
      if (error) {
        throw error;
      }
      return ((data || []) as Omit<LinhaKardex, 'id'>[]).map((l, i) => ({ ...l, id: i }));
    },
  });

  const { data: lotes = [] } = useQuery({
    queryKey: ['ficha_lotes', activeTenantId, produtoId, depositoId],
    enabled: !!activeTenantId && !!produtoId && !!depositoId,
    queryFn: async () => {
      const { data, error } = await lerTudo<any>(
        supabase
          .rpc('get_lotes_deposito', {
            p_tenant_id: activeTenantId,
            p_deposito_id: depositoId,
            p_produto_id: produtoId,
          })
          .order('validade', { nullsFirst: false })
          .order('lote')
      );
      if (error) {
        throw error;
      }
      return ((data || []) as any[]).filter((l) => Number(l.quantidade) > 0);
    },
  });

  const nomeDep = (id: string) => depositos.find((d) => d.id === id)?.nome || '—';
  const saldosVisiveis = saldos
    .filter((s) => Number(s.quantidade) !== 0 && depositos.some((d) => d.id === s.deposito_id))
    .map((s, i) => ({ ...s, id: i }));

  const ultima = kardex[kardex.length - 1];
  const movimentos = kardex.filter((l) => l.tipo !== 'SALDO_ANTERIOR');

  const exportar = (formato: 'csv' | 'excel' | 'pdf') => {
    const dados = kardex.map((l) => ({
      Data: formatDateBR(l.data_movimentacao),
      Tipo: rotuloTipoKardex(l.tipo),
      'Origem/Destino': l.origem_destino || '',
      Lote: l.lote || '',
      Quantidade: l.quantidade ?? '',
      'Custo unit.': l.custo_unitario ?? '',
      Saldo: l.saldo,
      'Custo médio': l.custo_medio,
      'Valor do saldo': l.valor_saldo,
    }));
    const nome = `ficha_${(produto?.nome || 'item').replace(/\s+/g, '_')}`;
    if (formato === 'csv') {
      exportToCSV(dados, nome);
    } else if (formato === 'excel') {
      exportToExcel(dados, nome);
    } else {
      exportToPDF(dados, nome, `Ficha do item — ${produto?.nome || ''}`);
    }
  };

  return (
    <div className="animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Estoque & Insumos', href: '/estoque/dashboard' },
              { label: 'Ficha do item' },
            ]}
          />
          <h1 className="page-title">Ficha do item</h1>
          <p className="page-subtitle">
            Kardex por depósito com saldo e custo médio corridos, lotes e saldo em cada depósito.
          </p>
        </div>
      </header>

      {ultima ? (
        <div className="next-gen-kpi-grid">
          <TauzeStatCard
            label="Saldo"
            value={`${Number(ultima.saldo).toLocaleString('pt-BR')} ${produto?.unidade ?? ''}`}
            subtitle={nomeDep(depositoId)}
            icon={Boxes}
            color="#3b82f6"
          />
          <TauzeStatCard
            label="Custo médio"
            value={moeda(Number(ultima.custo_medio))}
            subtitle={`Por ${produto?.unidade ?? 'unidade'}`}
            icon={Scale}
            color="#f59e0b"
          />
          <TauzeStatCard
            label="Valor do saldo"
            value={moeda(Number(ultima.valor_saldo))}
            subtitle="Saldo vezes o custo médio"
            icon={DollarSign}
            color="#10b981"
          />
          <TauzeStatCard
            label="Movimentos no período"
            value={movimentos.length}
            subtitle={
              movimentos.length
                ? `Último em ${formatDateBR(movimentos[movimentos.length - 1].data_movimentacao)}`
                : 'Nenhum no período'
            }
            icon={ArrowLeftRight}
            color="#8b5cf6"
          />
        </div>
      ) : (
        <CartoesSemDados
          rotulos={['Saldo', 'Custo médio', 'Valor do saldo', 'Movimentos no período']}
          carregando={carregandoKardex && !!produtoId && !!depositoId}
        />
      )}

      <div className="tauze-controls-row">
        <select
          className="tauze-input"
          aria-label="Item"
          value={produtoId}
          onChange={(e) => setProdutoId(e.target.value)}
          style={{ minWidth: 240 }}
        >
          <option value="">Escolha o item…</option>
          {produtos.map((p) => (
            <option key={p.id} value={p.id}>
              {p.nome} ({p.unidade})
            </option>
          ))}
        </select>
        <select
          className="tauze-input"
          aria-label="Depósito"
          value={depositoId}
          onChange={(e) => setDepositoId(e.target.value)}
        >
          <option value="">Escolha o depósito…</option>
          {depositos.map((d) => (
            <option key={d.id} value={d.id}>
              {d.nome}
            </option>
          ))}
        </select>
        <input
          type="date"
          className="tauze-input"
          aria-label="De"
          value={de}
          onChange={(e) => setDe(e.target.value)}
        />
        <input
          type="date"
          className="tauze-input"
          aria-label="Até"
          value={ate}
          onChange={(e) => setAte(e.target.value)}
        />
        <BotaoExportar aoExportar={exportar} desabilitado={!kardex.length} />
      </div>

      {!produtoId ? (
        <EmptyState
          title="Escolha um item"
          description="Escolha o item e o depósito para ver a ficha."
          icon={BookOpen}
        />
      ) : (
        <div style={{ display: 'flex', flexDirection: 'column', gap: 20 }}>
          <section>
            <h3 style={{ margin: '0 0 8px' }}>Saldo por depósito</h3>
            <ModernTable
              mobileCards
              emptyState={
                <EmptyState
                  title="Sem saldo em nenhum depósito"
                  description="O item não tem saldo."
                  icon={BookOpen}
                />
              }
              data={saldosVisiveis}
              columns={[
                {
                  header: 'Depósito',
                  accessor: (s: any) => <b>{nomeDep(s.deposito_id)}</b>,
                  align: 'left' as const,
                },
                {
                  header: 'Saldo',
                  accessor: (s: any) => `${qtd(s.quantidade)} ${produto?.unidade || ''}`,
                  align: 'right' as const,
                },
                {
                  header: 'Custo médio',
                  accessor: (s: any) => moeda(Number(s.custo_medio || 0)),
                  align: 'right' as const,
                },
                {
                  header: 'Valor',
                  accessor: (s: any) => moeda(Number(s.quantidade) * Number(s.custo_medio || 0)),
                  align: 'right' as const,
                },
              ]}
            />
          </section>

          {depositoId && (
            <>
              <section>
                <h3 style={{ margin: '0 0 8px' }}>Lotes no depósito</h3>
                <ModernTable
                  mobileCards
                  emptyState={
                    <EmptyState
                      title="Sem lotes com saldo"
                      description="Este item não tem lote com saldo neste depósito."
                      icon={BookOpen}
                    />
                  }
                  data={lotes.map((l: any, i: number) => ({ ...l, id: i }))}
                  columns={[
                    {
                      header: 'Lote',
                      accessor: (l: any) => <b>{l.lote}</b>,
                      align: 'left' as const,
                    },
                    {
                      header: 'Validade',
                      accessor: (l: any) => formatDateBR(l.validade, 'Sem validade'),
                    },
                    {
                      header: 'Qtd.',
                      accessor: (l: any) => qtd(l.quantidade),
                      align: 'right' as const,
                    },
                    {
                      header: 'Situação',
                      accessor: (l: any) => {
                        const s = situacaoLote(l.dias_para_vencer);
                        return s === 'vencido'
                          ? 'Vencido'
                          : s === 'vence_logo'
                            ? concordar(`Vence em ${l.dias_para_vencer} dia(s)`)
                            : s === 'ok'
                              ? 'Dentro da validade'
                              : 'Sem validade';
                      },
                    },
                  ]}
                />
              </section>

              <section>
                <h3 style={{ margin: '0 0 8px' }}>Kardex</h3>
                <ModernTable
                  mobileCards
                  loading={carregandoKardex}
                  emptyState={
                    <EmptyState
                      title="Sem movimentações"
                      description="Nenhuma movimentação no período."
                      icon={BookOpen}
                    />
                  }
                  data={kardex as LinhaKardex[]}
                  columns={[
                    {
                      header: 'Data',
                      accessor: (l: LinhaKardex) => formatDateBR(l.data_movimentacao),
                    },
                    { header: 'Tipo', accessor: (l: LinhaKardex) => rotuloTipoKardex(l.tipo) },
                    {
                      header: 'Origem / destino',
                      accessor: (l: LinhaKardex) => l.origem_destino || '—',
                      align: 'left' as const,
                    },
                    { header: 'Lote', accessor: (l: LinhaKardex) => l.lote || '—' },
                    {
                      header: 'Qtd.',
                      accessor: (l: LinhaKardex) =>
                        l.quantidade === null ? '—' : qtd(l.quantidade),
                      align: 'right' as const,
                    },
                    {
                      header: 'Saldo',
                      accessor: (l: LinhaKardex) => qtd(l.saldo),
                      align: 'right' as const,
                    },
                    {
                      header: 'Custo médio',
                      accessor: (l: LinhaKardex) => moeda(Number(l.custo_medio || 0)),
                      align: 'right' as const,
                    },
                    {
                      header: 'Valor do saldo',
                      accessor: (l: LinhaKardex) => moeda(Number(l.valor_saldo || 0)),
                      align: 'right' as const,
                    },
                  ]}
                />
              </section>
            </>
          )}
        </div>
      )}
    </div>
  );
};

export default FichaItem;
