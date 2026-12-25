import { quantos } from '../../../lib/concordar';
import React from 'react';
import { useNavigate } from 'react-router-dom';
import { useQuery } from '@tanstack/react-query';
import { CalendarClock, Scale } from 'lucide-react';
import { QuadroDoPainel } from './partesDoPainel';
import { supabase } from '../../../lib/supabase';
import { soDaEspecie, temAbate } from '../../../constants/especies';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { useParametrosPecuaria } from '../../../hooks/useParametrosPecuaria';
import { fetchAllRows } from '../../../utils/supabasePaging';
import {
  preverRebanho,
  DIAS_SEM_PESAGEM,
  type AnimalPrevisao,
  type LotePrevisao,
} from '../../../utils/previsaoRebanho';

/** Dois quadros da Visão geral (BOV-A-17): o que fica pronto para abate em 30/60/90 dias e quais lotes estão sem pesar. */
export const PrevisaoRebanhoCards: React.FC = () => {
  const navigate = useNavigate();
  const { activeTenantId, activeFarmId, isGlobalMode, applyFarmFilter, especieId } =
    useFarmFilter();
  const { pesoBoiGordo, rendimentoCarcacaPct } = useParametrosPecuaria();

  const { data, isError } = useQuery({
    queryKey: [
      'report',
      'previsao_rebanho',
      activeTenantId,
      activeFarmId,
      isGlobalMode,
      ...(especieId ? [especieId] : []),
    ],
    enabled: !!activeTenantId && temAbate(especieId),
    staleTime: 10 * 60 * 1000,
    queryFn: async () => {
      const db = supabase as any;
      const animais = await fetchAllRows<AnimalPrevisao>((de, ate) =>
        soDaEspecie(
          (applyFarmFilter as any)(
            db
              .from('animais')
              .select(
                'raca, especie_id, sexo, data_nascimento, peso_atual, peso_inicial, lote_id, data_ultima_pesagem'
              )
              .eq('tenant_id', activeTenantId)
              .or('status.ilike.ativo,status.ilike.quarentena')
              .is('deleted_at', null)
          ),
          especieId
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

  // a tropa não tem abate nem lote: os dois quadros não dizem nada dela
  if (!temAbate(especieId)) {
    return null;
  }

  const previsao = data
    ? preverRebanho({
        animais: data.animais,
        lotes: data.lotes,
        gmdPorLote: new Map(
          data.gmd.filter((g) => g.gmd != null).map((g) => [g.lote_id, Number(g.gmd)])
        ),
        lotesConfinados: new Set(data.confinados.map((c) => c.lote_id)),
        pesoBoiGordo,
        rendimentoPct: rendimentoCarcacaPct,
      })
    : null;
  const espera = isError ? 'Não foi possível carregar agora.' : 'Carregando...';
  const semPesagem = previsao?.semPesagem ?? [];

  return (
    <>
      <QuadroDoPainel
        titulo="Previsão de abate"
        icone={CalendarClock}
        nota="Acumulado dos animais de engorda, em @ de carcaça, pelo GMD do lote. Sem GMD medido não entra."
      >
        {!previsao ? (
          <p className="pr-vazio">{espera}</p>
        ) : (
          <dl className="pr-faixas">
            {previsao.faixas.map((f) => (
              <div key={f.dias}>
                <dt>Em {quantos(f.dias, 'dia', 'dias')}</dt>
                <dd>
                  <strong>{quantos(f.cabecas, 'cabeça', 'cabeças')}</strong>
                  {f.arrobas.toLocaleString('pt-BR', { maximumFractionDigits: 0 })} @
                </dd>
              </div>
            ))}
          </dl>
        )}
      </QuadroDoPainel>
      <QuadroDoPainel
        titulo="Lotes sem pesagem recente"
        icone={Scale}
        nota={`Avisa após ${DIAS_SEM_PESAGEM.confinamento} dias no confinamento e ${DIAS_SEM_PESAGEM.pasto} a pasto.`}
        abrir={{ rotulo: 'Abrir pesagens', aoClicar: () => navigate('/rebanho/pesagem') }}
      >
        {!previsao ? (
          <p className="pr-vazio">{espera}</p>
        ) : semPesagem.length === 0 ? (
          <p className="pr-vazio">Todos os lotes estão em dia.</p>
        ) : (
          <ul className="pr-linhas">
            {semPesagem.slice(0, 4).map((l) => (
              <li key={l.loteId} className="pr-linha">
                <span>{l.nome}</span>
                <span className="pr-valor">
                  {l.dias === null ? 'Nunca pesado' : `Há ${quantos(l.dias, 'dia', 'dias')}`}
                </span>
              </li>
            ))}
            {semPesagem.length > 4 && (
              <li className="pr-linha">
                <span className="pr-vazio">e mais {semPesagem.length - 4}</span>
              </li>
            )}
          </ul>
        )}
      </QuadroDoPainel>
    </>
  );
};
