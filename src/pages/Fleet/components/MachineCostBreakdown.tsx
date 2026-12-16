import React from 'react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';

interface Composicao {
  uso: number | null;
  usa_km: boolean;
  combustivel_un: number | null;
  manutencao_un: number | null;
  depreciacao_un: number | null;
  pneus_un: number | null;
  fixos_un: number | null;
  operador_un: number | null;
}

const brl = (v: number | null | undefined) =>
  v === null || v === undefined
    ? '—'
    : Number(v).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/** Soma das parcelas que existem (parcela sem dado conta como zero e fica "—" na linha). */
export const totalPorUnidade = (c: Composicao): number =>
  [c.combustivel_un, c.manutencao_un, c.depreciacao_un, c.pneus_un, c.fixos_un, c.operador_un]
    .map((v) => Number(v) || 0)
    .reduce((a, b) => a + b, 0);

export const MachineCostBreakdown: React.FC<{ maquinaId: string }> = ({ maquinaId }) => {
  const { data, isLoading } = useQuery({
    queryKey: ['frota_custo_composicao', maquinaId],
    queryFn: async () => {
      const { data: r, error } = await supabase
        .from('vw_frota_custo_composicao' as never)
        .select('*')
        .eq('maquina_id', maquinaId)
        .maybeSingle();
      if (error) {
        throw error;
      }
      return r as unknown as Composicao | null;
    },
  });
  if (isLoading || !data) {
    return null;
  }
  const un = data.usa_km ? 'km' : 'h';
  const linhas: [string, number | null][] = [
    ['Combustível', data.combustivel_un],
    ['Manutenção', data.manutencao_un],
    ['Depreciação', data.depreciacao_un],
    ['Pneus', data.pneus_un],
    ['Fixos (seguro, licenciamento, aluguel, juros)', data.fixos_un],
    ['Operador', data.operador_un],
  ];
  return (
    <div className="glass-card" style={{ padding: 16 }} data-testid="composicao-custo">
      <h4 className="tauze-label" style={{ marginTop: 0 }}>
        Composição do custo por {un}
      </h4>
      {data.uso ? (
        <table style={{ width: '100%', fontSize: 13 }}>
          <tbody>
            {linhas.map(([nome, v]) => (
              <tr key={nome}>
                <td>{nome}</td>
                <td style={{ textAlign: 'right' }}>{brl(v)}</td>
              </tr>
            ))}
            <tr>
              <td>
                <strong>Total</strong>
              </td>
              <td style={{ textAlign: 'right' }}>
                <strong>{brl(totalPorUnidade(data))}</strong>
              </td>
            </tr>
          </tbody>
        </table>
      ) : (
        <p style={{ margin: 0, fontSize: 13 }}>
          Ainda não há leituras suficientes para calcular o custo por {un}.
        </p>
      )}
    </div>
  );
};
