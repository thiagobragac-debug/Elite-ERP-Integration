import type { EguaPrenhe } from '../utils/haras';
import { avisosDoHaras, type AvisoDoHaras } from '../utils/harasAvisos';
import type { RegistrosDoHaras } from '../utils/harasRegistros';
import { getTodayStr } from '../utils/date';
import { buscarAcompanhamento } from './harasControle';
import { supabase } from './supabase';

/** Avisos do sino. Cada parte respeita o que a pessoa pode ver; a que não carregar só deixa de avisar. */
export const buscarAvisosDoHaras = async (
  fazenda: string | null,
  ve: { registros: boolean; reproducao: boolean }
): Promise<AvisoDoHaras[]> => {
  const nada = Promise.resolve({ data: null });
  const [registros, acompanhamento, prenhezes] = await Promise.all([
    ve.registros ? supabase.rpc('haras_registros', { p_fazenda: fazenda }) : nada,
    ve.reproducao ? buscarAcompanhamento(fazenda) : nada,
    ve.reproducao ? supabase.rpc('haras_prenhezes', { p_fazenda: fazenda }) : nada,
  ]);
  return avisosDoHaras(
    {
      registros: registros.data as unknown as RegistrosDoHaras | null,
      eguas: acompanhamento.data?.[0]?.eguas ?? [],
      prenhezes: (prenhezes.data ?? []) as unknown as EguaPrenhe[],
    },
    getTodayStr()
  );
};
