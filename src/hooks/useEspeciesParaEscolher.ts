import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import type { EspecieParaEscolher } from '../utils/especiesDaFazenda';

/** O banco ainda não recebeu a migration da etapa 3: não há pergunta, e isso não é falha. */
const FUNCAO_NAO_EXISTE = 'PGRST202';
const NENHUMA: EspecieParaEscolher[] = [];

/** Criações que esta conta pode marcar. `conta` vazia é o primeiro acesso, antes de a empresa existir. */
export const useEspeciesParaEscolher = (conta: string | null, ativo = true) => {
  const { data } = useQuery({
    queryKey: ['especies_para_escolher', conta],
    enabled: ativo,
    staleTime: 5 * 60_000,
    queryFn: async () => {
      const { data: opcoes, error } = await supabase.rpc('especies_para_escolher');
      if (error && error.code !== FUNCAO_NAO_EXISTE) {
        throw error;
      }
      return (opcoes ?? NENHUMA) as EspecieParaEscolher[];
    },
  });
  return data ?? NENHUMA;
};
