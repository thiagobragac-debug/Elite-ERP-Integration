import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import {
  catalogoIndicadores,
  definirCatalogoIndicadores,
  type MarketIndicator,
} from '../lib/marketIndicators';

/** Catálogo de indicadores (tabela `market_indicadores`); alimenta também o registro usado por `indicadorPorId`. */
export function useMarketIndicadores(): MarketIndicator[] {
  const { data } = useQuery({
    queryKey: ['market_indicadores'],
    staleTime: 10 * 60_000,
    queryFn: async () => {
      const { data: rows, error } = await supabase
        .from('market_indicadores' as never)
        .select('id, nome, rotulo, unidade, fonte, ativo, origem, ordem')
        .order('ordem');
      if (error) {
        throw error;
      }
      const lista = (rows ?? []) as unknown as MarketIndicator[];
      definirCatalogoIndicadores(lista);
      return lista;
    },
  });
  return data ?? catalogoIndicadores();
}
