import React from 'react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';

interface LinhaCentro {
  centro_id: string | null;
  centro_nome: string;
  tipo: string;
  receita_realizada: number;
  despesa_realizada: number;
  resultado_realizado: number;
  receita_prevista: number;
  despesa_prevista: number;
}

const brl = (v: number) =>
  Number(v || 0).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/** FIN-15: o que cada centro de custo recebeu e gastou no período (caixa), mais o que ainda vence. */
export const ResultadoPorCentro: React.FC<{ inicio: string; fim: string }> = ({ inicio, fim }) => {
  const { activeTenantId, activeFarmId } = useFarmFilter();
  const { data, isLoading, error } = useQuery({
    queryKey: ['financeiro_resultado_por_centro', activeTenantId, activeFarmId, inicio, fim],
    enabled: !!activeTenantId && !!inicio && !!fim && inicio <= fim,
    queryFn: async () => {
      const { data: linhas, error: e } = await supabase.rpc('financeiro_resultado_por_centro', {
        p_inicio: inicio,
        p_fim: fim,
        p_fazenda: activeFarmId || null,
      });
      if (e) {
        throw e;
      }
      return (linhas || []) as LinhaCentro[];
    },
  });

  if (error) {
    return null; // função ainda não aplicada no banco: não polui a tela do DRE
  }
  const th: React.CSSProperties = { textAlign: 'right', padding: '8px 12px', fontSize: 11 };
  const td: React.CSSProperties = { textAlign: 'right', padding: '8px 12px', fontSize: 12 };
  return (
    <section style={{ marginTop: 20 }}>
      <h3 style={{ fontSize: 14, margin: '0 4px 4px' }}>Resultado por centro de custo</h3>
      <p style={{ margin: '0 4px 10px', fontSize: 12, color: 'hsl(var(--text-muted))' }}>
        Regime de caixa: o que foi recebido e pago no período, por centro. “A vencer” é o que está
        em aberto com vencimento no período. Lançamentos sem centro aparecem juntos como “Sem centro
        de custo”.
      </p>
      {isLoading ? (
        <div style={{ padding: 12, fontSize: 12 }}>Carregando…</div>
      ) : !data || data.length === 0 ? (
        <div style={{ padding: 12, fontSize: 12 }}>Nenhum lançamento no período.</div>
      ) : (
        <div
          style={{ overflowX: 'auto', border: '1px solid hsl(var(--border))', borderRadius: 12 }}
        >
          <table style={{ width: '100%', borderCollapse: 'collapse' }}>
            <thead>
              <tr>
                <th style={{ ...th, textAlign: 'left' }}>Centro de custo</th>
                <th style={th}>Recebido</th>
                <th style={th}>Pago</th>
                <th style={th}>Resultado</th>
                <th style={th}>A receber</th>
                <th style={th}>A pagar</th>
              </tr>
            </thead>
            <tbody>
              {data.map((l) => (
                <tr
                  key={l.centro_id ?? 'sem'}
                  style={{ borderTop: '1px solid hsl(var(--border))' }}
                >
                  <td style={{ ...td, textAlign: 'left', fontWeight: 700 }}>{l.centro_nome}</td>
                  <td style={td}>{brl(l.receita_realizada)}</td>
                  <td style={td}>{brl(l.despesa_realizada)}</td>
                  <td
                    style={{
                      ...td,
                      fontWeight: 800,
                      color: Number(l.resultado_realizado) >= 0 ? '#059669' : '#e11d48',
                    }}
                  >
                    {brl(l.resultado_realizado)}
                  </td>
                  <td style={td}>{brl(l.receita_prevista)}</td>
                  <td style={td}>{brl(l.despesa_prevista)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
};
