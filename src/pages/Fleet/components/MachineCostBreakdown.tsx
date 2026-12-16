import React, { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { lerNumeroBR } from '../../../lib/marketIndicators';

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

export interface ComparacaoTerceirizar {
  /** custo próprio − preço da hora contratada, por unidade (positivo = terceirizar sai mais barato) */
  diferencaPorUnidade: number;
  terceirizarCompensa: boolean;
  /** custo anual a mais (ou a menos) de manter a máquina, no uso atual */
  diferencaAnual: number | null;
}

/** Comprar × terceirizar: custo próprio por hora (ou km) contra o preço de mercado digitado. */
export function compararTerceirizar(
  custoPorUnidade: number,
  precoMercado: number,
  usoAno: number | null
): ComparacaoTerceirizar | null {
  if (!(custoPorUnidade > 0) || !(precoMercado > 0)) {
    return null;
  }
  const diferencaPorUnidade = custoPorUnidade - precoMercado;
  return {
    diferencaPorUnidade,
    terceirizarCompensa: diferencaPorUnidade > 0,
    diferencaAnual: usoAno && usoAno > 0 ? diferencaPorUnidade * usoAno : null,
  };
}

/** Hora de troca: quanto de manutenção já se gastou em relação ao que a máquina valeria se vendida. */
export const manutencaoSobreRevenda = (
  manutencaoAcumulada: number,
  valorRevenda: number
): number | null =>
  manutencaoAcumulada >= 0 && valorRevenda > 0 ? (manutencaoAcumulada / valorRevenda) * 100 : null;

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
  const [precoHora, setPrecoHora] = useState('');
  const [revenda, setRevenda] = useState('');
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
      {data.uso ? (
        <div style={{ marginTop: 12, fontSize: 13 }} data-testid="comprar-x-terceirizar">
          <strong>Comprar × terceirizar</strong>
          <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', margin: '6px 0' }}>
            <label>
              Preço de mercado da {un === 'km' ? 'km rodado' : 'hora-máquina'} (R$){' '}
              <input
                className="tauze-input"
                inputMode="decimal"
                value={precoHora}
                onChange={(e) => setPrecoHora(e.target.value)}
                aria-label="Preço de mercado da hora-máquina"
              />
            </label>
            <label>
              Valor de revenda (R$){' '}
              <input
                className="tauze-input"
                inputMode="decimal"
                value={revenda}
                onChange={(e) => setRevenda(e.target.value)}
                aria-label="Valor de revenda"
              />
            </label>
          </div>
          {(() => {
            const c = compararTerceirizar(totalPorUnidade(data), lerNumeroBR(precoHora), null);
            const manutJanela = (Number(data.manutencao_un) || 0) * Number(data.uso || 0);
            const rev = manutencaoSobreRevenda(manutJanela, lerNumeroBR(revenda));
            return (
              <>
                {c && (
                  <div>
                    Custo próprio {brl(totalPorUnidade(data))}/{un} contra{' '}
                    {brl(lerNumeroBR(precoHora))}/{un} contratado:{' '}
                    <strong>
                      {c.terceirizarCompensa
                        ? `terceirizar economiza ${brl(c.diferencaPorUnidade)}/${un}`
                        : `ter a máquina economiza ${brl(-c.diferencaPorUnidade)}/${un}`}
                    </strong>
                    .
                  </div>
                )}
                {rev !== null && (
                  <div>
                    Manutenção do período ={' '}
                    {rev.toLocaleString('pt-BR', { maximumFractionDigits: 0 })}% do valor de revenda
                    {rev >= 50 ? ': hora de avaliar a troca.' : '.'}
                  </div>
                )}
              </>
            );
          })()}
        </div>
      ) : null}
    </div>
  );
};
