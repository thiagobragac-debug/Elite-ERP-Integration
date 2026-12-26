import { useQuery } from '@tanstack/react-query';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { supabase } from '../../lib/supabase';
import type { PapelNoPlantel } from '../../utils/haras';

/** As chaves começam por 'animal': gravar qualquer coisa do animal já manda reler. */
export interface ResumoDoPlantel {
  total: number;
  criacao: number;
  registrados: number;
  com_pais: number;
  prenhes: number;
  eguas: number;
  papeis: Partial<Record<PapelNoPlantel, number>>;
}

export const useResumoDoPlantel = (ligado: boolean) => {
  const { activeTenantId, activeFarmId } = useFarmFilter();
  return useQuery({
    queryKey: ['animal', 'haras-resumo', activeTenantId, activeFarmId],
    enabled: ligado && !!activeTenantId,
    staleTime: 30_000,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('haras_plantel_resumo', {
        p_fazenda: activeFarmId || null,
      });
      if (error) {
        throw error;
      }
      return data as ResumoDoPlantel;
    },
  });
};

export interface PaiOuMae {
  animal_id: string;
  lado: 'P' | 'M';
  parente_id: string | null;
  nome: string | null;
  registro: string | null;
  raca: string | null;
  status: string | null;
}

type PaisDosCavalos = Map<string, { P?: PaiOuMae; M?: PaiOuMae }>;
/** Pergunta de 500 em 500: o banco devolve no máximo mil linhas, e são duas por animal. */
const POR_VEZ = 500;

export const buscarPaisDosCavalos = async (ids: string[]): Promise<PaisDosCavalos> => {
  const mapa: PaisDosCavalos = new Map();
  for (let i = 0; i < ids.length; i += POR_VEZ) {
    const { data, error } = await supabase.rpc('haras_pais', { p_ids: ids.slice(i, i + POR_VEZ) });
    if (error) {
      throw error;
    }
    for (const p of (data ?? []) as PaiOuMae[]) {
      mapa.set(p.animal_id, { ...mapa.get(p.animal_id), [p.lado]: p });
    }
  }
  return mapa;
};

/** Pai e mãe dos animais da página, cadastrados ou de fora, em uma consulta só. */
export const usePaisDosCavalos = (ids: string[]) =>
  useQuery({
    queryKey: ['animal', 'haras-pais', ids],
    enabled: ids.length > 0,
    staleTime: 30_000,
    queryFn: () => buscarPaisDosCavalos(ids),
  });
