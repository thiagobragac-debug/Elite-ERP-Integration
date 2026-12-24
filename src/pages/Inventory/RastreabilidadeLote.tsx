import { concordar } from '../../lib/concordar';
import React, { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { Search } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { formatDateBR } from '../../utils/date';
import { lerTudo } from '../../utils/supabasePaging';

/** Rastreabilidade (EST-29 item 9): do lote do produto até os animais que receberam. */
export const RastreabilidadeLote: React.FC = () => {
  const { activeTenantId, activeFarmId, isGlobalMode } = useFarmFilter();
  const [produtoId, setProdutoId] = useState('');
  const [lote, setLote] = useState('');
  const [consulta, setConsulta] = useState<{ produtoId: string; lote: string } | null>(null);

  const { data: produtos = [] } = useQuery({
    queryKey: ['rastreio_produtos', activeTenantId],
    enabled: !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await lerTudo<any>(
        supabase
          .from('produtos')
          .select('id, nome')
          .eq('tenant_id', activeTenantId)
          .is('deleted_at', null)
          .eq('is_storable', true)
          .order('nome')
          .order('id')
      );
      if (error) {
        throw error;
      }
      return (data || []) as { id: string; nome: string }[];
    },
  });

  const { data: linhas = [], isLoading } = useQuery({
    queryKey: ['rastreio_lote', activeTenantId, activeFarmId, isGlobalMode, consulta],
    enabled: !!activeTenantId && !!consulta,
    queryFn: async () => {
      const { data, error } = await lerTudo<any>(
        supabase
          .rpc('get_rastreabilidade_lote', {
            p_tenant_id: activeTenantId,
            p_produto_id: consulta!.produtoId,
            p_lote: consulta!.lote,
            p_fazenda_id: isGlobalMode ? null : activeFarmId,
          })
          .order('data_manejo', { ascending: false })
          .order('brinco')
          .order('animal_id')
          .order('titulo')
      );
      if (error) {
        throw error;
      }
      return ((data || []) as any[]).map((l, i) => ({ ...l, id: i }));
    },
  });

  const animais = new Set(linhas.map((l: any) => l.animal_id).filter(Boolean)).size;

  return (
    <div className="animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Estoque & Insumos', href: '/estoque/dashboard' },
              { label: 'Rastreabilidade' },
            ]}
          />
          <h1 className="page-title">Rastreabilidade de lote</h1>
          <p className="page-subtitle">
            Informe o produto e o lote para ver em quais animais foi aplicado (recall e auditoria
            sanitária).
          </p>
        </div>
      </header>
      <form
        style={{ display: 'flex', gap: 8, flexWrap: 'wrap', margin: '12px 0' }}
        onSubmit={(e) => {
          e.preventDefault();
          if (produtoId && lote.trim()) {
            setConsulta({ produtoId, lote: lote.trim() });
          }
        }}
      >
        <select
          className="tauze-input"
          aria-label="Produto"
          value={produtoId}
          onChange={(e) => setProdutoId(e.target.value)}
          style={{ minWidth: 240 }}
        >
          <option value="">Escolha o produto…</option>
          {produtos.map((p) => (
            <option key={p.id} value={p.id}>
              {p.nome}
            </option>
          ))}
        </select>
        <input
          className="tauze-input"
          aria-label="Lote do produto"
          placeholder="Lote do produto"
          value={lote}
          onChange={(e) => setLote(e.target.value)}
        />
        <button type="submit" className="primary-btn" disabled={!produtoId || !lote.trim()}>
          <Search size={16} /> Rastrear
        </button>
        {consulta && !isLoading && (
          <strong style={{ marginLeft: 'auto', alignSelf: 'center' }}>
            {concordar(`${linhas.length} aplicação(ões) em ${animais} animal(is)`)}
          </strong>
        )}
      </form>
      {!consulta ? (
        <EmptyState
          title="Informe produto e lote"
          description="O resultado mostra data, animal, lote pecuário e aplicador."
          icon={Search}
        />
      ) : (
        <ModernTable
          mobileCards
          loading={isLoading}
          emptyState={
            <EmptyState
              title="Nenhuma aplicação encontrada"
              description="Este lote não foi aplicado em nenhum animal registrado."
              icon={Search}
            />
          }
          data={linhas}
          columns={[
            { header: 'Data', accessor: (l: any) => formatDateBR(l.data_manejo) },
            { header: 'Brinco', accessor: (l: any) => <b>{l.brinco || '—'}</b> },
            { header: 'Lote pecuário', accessor: (l: any) => l.lote_pecuario || '—' },
            { header: 'Manejo', accessor: (l: any) => l.titulo || '—', align: 'left' as const },
            { header: 'Situação', accessor: (l: any) => l.status || '—' },
            { header: 'Aplicador', accessor: (l: any) => l.aplicador || '—' },
          ]}
        />
      )}
    </div>
  );
};

export default RastreabilidadeLote;
