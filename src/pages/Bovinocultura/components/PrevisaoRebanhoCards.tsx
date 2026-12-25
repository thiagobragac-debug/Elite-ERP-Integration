import { quantos } from '../../../lib/concordar';
import React from 'react';
import { useNavigate } from 'react-router-dom';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { useParametrosPecuaria } from '../../../hooks/useParametrosPecuaria';
import { fetchAllRows } from '../../../utils/supabasePaging';
import {
  preverRebanho,
  DIAS_SEM_PESAGEM,
  type AnimalPrevisao,
  type LotePrevisao,
} from '../../../utils/previsaoRebanho';

const caixa: React.CSSProperties = {
  flex: '1 1 320px',
  padding: '14px 18px',
  borderRadius: 16,
  border: '1px solid var(--border)',
  background: 'hsl(var(--bg-card))',
  fontSize: 13,
};

/** BOV-A-17: o que fica pronto para abate em 30/60/90 dias e quais lotes estão sem pesar. */
export const PrevisaoRebanhoCards: React.FC = () => {
  const navigate = useNavigate();
  const { activeTenantId, activeFarmId, isGlobalMode, applyFarmFilter } = useFarmFilter();
  const { pesoBoiGordo, rendimentoCarcacaPct } = useParametrosPecuaria();

  const { data } = useQuery({
    queryKey: ['report', 'previsao_rebanho', activeTenantId, activeFarmId, isGlobalMode],
    enabled: !!activeTenantId,
    staleTime: 10 * 60 * 1000,
    queryFn: async () => {
      const db = supabase as any;
      const animais = await fetchAllRows<AnimalPrevisao>((de, ate) =>
        (applyFarmFilter as any)(
          db
            .from('animais')
            .select(
              'raca, especie_id, sexo, data_nascimento, peso_atual, peso_inicial, lote_id, data_ultima_pesagem'
            )
            .eq('tenant_id', activeTenantId)
            .or('status.ilike.ativo,status.ilike.quarentena')
            .is('deleted_at', null)
        )
          .order('id')
          .range(de, ate)
      );
      const ids = [...new Set(animais.map((a) => a.lote_id).filter(Boolean))] as string[];
      if (ids.length === 0) {
        return { animais, lotes: [] as LotePrevisao[], gmd: [] as any[], confinados: [] as any[] };
      }
      const [lotes, gmd, confinados] = await Promise.all([
        db.from('lotes').select('id, nome, finalidade').eq('tenant_id', activeTenantId),
        db.rpc('calculate_lotes_gmd', { p_tenant_id: activeTenantId, p_lote_ids: ids }),
        db
          .from('confinamento')
          .select('lote_id')
          .eq('tenant_id', activeTenantId)
          .eq('status', 'active')
          .is('deleted_at', null),
      ]);
      if (lotes.error) {
        throw lotes.error;
      }
      return {
        animais,
        lotes: (lotes.data ?? []) as LotePrevisao[],
        gmd: (gmd.data ?? []) as any[],
        confinados: (confinados.data ?? []) as any[],
      };
    },
  });

  if (!data || data.animais.length === 0) {
    return null;
  }
  const { faixas, semPesagem } = preverRebanho({
    animais: data.animais,
    lotes: data.lotes,
    gmdPorLote: new Map(
      data.gmd.filter((g) => g.gmd != null).map((g) => [g.lote_id, Number(g.gmd)])
    ),
    lotesConfinados: new Set(data.confinados.map((c) => c.lote_id)),
    pesoBoiGordo,
    rendimentoPct: rendimentoCarcacaPct,
  });

  return (
    <div style={{ display: 'flex', flexWrap: 'wrap', gap: 16, margin: '0 0 16px' }}>
      <section style={caixa} aria-label="Previsão de abate">
        <strong>Previsão de abate (cabeças e @ de carcaça, acumulado)</strong>
        <div style={{ display: 'flex', gap: 24, marginTop: 8 }}>
          {faixas.map((f) => (
            <div key={f.dias}>
              <div style={{ fontSize: 11, color: 'var(--text-muted)' }}>
                em {quantos(f.dias, 'dia', 'dias')}
              </div>
              <div style={{ fontWeight: 800 }}>{f.cabecas} cab.</div>
              <div>{f.arrobas.toLocaleString('pt-BR', { maximumFractionDigits: 0 })} @</div>
            </div>
          ))}
        </div>
        <div style={{ fontSize: 11, color: 'var(--text-muted)', marginTop: 6 }}>
          Gado de engorda, pelo GMD do lote (sem GMD medido não entra).
        </div>
      </section>
      <section style={caixa} aria-label="Lotes sem pesagem">
        <strong>Lotes sem pesagem recente</strong>
        {semPesagem.length === 0 ? (
          <div style={{ marginTop: 8 }}>Todos os lotes estão em dia.</div>
        ) : (
          <ul style={{ margin: '8px 0 0', padding: 0, listStyle: 'none' }}>
            {semPesagem.slice(0, 5).map((l) => (
              <li key={l.loteId}>
                {l.nome}:{' '}
                {l.dias === null ? 'nunca pesado' : `há ${quantos(l.dias, 'dia', 'dias')}`}
              </li>
            ))}
            {semPesagem.length > 5 && <li>e mais {semPesagem.length - 5}</li>}
          </ul>
        )}
        <div style={{ fontSize: 11, color: 'var(--text-muted)', marginTop: 6 }}>
          Alerta após {DIAS_SEM_PESAGEM.confinamento} dias no confinamento e{' '}
          {DIAS_SEM_PESAGEM.pasto} a pasto.{' '}
          <button className="view-all-btn" onClick={() => navigate('/rebanho/pesagem')}>
            Abrir pesagens
          </button>
        </div>
      </section>
    </div>
  );
};
