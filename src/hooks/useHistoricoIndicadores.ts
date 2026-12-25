import { useCallback } from 'react';
import { useQueries } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { useFarmFilter } from './useFarmFilter';
import { filtroDeEspecie } from '../constants/especies';
import { CARTOES_DA_TELA, type CartaoDaTela } from '../constants/cartoesDaTela';
import { montarHistorico, ultimosMeses, type PontoDoHistorico } from '../utils/historicoMensal';

type SerieDoBanco = { mes: string; valor: number }[];
type HistoricoDaArea = Record<string, SerieDoBanco>;

/** 'área.indicador' → pontos das barras. */
export type HistoricoDosIndicadores = Record<string, PontoDoHistorico[]>;

const areaDe = (chave: string) => chave.split('.')[0];

const lerArea = async (
  area: string,
  fazendaId: string | null,
  especieId?: string | null
): Promise<HistoricoDaArea> => {
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  const rpc = supabase.rpc.bind(supabase) as any;
  const { data, error } =
    area === 'admin'
      ? await rpc('indicadores_historico_admin')
      : await rpc('indicadores_historico', {
          p_area: area,
          p_fazenda_id: fazendaId,
          ...filtroDeEspecie(especieId),
        });
  if (error) {
    throw error;
  }
  return (data as HistoricoDaArea) ?? {};
};

export const pontosDaSerie = (serie: SerieDoBanco | undefined): PontoDoHistorico[] => {
  if (!serie?.length) {
    return [];
  }
  const porMes = new Map(serie.map((p) => [p.mes, Number(p.valor)]));
  return montarHistorico(ultimosMeses(), (m) => porMes.get(m.chave));
};

/**
 * Põe em cada cartão o histórico do próprio número, pelo rótulo. O cartão que já trouxe as suas barras,
 * que não tem histórico cadastrado ou que está sem dados fica como veio.
 */
export const comHistorico = <T extends object>(
  stats: T[],
  cartoes: CartaoDaTela[],
  historico: HistoricoDosIndicadores
): T[] =>
  stats.map((s) => {
    const cartao = s as {
      label?: string;
      sparkline?: unknown[];
      isEmpty?: boolean;
      semHistorico?: boolean;
    };
    const chave = cartoes.find((c) => c.label === cartao.label)?.historico;
    const pontos = chave ? historico[chave] : undefined;
    return !pontos?.length || cartao.isEmpty || cartao.semHistorico || cartao.sparkline?.length
      ? s
      : { ...s, sparkline: pontos, periodLabel: 'Mês a mês' };
  });

/**
 * Histórico dos indicadores de uma tela. Consulta à parte: os números aparecem na hora e as barras
 * chegam em seguida. Se ela falhar, o cartão continua com o número e o lugar das barras apagado.
 */
export const useHistoricoIndicadores = (cartoes: CartaoDaTela[], ligado = true) => {
  const { activeTenantId, activeFarmId, especieId } = useFarmFilter();
  const areas = [...new Set(cartoes.flatMap((c) => (c.historico ? [areaDe(c.historico)] : [])))];

  const nomes = areas.join();

  return useQueries({
    queries: areas.map((area) => ({
      queryKey: [
        'report',
        'barras',
        area,
        activeTenantId,
        activeFarmId,
        ...(especieId ? [especieId] : []),
      ],
      queryFn: () => lerArea(area, activeFarmId || null, especieId),
      enabled: ligado && !!activeTenantId,
      staleTime: 5 * 60 * 1000,
      retry: false,
      // só enfeita o cartão: se falhar, a tela continua inteira e o aviso geral não aparece
      meta: { semAviso: true },
    })),
    combine: useCallback(
      (respostas: { data?: HistoricoDaArea }[]) =>
        Object.fromEntries(
          respostas.flatMap((r, i) =>
            Object.entries(r.data ?? {}).map(([nome, serie]) => [
              `${nomes.split(',')[i]}.${nome}`,
              pontosDaSerie(serie),
            ])
          )
        ) as HistoricoDosIndicadores,
      [nomes]
    ),
  });
};

const SEM_CARTOES: CartaoDaTela[] = [];

export const cartoesDoRelatorio = (relatorio: string | null): CartaoDaTela[] =>
  (relatorio && CARTOES_DA_TELA[relatorio]) || SEM_CARTOES;
