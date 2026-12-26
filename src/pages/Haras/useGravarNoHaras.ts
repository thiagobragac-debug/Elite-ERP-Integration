import { useState } from 'react';
import toast from 'react-hot-toast';
import { useConfirm } from '../../contexts/ConfirmContext';
import { novaChave } from '../../lib/offlineJobHandlers';
import { supabase } from '../../lib/supabase';
import { avisoParaConfirmar } from '../../utils/haras';
import { erroDoHaras } from './erroDoHaras';
import { useRelerReproducao } from './useReproducaoDoHaras';

/**
 * Grava pelos painéis do Haras. Quando o servidor devolve um aviso (dia fora do esperado, égua nova demais),
 * mostra o texto e reenvia só se a pessoa confirmar. A chave é a mesma: gravar duas vezes não duplica.
 */
export const useGravarNoHaras = () => {
  const { confirm } = useConfirm();
  const reler = useRelerReproducao();
  const [salvando, setSalvando] = useState(false);
  const [chave] = useState(novaChave);

  const gravar = async <R>(funcao: string, dados: Record<string, unknown>): Promise<R | null> => {
    const enviar = async (confirmado: boolean) =>
      supabase.rpc(funcao, { p_chave: chave, p_dados: { ...dados, confirmado } });
    setSalvando(true);
    try {
      let { data, error } = await enviar(false);
      const aviso = error && avisoParaConfirmar(error.message);
      if (aviso) {
        const ok = await confirm({
          title: 'Confira antes de gravar',
          description: aviso,
          confirmText: 'Gravar mesmo assim',
          cancelText: 'Voltar',
        });
        if (!ok) {
          return null;
        }
        ({ data, error } = await enviar(true));
      }
      if (error) {
        toast.error(erroDoHaras(error), { duration: 9000 });
        return null;
      }
      reler();
      return (data ?? {}) as R;
    } finally {
      setSalvando(false);
    }
  };
  return { gravar, salvando };
};
