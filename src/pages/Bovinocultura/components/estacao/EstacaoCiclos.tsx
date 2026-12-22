import React from 'react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../../../lib/supabase';
import { formatDateBR } from '../../../../utils/date';

interface Ciclo {
  ciclo: number;
  inicio: string;
  expostas: number;
  prenhas: number;
  sem_diagnostico: number;
}
interface MesParicao {
  mes: string;
  previstos: number;
  nascidos: number;
}

const barra = (valor: number, maximo: number, cor: string) => (
  <span
    style={{
      display: 'block',
      height: 8,
      borderRadius: 4,
      background: cor,
      width: `${maximo > 0 ? (valor / maximo) * 100 : 0}%`,
    }}
  />
);

/** Prenhez por ciclo de 21 dias e curva de parição da estação. */
export const EstacaoCiclos: React.FC<{ estacaoId: string }> = ({ estacaoId }) => {
  const { data, error } = useQuery({
    // começa com 'estacao_monta_fatos' para ser atualizado junto quando um evento é lançado
    queryKey: ['estacao_monta_fatos', 'ciclos', estacaoId],
    queryFn: async () => {
      const { data, error } = await (supabase as any).rpc('reproducao_estacao_ciclos', {
        p_estacao_id: estacaoId,
      });
      if (error) {
        throw error;
      }
      return data as { ciclos: Ciclo[]; paricao: MesParicao[] };
    },
  });

  if (error) {
    return <p className="estacao-aviso">Não foi possível carregar os ciclos da estação.</p>;
  }
  if (!data || data.ciclos.length === 0) {
    return null;
  }
  const maxParto = Math.max(1, ...data.paricao.flatMap((m) => [m.previstos, m.nascidos]));
  return (
    <div style={{ display: 'grid', gap: 20, marginTop: 20 }}>
      <table style={{ width: '100%', fontSize: 13 }}>
        <caption style={{ textAlign: 'left', fontWeight: 800 }}>
          Prenhez por ciclo de 21 dias
        </caption>
        <thead>
          <tr>
            <th align="left">Ciclo</th>
            <th align="right">Expostas</th>
            <th align="right">Prenhas</th>
            <th align="right">Sem diagnóstico</th>
            <th align="right">Prenhez</th>
          </tr>
        </thead>
        <tbody>
          {data.ciclos.map((c) => (
            <tr key={c.ciclo}>
              <td>
                {c.ciclo}º · a partir de {formatDateBR(c.inicio)}
              </td>
              <td align="right">{c.expostas}</td>
              <td align="right">{c.prenhas}</td>
              <td align="right">{c.sem_diagnostico}</td>
              <td align="right">
                {c.expostas > 0 ? `${Math.round((c.prenhas / c.expostas) * 100)}%` : '—'}
              </td>
            </tr>
          ))}
        </tbody>
      </table>
      {data.paricao.length > 0 && (
        <table style={{ width: '100%', fontSize: 13 }}>
          <caption style={{ textAlign: 'left', fontWeight: 800 }}>
            Curva de parição (previstos e nascidos)
          </caption>
          <tbody>
            {data.paricao.map((m) => (
              <tr key={m.mes}>
                <td style={{ width: 80 }}>{m.mes.split('-').reverse().join('/')}</td>
                <td>
                  {barra(m.previstos, maxParto, 'hsl(var(--border))')}
                  {barra(m.nascidos, maxParto, 'hsl(var(--brand))')}
                </td>
                <td align="right" style={{ width: 90 }}>
                  {m.previstos} / {m.nascidos}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
    </div>
  );
};
