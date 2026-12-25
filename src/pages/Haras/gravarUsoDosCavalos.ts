import { supabase } from '../../lib/supabase';
import type { UsoDoCavalo } from '../../utils/haras';

/** Grava Lida ou Criação de vários cavalos de uma vez. Ou grava todos, ou nenhum. */
export const separarCavalos = async (
  itens: { id: string; uso: UsoDoCavalo }[]
): Promise<number> => {
  const { data, error } = await supabase.rpc('haras_separar', { p_itens: itens });
  if (error) {
    throw new Error(error.message);
  }
  return Number((data as { gravados?: number } | null)?.gravados ?? itens.length);
};
