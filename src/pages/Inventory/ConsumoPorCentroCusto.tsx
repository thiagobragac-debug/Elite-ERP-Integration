import { decimal } from '../../utils/format';
import React, { useMemo, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { FileText, BarChart2 } from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../lib/supabase';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { getTodayStr } from '../../utils/date';

type Agrupamento = 'centro' | 'maquina' | 'pasto' | 'lote';

const ROTULO_CENTRO: Record<string, string> = {
  frota: 'Frota',
  pasto: 'Pasto',
  lavoura: 'Lavoura',
  bovinocultura: 'Bovinocultura',
  infra: 'Infraestrutura',
};

interface Saida {
  id: string;
  quantidade: number;
  custo_unitario: number;
  centro_custo: string | null;
  maquina_id: string | null;
  pasto_id: string | null;
  lote_pecuario_id: string | null;
  detalhe_centro_custo: string | null;
}

/**
 * Soma o consumo (quantidade × custo) por centro de custo, máquina, pasto ou lote.
 * Fica de fora: saídas já estornadas, transferências e ajustes de inventário.
 */
export function agruparConsumo(
  saidas: Saida[],
  estornadas: Set<string>,
  por: Agrupamento,
  nomes: Record<string, string> = {}
): { chave: string; rotulo: string; valor: number; linhas: number }[] {
  const mapa = new Map<string, { rotulo: string; valor: number; linhas: number }>();
  for (const s of saidas) {
    if (estornadas.has(s.id)) {
      continue;
    }
    let chave: string | null;
    let rotulo: string;
    if (por === 'centro') {
      chave = s.centro_custo || 'sem';
      rotulo = s.centro_custo
        ? ROTULO_CENTRO[s.centro_custo] || s.centro_custo
        : 'Sem centro de custo';
    } else {
      const id =
        por === 'maquina' ? s.maquina_id : por === 'pasto' ? s.pasto_id : s.lote_pecuario_id;
      chave = id || 'sem';
      rotulo = id ? nomes[id] || 'Cadastro removido' : 'Sem destino informado';
    }
    const atual = mapa.get(chave) || { rotulo, valor: 0, linhas: 0 };
    atual.valor += Number(s.quantidade) * Number(s.custo_unitario || 0);
    atual.linhas += 1;
    mapa.set(chave, atual);
  }
  return [...mapa.entries()]
    .map(([chave, v]) => ({ chave, ...v, valor: Math.round(v.valor * 100) / 100 }))
    .sort((a, b) => b.valor - a.valor);
}

const moeda = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

export const ConsumoPorCentroCusto: React.FC = () => {
  const { activeTenantId, activeFarmId, isGlobalMode, applyFarmFilter } = useFarmFilter();
  const hoje = getTodayStr();
  const [de, setDe] = useState(`${hoje.slice(0, 8)}01`);
  const [ate, setAte] = useState(hoje);
  const [por, setPor] = useState<Agrupamento>('centro');

  const { data, isLoading } = useQuery({
    queryKey: ['consumo_centro_custo', activeTenantId, activeFarmId, isGlobalMode, de, ate],
    queryFn: async () => {
      const saidas: Saida[] = [];
      for (let from = 0; ; from += 1000) {
        let q = supabase
          .from('movimentacoes_estoque')
          .select(
            'id, quantidade, custo_unitario, centro_custo, maquina_id, pasto_id, lote_pecuario_id, detalhe_centro_custo, observacao'
          )
          .eq('tenant_id', activeTenantId)
          .in('tipo', ['SAIDA', 'CONSUMO'])
          .is('deleted_at', null)
          .gte('data_movimentacao', de)
          .lte('data_movimentacao', ate)
          // "diferente de" sozinho descartaria a saída manual, que não tem origem nem observação
          .or('origem.is.null,origem.neq.INVENTARIO')
          .or(
            'observacao.is.null,and(observacao.not.like.transfer_id:*,observacao.not.like.estorno_de:*)'
          )
          .order('id')
          .range(from, from + 999);
        q = applyFarmFilter(q);
        const { data: rows, error } = await q;
        if (error) {
          throw error;
        }
        saidas.push(...((rows || []) as any[]));
        if (!rows || rows.length < 1000) {
          break;
        }
      }
      const estornadas = new Set<string>();
      for (let from = 0; ; from += 1000) {
        let q = supabase
          .from('movimentacoes_estoque')
          .select('observacao')
          .eq('tenant_id', activeTenantId)
          .like('observacao', 'estorno_de:%')
          .gte('data_movimentacao', de)
          .order('id')
          .range(from, from + 999);
        q = applyFarmFilter(q);
        const { data: rows, error } = await q;
        if (error) {
          throw error;
        }
        (rows || []).forEach((r: any) =>
          estornadas.add(String(r.observacao).replace('estorno_de:', '').trim())
        );
        if (!rows || rows.length < 1000) {
          break;
        }
      }
      const ids = (campo: keyof Saida) =>
        [...new Set(saidas.map((s) => s[campo] as string | null).filter(Boolean))] as string[];
      const nomes: Record<string, string> = {};
      const [m, p, l] = await Promise.all([
        ids('maquina_id').length
          ? supabase.from('maquinas').select('id, nome').in('id', ids('maquina_id'))
          : { data: [] as any[] },
        ids('pasto_id').length
          ? supabase.from('pastos').select('id, nome').in('id', ids('pasto_id'))
          : { data: [] as any[] },
        ids('lote_pecuario_id').length
          ? supabase.from('lotes').select('id, nome').in('id', ids('lote_pecuario_id'))
          : { data: [] as any[] },
      ]);
      [...(m.data || []), ...(p.data || []), ...(l.data || [])].forEach(
        (r: any) => (nomes[r.id] = r.nome)
      );
      return { saidas, estornadas, nomes };
    },
    enabled: !!activeTenantId && (isGlobalMode || !!activeFarmId),
  });

  const linhas = useMemo(
    () =>
      data && Array.isArray(data.saidas)
        ? agruparConsumo(data.saidas, data.estornadas, por, data.nomes)
        : [],
    [data, por]
  );
  const total = linhas.reduce((a, l) => a + l.valor, 0);

  const exportar = (f: 'csv' | 'excel' | 'pdf') => {
    const dados = linhas.map((l) => ({
      Destino: l.rotulo,
      Saidas: l.linhas,
      Valor: l.valor,
    }));
    if (!dados.length) {
      return toast.error('Nada para exportar neste período.');
    }
    if (f === 'csv') {
      exportToCSV(dados, 'consumo_por_centro_de_custo');
    } else if (f === 'excel') {
      exportToExcel(dados, 'consumo_por_centro_de_custo');
    } else {
      exportToPDF(dados, 'consumo_por_centro_de_custo', 'Consumo por centro de custo');
    }
  };

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
      <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'center' }}>
        <input
          type="date"
          className="tauze-input"
          value={de}
          onChange={(e) => setDe(e.target.value)}
        />
        <input
          type="date"
          className="tauze-input"
          value={ate}
          onChange={(e) => setAte(e.target.value)}
        />
        <select
          className="tauze-input"
          value={por}
          onChange={(e) => setPor(e.target.value as Agrupamento)}
        >
          <option value="centro">Por centro de custo</option>
          <option value="maquina">Por máquina</option>
          <option value="pasto">Por pasto</option>
          <option value="lote">Por lote de animais</option>
        </select>
        <button className="icon-btn-secondary" title="Exportar CSV" onClick={() => exportar('csv')}>
          <FileText size={20} />
        </button>
        <button
          className="icon-btn-secondary"
          title="Exportar Excel"
          onClick={() => exportar('excel')}
        >
          xlsx
        </button>
        <button className="icon-btn-secondary" title="Exportar PDF" onClick={() => exportar('pdf')}>
          pdf
        </button>
        <strong style={{ marginLeft: 'auto' }}>Total: {moeda(total)}</strong>
      </div>
      <ModernTable
        mobileCards
        emptyState={
          <EmptyState
            title="Nenhum consumo no período"
            description="Só entram saídas de estoque (sem transferências, ajustes de inventário e lançamentos estornados)."
            icon={BarChart2}
          />
        }
        data={linhas}
        columns={[
          { header: 'Destino', accessor: (l: any) => <b>{l.rotulo}</b>, align: 'left' as const },
          { header: 'Saídas', accessor: (l: any) => l.linhas, align: 'center' as const },
          {
            header: 'Valor consumido',
            accessor: (l: any) => moeda(l.valor),
            align: 'right' as const,
          },
          {
            header: '% do total',
            accessor: (l: any) => (total > 0 ? `${decimal((l.valor / total) * 100, 1)}%` : '—'),
            align: 'right' as const,
          },
        ]}
        loading={isLoading}
        hideHeader={true}
        searchPlaceholder=""
      />
    </div>
  );
};
