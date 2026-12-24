import { useEffect } from 'react';
import toast from 'react-hot-toast';
import { concordar } from '../../lib/concordar';
import { iniciarEnvioDeFotos, listenToServiceWorkerMessages } from '../../lib/photoSync';

/** Sobe as fotos tiradas sem sinal e avisa o resultado. */
export const EnvioDeFotos: React.FC = () => {
  useEffect(() => iniciarEnvioDeFotos(), []);
  useEffect(
    () =>
      listenToServiceWorkerMessages((mensagem) => {
        if (mensagem.type !== 'PHOTO_SYNC_COMPLETE') {
          return;
        }
        const { successCount: foram, failedCount: faltaram } = mensagem;
        if (foram > 0) {
          toast.success(concordar(`${foram} foto(s) enviada(s).`));
        }
        if (faltaram > 0) {
          toast.error(
            concordar(`${faltaram} foto(s) ainda não foram enviada(s). Vamos tentar de novo.`)
          );
        }
      }),
    []
  );
  return null;
};
