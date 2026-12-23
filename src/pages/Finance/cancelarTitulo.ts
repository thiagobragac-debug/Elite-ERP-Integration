import toast from 'react-hot-toast';
import { supabase } from '../../lib/supabase';
import { perguntar } from '../../lib/dialogos';

/** Cancela um título em aberto, guardando o motivo. Devolve true quando cancelou. */
export async function cancelarTitulo(tipo: 'PAGAR' | 'RECEBER', id: string): Promise<boolean> {
  const motivo = await perguntar(
    'Cancelar o título: ele continua na lista como cancelado e sai dos totais. Qual o motivo? (mínimo 10 letras)'
  );
  if (motivo === null) {
    return false;
  }
  const { error } = await (supabase as any).rpc('financeiro_cancelar_titulo', {
    p_tipo: tipo,
    p_id: id,
    p_motivo: motivo,
  });
  if (error) {
    toast.error(error.message);
    return false;
  }
  toast.success('Título cancelado.');
  return true;
}
