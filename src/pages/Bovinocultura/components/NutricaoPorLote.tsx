import React from 'react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { filtroDeEspecie } from '../../../constants/especies';

interface LinhaLote {
  lote_id: string;
  nome: string;
  custo_nutricao: number;
  animal_dias: number;
  diaria: number | null;
  gmd: number | null;
  custo_arroba_produzida: number | null;
}

interface Props {
  tenantId: string | null;
  fazendaId: string | null;
  especieId?: string | null;
}

const brl = (v: number | null | undefined) =>
  v == null ? '—' : Number(v).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/** NUT-10: o que o dono olha na nutrição — quanto custa a diária por cabeça e a @ que está colocando, por lote. */
export const NutricaoPorLote: React.FC<Props> = ({ tenantId, fazendaId, especieId }) => {
  const { data, isLoading, error } = useQuery({
    queryKey: ['nutricaoPorLote', tenantId, fazendaId, ...(especieId ? [especieId] : [])],
    queryFn: async () => {
      const { data: res, error: err } = await (supabase as any).rpc(
        'get_nutricao_indicadores_lote',
        {
          p_tenant_id: tenantId,
          p_fazenda_id: fazendaId,
          p_dias: 30,
          ...filtroDeEspecie(especieId),
        }
      );
      if (err) {
        throw err;
      }
      return res as { lotes: LinhaLote[] };
    },
    enabled: !!tenantId,
    staleTime: 5 * 60 * 1000,
    refetchOnWindowFocus: false,
  });

  const lotes = data?.lotes ?? [];
  if (error || (!isLoading && lotes.length === 0)) {
    return null;
  }

  const th: React.CSSProperties = {
    textAlign: 'right',
    padding: '8px 12px',
    fontSize: '12px',
    color: 'hsl(var(--text-muted))',
    fontWeight: 600,
  };
  const td: React.CSSProperties = { textAlign: 'right', padding: '8px 12px', fontSize: '13px' };

  return (
    <div
      style={{
        marginBottom: '16px',
        border: '1px solid hsl(var(--border))',
        borderRadius: '12px',
        background: 'hsl(var(--bg-card))',
        overflowX: 'auto',
      }}
    >
      <div style={{ padding: '12px 12px 0', fontSize: '14px', fontWeight: 700 }}>
        Custo por lote · últimos 30 dias
      </div>
      <table className="tabela-quadro">
        <thead>
          <tr>
            <th style={{ ...th, textAlign: 'left' }}>Lote</th>
            <th style={th}>Custo do trato</th>
            <th style={th}>Diária por cabeça</th>
            <th style={th}>GMD (kg/dia)</th>
            <th style={th}>Custo da @ produzida</th>
          </tr>
        </thead>
        <tbody>
          {lotes.map((l) => (
            <tr key={l.lote_id} style={{ borderTop: '1px solid hsl(var(--border))' }}>
              <td style={{ ...td, textAlign: 'left', fontWeight: 600 }}>{l.nome}</td>
              <td style={td}>{brl(l.custo_nutricao)}</td>
              <td style={td}>{brl(l.diaria)}</td>
              <td style={td}>
                {l.gmd == null
                  ? 'sem pesagem'
                  : Number(l.gmd).toLocaleString('pt-BR', { maximumFractionDigits: 2 })}
              </td>
              <td style={td} title="Diária ÷ arrobas produzidas por dia (GMD × rendimento ÷ 15 kg)">
                {l.custo_arroba_produzida == null ? 'sem ganho' : brl(l.custo_arroba_produzida)}
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
};
