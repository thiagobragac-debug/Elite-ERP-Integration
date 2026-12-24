import { concordar } from '../../lib/concordar';
import React, { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { FileText, Boxes } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { getTodayStr } from '../../utils/date';
import { totaisPosicao, type LinhaPosicao } from '../../lib/estoqueConsultas';
import { lerTudo } from '../../utils/supabasePaging';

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
      <div
        style={{
          display: 'flex',
          gap: 8,
          flexWrap: 'wrap',
          alignItems: 'center',
          margin: '12px 0',
        }}
      >
        <input
          type="date"
          className="tauze-input"
          aria-label="Data da posição"
          value={data}
          max={getTodayStr()}
          onChange={(e) => setData(e.target.value)}
        />
        <input
          className="tauze-input"
          placeholder="Buscar item ou depósito…"
          value={busca}
          onChange={(e) => setBusca(e.target.value)}
        />
        <button
          className="icon-btn-secondary"
          title="Exportar CSV"
          onClick={() => exportar('csv')}
          disabled={!filtradas.length}
        >
          <FileText size={20} />
        </button>
        <button
          className="icon-btn-secondary"
          title="Exportar Excel"
          onClick={() => exportar('excel')}
          disabled={!filtradas.length}
        >
          xlsx
        </button>
        <button
          className="icon-btn-secondary"
          title="Exportar PDF"
          onClick={() => exportar('pdf')}
          disabled={!filtradas.length}
        >
          pdf
        </button>
        <strong style={{ marginLeft: 'auto' }}>
          {concordar(`${tot.itens} item(ns) em ${tot.depositos} depósito(s) · ${moeda(tot.valor)}`)}
        </strong>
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
