import React, { useEffect, useState } from 'react';
import { Layers } from 'lucide-react';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';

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
}

const brl = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/** Custo e resultado por lote: despesas e receitas lançadas no Financeiro com o lote informado. */
export const CustoPorLote: React.FC = () => {
  const { activeTenantId, activeFarmId } = useFarmFilter();
  const [linhas, setLinhas] = useState<LinhaLote[] | null>(null);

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
        Considera as contas a pagar e a receber lançadas com o lote informado (campo “Lote” do
        lançamento).
      </p>
      {linhas === null ? (
        <div style={{ fontSize: 13 }}>Carregando...</div>
      ) : linhas.length === 0 ? (
        <div style={{ fontSize: 13, color: 'hsl(var(--text-muted))' }}>
          Nenhum lançamento vinculado a lote ainda. Ao lançar uma conta, escolha o lote para ver o
          custo por cabeça e o resultado de cada lote aqui.
        </div>
      ) : (
        <table style={{ width: '100%', fontSize: 12, borderCollapse: 'collapse' }}>
          <thead>
            <tr style={{ textAlign: 'right', color: 'hsl(var(--text-muted))' }}>
              <th style={{ textAlign: 'left', padding: 6 }}>Lote</th>
              <th style={{ padding: 6 }}>Cabeças</th>
              <th style={{ padding: 6 }}>Despesas</th>
              <th style={{ padding: 6 }}>Custo/cabeça</th>
              <th style={{ padding: 6 }}>Receitas</th>
              <th style={{ padding: 6 }}>Resultado</th>
            </tr>
          </thead>
          <tbody>
            {linhas.map((l) => (
              <tr
                key={l.lote_id}
                style={{ textAlign: 'right', borderTop: '1px solid hsl(var(--border))' }}
              >
                <td style={{ textAlign: 'left', padding: 6, fontWeight: 700 }}>{l.lote_nome}</td>
                <td style={{ padding: 6 }}>{l.cabecas}</td>
                <td style={{ padding: 6 }}>{brl(Number(l.despesas))}</td>
                <td style={{ padding: 6 }}>
                  {l.custo_por_cabeca !== null ? brl(Number(l.custo_por_cabeca)) : '—'}
                </td>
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
