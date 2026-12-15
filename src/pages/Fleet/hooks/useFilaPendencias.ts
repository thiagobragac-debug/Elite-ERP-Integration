import { useCallback, useEffect, useRef, useState } from 'react';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import {
  MSG_SESSAO_EXPIRADA,
  processarFila,
  type FilaOffline,
  type ItemFilaOffline,
} from '../utils/filaOffline';

interface Opcoes<T extends { id: string }> {
  fila: FilaOffline<T>;
  tenantId: string | null | undefined;
  /** envia UM registro; lança o erro do servidor se falhar */
  enviar: (registro: T) => Promise<void>;
  /** chamada quando algo foi entregue (invalidar consultas) */
  aoEntregar: () => void;
  /** nome no plural para os avisos ("apontamentos", "checklists", "abastecimentos") */
  rotulo: string;
}

/**
 * Fila offline do aparelho com o comportamento do PCT-28 (FRO-09): reenvia ao abrir a tela, ao voltar
 * o sinal e ao entrar de novo; nunca descarta sozinha. Itens recusados por regra ficam guardados com o
 * motivo, à espera do usuário (reenviar ou descartar).
 */
export function useFilaPendencias<T extends { id: string }>({
  fila,
  tenantId,
  enviar,
  aoEntregar,
  rotulo,
}: Opcoes<T>) {
  const [itens, setItens] = useState<ItemFilaOffline<T>[]>(() =>
    tenantId ? fila.ler(tenantId) : []
  );
  const emEnvio = useRef({ ocupado: false });
  const enviarRef = useRef(enviar);
  const entregarRef = useRef(aoEntregar);
  useEffect(() => {
    enviarRef.current = enviar;
    entregarRef.current = aoEntregar;
  });

  const recarregar = useCallback(() => {
    setItens(tenantId ? fila.ler(tenantId) : []);
  }, [fila, tenantId]);

  const enviarItens = useCallback(
    async (somenteIds?: string[], silencioso = false) => {
      if (!tenantId || emEnvio.current.ocupado) {
        return;
      }
      emEnvio.current.ocupado = true;
      try {
        if (fila.ler(tenantId).length === 0) {
          return;
        }
        const r = await processarFila<T>({
          fila,
          tenantId,
          somenteIds,
          enviar: async (registro) => {
            // sem sessão a chamada iria como visitante e morreria no controle de acesso: fica pendente
            const { data } = await supabase.auth.getSession();
            if (!data.session) {
              throw Object.assign(new Error(MSG_SESSAO_EXPIRADA), { code: 'SESSAO_EXPIRADA' });
            }
            await enviarRef.current(registro);
          },
        });
        recarregar();
        if (r.enviados > 0) {
          entregarRef.current();
          toast.success(`${r.enviados} ${rotulo} guardado(s) no aparelho foram enviados.`);
        }
        if (r.recusados > 0) {
          toast.error(
            `${r.recusados} ${rotulo} foram recusados pelo sistema e continuam guardados: veja o motivo em "Pendências do aparelho".`
          );
        }
        if (r.parou && r.motivoParada && !silencioso && r.motivoParada.tipo !== 'REDE') {
          toast.error(
            `${r.motivoParada.mensagem} Os registros continuam guardados neste aparelho.`
          );
        }
      } finally {
        // eslint-disable-next-line require-atomic-updates -- trava simples de reentrada, liberada ao fim
        emEnvio.current.ocupado = false;
      }
    },
    [fila, tenantId, recarregar, rotulo]
  );

  // ao abrir a tela e quando o navegador volta a ficar online
  useEffect(() => {
    const t = window.setTimeout(() => {
      recarregar();
      if (navigator.onLine) {
        void enviarItens(undefined, true);
      }
    }, 0);
    const aoVoltar = () => void enviarItens();
    window.addEventListener('online', aoVoltar);
    return () => {
      window.clearTimeout(t);
      window.removeEventListener('online', aoVoltar);
    };
  }, [enviarItens, recarregar]);

  // depois de entrar de novo (sessão vencida) os guardados seguem sozinhos
  useEffect(() => {
    const { data } = supabase.auth.onAuthStateChange((evento) => {
      if (evento === 'SIGNED_IN' || evento === 'TOKEN_REFRESHED') {
        window.setTimeout(() => void enviarItens(undefined, true), 500);
      }
    });
    return () => data?.subscription?.unsubscribe();
  }, [enviarItens]);

  const guardar = useCallback(
    (registro: T) => {
      if (tenantId) {
        fila.enfileirar(tenantId, registro);
        recarregar();
      }
    },
    [fila, tenantId, recarregar]
  );

  const descartar = useCallback(
    (id: string) => {
      if (tenantId) {
        fila.remover(tenantId, id);
        recarregar();
      }
    },
    [fila, tenantId, recarregar]
  );

  return {
    itens,
    pendentes: itens.filter((i) => i.situacao !== 'RECUSADO').length,
    recusados: itens.filter((i) => i.situacao === 'RECUSADO').length,
    total: itens.length,
    /** reenvia tudo que está pendente (os recusados só com `reenviarUm`) */
    enviarTudo: () => enviarItens(),
    /** reenvia um item específico, inclusive recusado (depois de corrigir) */
    reenviarUm: (id: string) => enviarItens([id]),
    guardar,
    descartar,
    recarregar,
  };
}
