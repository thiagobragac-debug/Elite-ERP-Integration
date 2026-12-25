import React, { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { Boxes, Search, DollarSign, Warehouse, TrendingUp } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { getTodayStr } from '../../utils/date';
import { totaisPosicao, type LinhaPosicao } from '../../lib/estoqueConsultas';
import { lerTudo } from '../../utils/supabasePaging';
import { BotaoExportar } from '../../components/DataTable/BotaoExportar';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { CartoesSemDados } from '../../components/Cards/CartoesSemDados';

const moeda = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
const qtd = (v: number) => Number(v).toLocaleString('pt-BR', { maximumFractionDigits: 3 });

/** Posição de estoque em uma data (EST-23): saldo, custo médio e valor por item e depósito. */
export const PosicaoEstoque: React.FC = () => {
  const { activeTenantId, activeFarmId, isGlobalMode } = useFarmFilter();
  const [data, setData] = useState(getTodayStr());
  const [busca, setBusca] = useState('');

  const { data: linhas = [], isLoading } = useQuery({
    queryKey: ['posicao_estoque', activeTenantId, activeFarmId, isGlobalMode, data],
    enabled: !!activeTenantId && !!data && (isGlobalMode || !!activeFarmId),
    queryFn: async () => {
      const { data: r, error } = await lerTudo<any>(
        supabase
          .rpc('get_posicao_estoque', {
            p_tenant_id: activeTenantId,
            p_fazenda_id: isGlobalMode ? null : activeFarmId,
            p_data: data,
          })
          .order('produto_nome')
          .order('deposito_nome')
          .order('produto_id')
          .order('deposito_id')
      );
      if (error) {
        throw error;
      }
      return ((r || []) as LinhaPosicao[]).map((l, i) => ({ ...l, id: i }));
    },
  });

  const filtradas = linhas.filter(
    (l) =>
      !busca || `${l.produto_nome} ${l.deposito_nome}`.toLowerCase().includes(busca.toLowerCase())
  );
  const tot = totaisPosicao(filtradas);
  const maior = [...filtradas].sort((a, b) => Number(b.valor) - Number(a.valor))[0];

  const exportar = (formato: 'csv' | 'excel' | 'pdf') => {
    const dados = filtradas.map((l) => ({
      Item: l.produto_nome,
      Depósito: l.deposito_nome,
      Unidade: l.unidade,
      Quantidade: l.quantidade,
      'Custo médio': l.custo_medio,
      Valor: l.valor,
    }));
    const nome = `posicao_estoque_${data}`;
    if (formato === 'csv') {
      exportToCSV(dados, nome);
    } else if (formato === 'excel') {
      exportToExcel(dados, nome);
    } else {
      exportToPDF(dados, nome, `Posição de estoque em ${data.split('-').reverse().join('/')}`);
    }
  };

  return (
    <div className="animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Estoque & Insumos', href: '/estoque/dashboard' },
              { label: 'Posição em data' },
            ]}
          />
          <h1 className="page-title">Posição de estoque em data</h1>
          <p className="page-subtitle">
            Quanto havia de cada item, em cada depósito, ao fim do dia escolhido (para fechamento e
            inventário).
          </p>
        </div>
      </header>
      {filtradas.length > 0 ? (
        <div className="next-gen-kpi-grid">
          <TauzeStatCard
            label="Valor do estoque"
            value={moeda(tot.valor)}
            subtitle={`Em ${data.split('-').reverse().join('/')}`}
            icon={DollarSign}
            color="#10b981"
          />
          <TauzeStatCard
            label="Itens com saldo"
            value={tot.itens}
            subtitle="Itens diferentes"
            icon={Boxes}
            color="#3b82f6"
          />
          <TauzeStatCard
            label="Depósitos"
            value={tot.depositos}
            subtitle="Com algum item guardado"
            icon={Warehouse}
            color="#f59e0b"
          />
          <TauzeStatCard
            label="Maior valor parado"
            value={moeda(Number(maior?.valor ?? 0))}
            subtitle={maior?.produto_nome ?? '---'}
            icon={TrendingUp}
            color="#8b5cf6"
          />
        </div>
      ) : (
        <CartoesSemDados
          rotulos={['Valor do estoque', 'Itens com saldo', 'Depósitos', 'Maior valor parado']}
          carregando={isLoading}
        />
      )}

      <div className="tauze-controls-row">
        <input
          type="date"
          className="tauze-input"
          aria-label="Data da posição"
          value={data}
          max={getTodayStr()}
          onChange={(e) => setData(e.target.value)}
        />
        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            className="tauze-search-input"
            placeholder="Buscar item ou depósito…"
            value={busca}
            onChange={(e) => setBusca(e.target.value)}
          />
        </div>
        <BotaoExportar aoExportar={exportar} desabilitado={!filtradas.length} />
      </div>
      <ModernTable
        mobileCards
        loading={isLoading}
        emptyState={
          <EmptyState
            title="Sem saldo nesta data"
            description="Nenhum item tinha saldo na data escolhida."
            icon={Boxes}
          />
        }
        data={filtradas as (LinhaPosicao & { id: number })[]}
        columns={[
          {
            header: 'Item',
            accessor: (l: LinhaPosicao) => <b>{l.produto_nome}</b>,
            align: 'left' as const,
          },
          { header: 'Depósito', accessor: (l: LinhaPosicao) => l.deposito_nome },
          {
            header: 'Qtd.',
            accessor: (l: LinhaPosicao) => `${qtd(l.quantidade)} ${l.unidade}`,
            align: 'right' as const,
          },
          {
            header: 'Custo médio',
            accessor: (l: LinhaPosicao) => moeda(Number(l.custo_medio || 0)),
            align: 'right' as const,
          },
          {
            header: 'Valor',
            accessor: (l: LinhaPosicao) => moeda(Number(l.valor || 0)),
            align: 'right' as const,
          },
        ]}
      />
    </div>
  );
};

export default PosicaoEstoque;
