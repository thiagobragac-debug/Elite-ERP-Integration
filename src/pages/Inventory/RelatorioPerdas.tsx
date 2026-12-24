import { quantia } from '../../utils/format';
import React, { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { FileText, AlertTriangle } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { getTodayStr } from '../../utils/date';
import { lerTudo } from '../../utils/supabasePaging';

const ROTULO_CATEGORIA: Record<string, string> = {
  PERDA: 'Perda / vencimento',
  INVENTARIO_FALTA: 'Inventário: falta',
  INVENTARIO_SOBRA: 'Inventário: sobra',
  TRANSITO: 'Perda em trânsito',
};

interface LinhaPerda {
  id?: number;
  data: string;
  categoria: string;
  motivo: string;
  produto_nome: string;
  unidade: string;
  deposito_nome: string | null;
  quantidade: number;
  valor: number;
  usuario: string | null;
  detalhe: string | null;
}

const moeda = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/** EST-22: perdas, vencimentos, faltas/sobras de inventário e perdas em trânsito, com valor e responsável. */
export const RelatorioPerdas: React.FC = () => {
  const { activeTenantId, activeFarmId, isGlobalMode } = useFarmFilter();
  const hoje = getTodayStr();
  const [de, setDe] = useState(`${hoje.slice(0, 8)}01`);
  const [ate, setAte] = useState(hoje);

  const { data: linhas = [], isLoading } = useQuery({
    queryKey: ['relatorio_perdas', activeTenantId, activeFarmId, isGlobalMode, de, ate],
    enabled: !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await lerTudo<any>(
        supabase
          .rpc('get_relatorio_perdas', {
            p_tenant_id: activeTenantId,
            p_fazenda_id: isGlobalMode ? null : activeFarmId,
            p_de: de || null,
            p_ate: ate || null,
            p_deposito_id: null,
          })
          .order('data', { ascending: false })
          .order('produto_nome')
          .order('produto_id')
          .order('deposito_id')
          .order('quantidade')
          .order('detalhe')
      );
      if (error) {
        throw error;
      }
      return ((data || []) as LinhaPerda[]).map((l, i) => ({ ...l, id: i }));
    },
  });

  // Sobra de inventário não é perda: aparece no relatório, mas não entra no total de perdas.
  const totalPerdas = linhas
    .filter((l) => l.categoria !== 'INVENTARIO_SOBRA')
    .reduce((s, l) => s + Number(l.valor || 0), 0);

  const exportar = (formato: 'csv' | 'excel' | 'pdf') => {
    const dados = linhas.map((l) => ({
      Data: new Date(`${l.data}T12:00:00`).toLocaleDateString('pt-BR'),
      Tipo: ROTULO_CATEGORIA[l.categoria] || l.categoria,
      Motivo: l.motivo,
      Produto: l.produto_nome,
      Depósito: l.deposito_nome || '',
      Quantidade: l.quantidade,
      Unidade: l.unidade,
      Valor: Number(l.valor || 0),
      Responsável: l.usuario || '',
      Detalhe: l.detalhe || '',
    }));
    if (formato === 'csv') {
      exportToCSV(dados, 'perdas_e_ajustes');
    } else if (formato === 'excel') {
      exportToExcel(dados, 'perdas_e_ajustes');
    } else {
      exportToPDF(dados, 'perdas_e_ajustes', 'Perdas e ajustes de estoque');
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
        <strong style={{ marginLeft: 'auto' }}>Perdas no período: {moeda(totalPerdas)}</strong>
      </div>
      <ModernTable
        mobileCards
        loading={isLoading}
        emptyState={
          <EmptyState
            title="Nenhuma perda ou ajuste no período"
            description="Entram perdas e vencimentos, faltas e sobras de inventário e perdas em trânsito."
            icon={AlertTriangle}
          />
        }
        data={linhas as (LinhaPerda & { id: number })[]}
        columns={[
          {
            header: 'Data',
            accessor: (l: any) => new Date(`${l.data}T12:00:00`).toLocaleDateString('pt-BR'),
          },
          { header: 'Tipo', accessor: (l: any) => ROTULO_CATEGORIA[l.categoria] || l.categoria },
          {
            header: 'Produto',
            accessor: (l: any) => <b>{l.produto_nome}</b>,
            align: 'left' as const,
          },
          { header: 'Depósito', accessor: (l: any) => l.deposito_nome || '—' },
          {
            header: 'Qtd.',
            accessor: (l: any) => `${quantia(l.quantidade)} ${l.unidade}`,
            align: 'right' as const,
          },
          {
            header: 'Valor',
            accessor: (l: any) => moeda(Number(l.valor || 0)),
            align: 'right' as const,
          },
          { header: 'Responsável', accessor: (l: any) => l.usuario || '—' },
          { header: 'Detalhe', accessor: (l: any) => l.detalhe || '—', align: 'left' as const },
        ]}
      />
    </div>
  );
};

export default RelatorioPerdas;
