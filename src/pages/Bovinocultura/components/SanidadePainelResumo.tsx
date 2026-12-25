import React from 'react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { useTenantFarm } from '../../../contexts/TenantContext';
import { filtroDeEspecie } from '../../../constants/especies';
import { NumerosDeApoio } from '../../../components/Cards/NumerosDeApoio';

interface PainelSanidade {
  atrasados?: number;
  proximos_7d?: number;
  custo_periodo?: number;
  custo_por_cabeca?: number | null;
  animais_tratados?: number;
  doses?: number;
  custo_por_lote?: Array<{
    lote: string;
    cabecas: number;
    custo: number;
    custo_por_cabeca: number;
  }>;
}

interface ItemCobertura {
  item: string;
  elegiveis: number;
  em_dia: number;
  cobertura_pct: number | null;
}

const moeda = (v: number | null | undefined) =>
  v == null ? '—' : v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/**
 * SAN-16: planejado x realizado (atrasados, próximos 7 dias) e custo por cabeça no mês, direto do servidor
 * (função sanidade_painel). Some em silêncio se a função ainda não existir no banco.
 */
export const SanidadePainelResumo: React.FC<{
  fazendaId?: string | null;
  especieId?: string | null;
}> = ({ fazendaId, especieId }) => {
  const { activeTenantId } = useTenantFarm();
  const { data } = useQuery({
    queryKey: [
      'sanidade_painel',
      activeTenantId,
      fazendaId ?? null,
      ...(especieId ? [especieId] : []),
    ],
    enabled: !!activeTenantId,
    staleTime: 60_000,
    queryFn: async () => {
      const { data: res, error } = await (
        supabase.rpc as unknown as (
          n: string,
          a: Record<string, unknown>
        ) => PromiseLike<{ data: unknown; error: unknown }>
      )('sanidade_painel', { p_fazenda_id: fazendaId ?? null, ...filtroDeEspecie(especieId) });
      return error ? null : ((res ?? null) as PainelSanidade | null);
    },
  });
  const { data: cobertura } = useQuery({
    queryKey: [
      'sanidade_cobertura_item',
      activeTenantId,
      fazendaId ?? null,
      ...(especieId ? [especieId] : []),
    ],
    enabled: !!activeTenantId,
    staleTime: 60_000,
    queryFn: async () => {
      const { data: res, error } = await (
        supabase.rpc as unknown as (
          n: string,
          a: Record<string, unknown>
        ) => PromiseLike<{ data: unknown; error: unknown }>
      )('sanidade_cobertura_por_item', {
        p_fazenda_id: fazendaId ?? null,
        ...filtroDeEspecie(especieId),
      });
      return error ? null : ((res ?? null) as ItemCobertura[] | null);
    },
  });
  if (!data) {
    return null;
  }
  const comAnimais = (cobertura ?? []).filter((i) => i.elegiveis > 0 && i.cobertura_pct != null);
  const pior = comAnimais.reduce<ItemCobertura | null>(
    (m, i) => (m == null || (i.cobertura_pct ?? 100) < (m.cobertura_pct ?? 100) ? i : m),
    null
  );
  const itens = [
    { rotulo: 'Atrasados', valor: String(data.atrasados ?? 0) },
    { rotulo: 'Próximos 7 dias', valor: String(data.proximos_7d ?? 0) },
    { rotulo: 'Custo no mês', valor: moeda(data.custo_periodo) },
    { rotulo: 'Custo por cabeça do rebanho (mês)', valor: moeda(data.custo_por_cabeca) },
    { rotulo: 'Animais tratados (mês)', valor: String(data.animais_tratados ?? 0) },
  ];
  if (pior) {
    itens.push({
      rotulo: `Pior cobertura do calendário: ${pior.item}`,
      valor: `${pior.cobertura_pct}% (${pior.em_dia}/${pior.elegiveis})`,
    });
  }
  return (
    <div data-testid="sanidade-painel-resumo">
      <NumerosDeApoio titulo="Outros números" itens={itens} />
    </div>
  );
};
