import { concordar } from '../../../lib/concordar';
import React, { useEffect, useState } from 'react';
import { Layers } from 'lucide-react';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { formatarReais, type ResultadoLote } from '../../../utils/resultadoLote';

interface LinhaLote {
  lote_id: string;
  lote_nome: string;
  status: string | null;
  cabecas: number;
  despesas: number;
  receitas: number;
  custo_por_cabeca: number | null;
  resultado: number;
  despesas_em_aberto: number;
  // Motor único de custo (PCT-14): todos os animais que passaram pelo lote, inclusive vendidos e baixados.
  cabecas_entraram: number;
  perdas_qtd: number;
  custo_aquisicao: number;
  custo_nutricao: number;
  custo_sanidade: number;
  custo_outros: number;
  custo_perdas: number;
  custo_animais: number;
}

const brl = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/**
 * Custo e resultado por lote. O custo dos animais vem do motor único (o mesmo do painel, do dossiê e da margem
 * da venda) e é dividido pelas cabeças que ENTRARAM no lote; as contas são as lançadas com o lote informado.
 */
export const CustoPorLote: React.FC = () => {
  const { activeTenantId, activeFarmId } = useFarmFilter();
  const [linhas, setLinhas] = useState<LinhaLote[] | null>(null);
  // Resultado do lote (PCT-15): a mesma conta do detalhe do lote, da margem do romaneio e do painel.
  const [resultados, setResultados] = useState<Record<string, ResultadoLote>>({});

  useEffect(() => {
    if (!activeTenantId) {
      return;
    }
    let ativo = true;
    supabase
      .rpc('financeiro_custo_por_lote', { p_fazenda_id: activeFarmId || null })
      .then(({ data, error }) => {
        if (ativo) {
          setLinhas(error ? [] : ((data as LinhaLote[]) || []).map((l) => ({ ...l })));
        }
      });
    supabase
      .rpc('resultado_lotes', { p_fazenda_id: activeFarmId || null })
      .then(({ data, error }) => {
        if (ativo) {
          const mapa: Record<string, ResultadoLote> = {};
          if (!error) {
            ((data as unknown as ResultadoLote[]) || []).forEach((r) => {
              mapa[r.lote_id] = r;
            });
          }
          setResultados(mapa);
        }
      });
    return () => {
      ativo = false;
    };
  }, [activeTenantId, activeFarmId]);

  return (
    <div className="glass-card" style={{ marginTop: 24, padding: 24 }}>
      <h3 style={{ display: 'flex', gap: 8, alignItems: 'center', margin: '0 0 4px' }}>
        <Layers size={18} /> Custo e resultado por lote
      </h3>
      <p style={{ margin: '0 0 16px', fontSize: 12, color: 'hsl(var(--text-muted))' }}>
        O custo dos animais soma compra, trato, sanidade e demais custos de todos os animais que
        passaram pelo lote (vendidos e baixados também) e já inclui o custo dos que morreram. As
        colunas de contas mostram o que foi lançado no Financeiro com o lote informado. A arroba
        produzida e a margem usam a mesma conta do detalhe do lote.
      </p>
      {linhas === null ? (
        <div style={{ fontSize: 13 }}>Carregando...</div>
      ) : linhas.length === 0 ? (
        <div style={{ fontSize: 13, color: 'hsl(var(--text-muted))' }}>
          Nenhum lote com animais ou lançamentos ainda. Quando houver animais em um lote, o custo
          por cabeça aparece aqui.
        </div>
      ) : (
        <table style={{ width: '100%', fontSize: 12, borderCollapse: 'collapse' }}>
          <thead>
            <tr style={{ textAlign: 'right', color: 'hsl(var(--text-muted))' }}>
              <th style={{ textAlign: 'left', padding: 6 }}>Lote</th>
              <th style={{ padding: 6 }}>Entraram</th>
              <th style={{ padding: 6 }}>Hoje</th>
              <th style={{ padding: 6 }}>Custo dos animais</th>
              <th style={{ padding: 6 }}>Custo/cabeça</th>
              <th style={{ padding: 6 }}>Custo da @ produzida</th>
              <th style={{ padding: 6 }}>Custo cabeça-dia</th>
              <th style={{ padding: 6 }}>Margem do lote</th>
              <th style={{ padding: 6 }}>Contas do lote</th>
              <th style={{ padding: 6 }}>Receitas</th>
              <th style={{ padding: 6 }}>Resultado das contas</th>
            </tr>
          </thead>
          <tbody>
            {linhas.map((l) => (
              <tr
                key={l.lote_id}
                style={{ textAlign: 'right', borderTop: '1px solid hsl(var(--border))' }}
              >
                <td style={{ textAlign: 'left', padding: 6, fontWeight: 700 }}>{l.lote_nome}</td>
                <td style={{ padding: 6 }}>{l.cabecas_entraram}</td>
                <td style={{ padding: 6 }}>{l.cabecas}</td>
                <td
                  style={{ padding: 6 }}
                  title={`Compra ${brl(Number(l.custo_aquisicao))} · trato ${brl(Number(l.custo_nutricao))} · sanidade ${brl(Number(l.custo_sanidade))} · outros ${brl(Number(l.custo_outros))}${
                    Number(l.perdas_qtd) > 0
                      ? concordar(
                          ` · inclui ${brl(Number(l.custo_perdas))} de ${l.perdas_qtd} animal(is) perdido(s)`
                        )
                      : ''
                  }`}
                >
                  {brl(Number(l.custo_animais))}
                </td>
                <td style={{ padding: 6 }}>
                  {l.custo_por_cabeca !== null ? brl(Number(l.custo_por_cabeca)) : '—'}
                </td>
                <td
                  style={{ padding: 6 }}
                  title={
                    resultados[l.lote_id]?.principal_sem_perdas
                      ? 'Sem perdas por morte (opção da fazenda)'
                      : 'Com perdas por morte'
                  }
                >
                  {formatarReais(resultados[l.lote_id]?.custo_arroba_produzida)}
                </td>
                <td style={{ padding: 6 }}>
                  {formatarReais(resultados[l.lote_id]?.custo_cabeca_dia)}
                </td>
                <td
                  style={{
                    padding: 6,
                    fontWeight: 800,
                    color: Number(resultados[l.lote_id]?.margem) < 0 ? '#e11d48' : '#059669',
                  }}
                  title={
                    resultados[l.lote_id]?.fechado
                      ? 'Lote encerrado: valores guardados no encerramento'
                      : 'Parcial: o lote ainda não foi encerrado'
                  }
                >
                  {resultados[l.lote_id] ? formatarReais(resultados[l.lote_id]?.margem) : '—'}
                </td>
                <td style={{ padding: 6 }}>{brl(Number(l.despesas))}</td>
                <td style={{ padding: 6 }}>{brl(Number(l.receitas))}</td>
                <td
                  style={{
                    padding: 6,
                    fontWeight: 800,
                    color: Number(l.resultado) < 0 ? '#e11d48' : '#059669',
                  }}
                >
                  {brl(Number(l.resultado))}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
    </div>
  );
};
