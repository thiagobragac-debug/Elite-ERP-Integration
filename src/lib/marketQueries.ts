import { supabase } from './supabase';
import { indicadorPorId } from './marketIndicators';
import { lerTudo } from '../utils/supabasePaging';

/** Série dos preços que o cliente digita (indicadores MANUAL); com mais de um por dia (fazendas), vale o primeiro. */
const fetchPrecosManuais = async (
  produto: string,
  startDate: string | undefined,
  endDate: string | undefined,
  ascending: boolean
) => {
  let q = supabase
    .from('mercado_precos_manuais' as never)
    .select('date, value')
    .eq('produto', produto)
    .order('date', { ascending })
    .order('id');
  if (startDate) {
    q = q.gte('date', startDate);
  }
  if (endDate) {
    q = q.lte('date', endDate);
  }
  const { data, error } = await lerTudo<any>(q);
  if (error) {
    throw error;
  }
  const porDia = new Map<string, { date: string; value: number }>();
  for (const r of (data ?? []) as unknown as { date: string; value: number }[]) {
    if (!porDia.has(r.date)) {
      porDia.set(r.date, { date: r.date, value: Number(r.value) });
    }
  }
  return [...porDia.values()];
};

/**
 * Fetches market quotes using pagination to bypass the 1000 max-rows limit.
 * Guarantees all data within the range is returned.
 *
 * @param indicator Indicator name (e.g., 'boi_gordo_cepea')
 * @param startDate Optional start date (YYYY-MM-DD)
 * @param endDate Optional end date (YYYY-MM-DD)
 * @param ascending Sort direction (default: true)
 * @param origem 'principal' = a série que vale nas telas (CEPEA; ou a do cliente, com a coleta desligada);
 *               'cliente' = só os preços lançados pelo próprio cliente
 * @returns Array of market quotes
 */
export const fetchHistoricalQuotes = async (
  indicator: string,
  startDate?: string,
  endDate?: string,
  ascending = true,
  origem: 'principal' | 'cliente' = 'principal'
) => {
  if (indicadorPorId(indicator)?.origem === 'MANUAL') {
    return fetchPrecosManuais(indicator, startDate, endDate, ascending);
  }
  let allData: any[] = [];
  let hasMore = true;
  let start = 0;
  const step = 1000;

  while (hasMore) {
    let query = supabase
      .from('vw_mercado_cotacoes')
      .select('date, value')
      .eq('indicator', indicator)
      .match(origem === 'cliente' ? { origem: 'CLIENTE' } : { principal: true })
      .order('date', { ascending })
      .range(start, start + step - 1);

    if (startDate) {
      query = query.gte('date', startDate);
    }
    if (endDate) {
      query = query.lte('date', endDate);
    }

    const { data, error } = await query;

    if (error) {
      throw error;
    }

    if (data && data.length > 0) {
      allData = [...allData, ...data];
      start += step;
      if (data.length < step) {
        hasMore = false;
      }
    } else {
      hasMore = false;
    }
  }

  return allData;
};
