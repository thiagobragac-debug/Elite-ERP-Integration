import React, { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { avisoSemCustoOrigem } from '../../../utils/valorImplantacao';
import { formatDateBR } from '../../../utils/date';
import { traduzirErroFinanceiro } from '../titulos';

const LIMITE = 20;
const brl = (v: unknown) =>
  Number(v || 0).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/**
 * FIN-12: a DRE lança despesas no mês em que acontecem; a margem do lote guarda os custos no animal
 * até a venda. Este quadro mostra as vendas do período pela segunda conta e explica a diferença.
 */
export const DreConciliacaoLotes: React.FC<{
  tenantId: string;
  fazendaId: string | null;
  inicio: string;
  fim: string;
}> = ({ tenantId, fazendaId, inicio, fim }) => {
  const [aberto, setAberto] = useState(false);

  const { data, isLoading, error } = useQuery({
    queryKey: ['dre_conciliacao_lotes', tenantId, fazendaId, inicio, fim],
    enabled: aberto && !!tenantId,
    queryFn: async () => {
      let q = supabase
        .from('romaneios')
        .select('id, codigo, data, comprador', { count: 'exact' })
        .eq('tenant_id', tenantId)
        .not('acerto_em', 'is', null)
        .gte('data', inicio)
        .lte('data', fim)
        .order('data', { ascending: false })
        .limit(LIMITE);
      if (fazendaId) {
        q = q.eq('fazenda_id', fazendaId);
      }
      const { data: romaneios, error: erro, count } = await q;
      if (erro) {
        throw erro;
      }
      const linhas = await Promise.all(
        (romaneios || []).map(async (r: any) => {
          const { data: mg, error: e } = await supabase.rpc('margem_romaneio', {
            p_romaneio: r.id,
          });
          if (e) {
            throw e;
          }
          return { ...r, mg: mg as any };
        })
      );
      return { linhas, total: count || 0 };
    },
  });

  const soma = (campo: string) =>
    (data?.linhas || []).reduce((t, l) => t + Number(l.mg?.[campo] || 0), 0);
  const capitalizado = soma('custo_total') - soma('custo_aquisicao');

  return (
    <div className="tauze-card" style={{ marginTop: 16, padding: 16 }}>
      <button className="glass-btn secondary" onClick={() => setAberto((v) => !v)}>
        {aberto ? 'Ocultar' : 'Ver'} conciliação com a margem dos lotes vendidos
      </button>
      {aberto && (
        <div style={{ marginTop: 12, fontSize: 13 }}>
          {isLoading && <p>Calculando...</p>}
          {error && (
            <p role="alert" style={{ color: '#e11d48' }}>
              Não foi possível calcular a conciliação: {traduzirErroFinanceiro(error)}
            </p>
          )}
          {data && data.linhas.length === 0 && <p>Nenhuma venda acertada no período.</p>}
          {data && data.linhas.length > 0 && (
            <>
              <div style={{ overflowX: 'auto' }}>
                <table style={{ width: '100%', borderCollapse: 'collapse' }}>
                  <thead>
                    <tr>
                      {['Venda', 'Receita', 'Compra', 'Custo total', 'Margem do lote'].map((h) => (
                        <th key={h} style={{ textAlign: 'right', padding: '6px 10px' }}>
                          {h}
                        </th>
                      ))}
                    </tr>
                  </thead>
                  <tbody>
                    {data.linhas.map((l: any) => (
                      <tr key={l.id}>
                        <td style={{ textAlign: 'right', padding: '6px 10px' }}>
                          {l.codigo || formatDateBR(l.data)} {l.comprador ? `· ${l.comprador}` : ''}
                        </td>
                        {['receita', 'custo_aquisicao', 'custo_total', 'margem_completa'].map(
                          (c) => (
                            <td key={c} style={{ textAlign: 'right', padding: '6px 10px' }}>
                              {brl(l.mg?.[c])}
                            </td>
                          )
                        )}
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
              <p style={{ marginTop: 10 }}>
                <strong>{brl(capitalizado)}</strong> de custos (ração, sanidade, máquina, frete e
                outros) entram na margem do lote junto com a venda, mas na DRE já foram lançados no
                mês em que aconteceram, que pode ser anterior a este período. Por isso os dois
                resultados não precisam coincidir.
              </p>
              {soma('animais_sem_origem') > 0 && (
                <p style={{ color: '#b45309' }}>
                  {avisoSemCustoOrigem(soma('animais_sem_origem'), soma('animais_vendidos'))}
                </p>
              )}
              {data.total > LIMITE && (
                <p style={{ color: '#b45309' }}>
                  Mostrando as {LIMITE} vendas mais recentes de {data.total}. Reduza o período para
                  conferir todas.
                </p>
              )}
            </>
          )}
        </div>
      )}
    </div>
  );
};
