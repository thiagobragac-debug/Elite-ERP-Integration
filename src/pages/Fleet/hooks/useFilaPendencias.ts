import { useCallback, useEffect, useRef, useState } from 'react';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { confirmar } from '../../../lib/dialogos';
import {
  EVENTO_FILA,
  MSG_SESSAO_EXPIRADA,
  classificarErro,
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
  /** onde a pessoa acha os recusados (padrão: a própria tela) */
  onde?: string;
}

/** Com sinal fraco a resposta pode nunca vir. Desistir de esperar é seguro: o id impede a repetição. */
const LIMITE_ENVIO_MS = 15_000;

/** Recusa que quem está no campo não resolve corrigindo o lançamento: depende do escritório. */
const DEPENDE_DE_OUTRO = /saldo|estoque|per[íi]odo|fechad|bloquead/i;

/** aguardando = recusado pelo servidor e deixado nas pendências para reenviar depois */
export type ResultadoSalvar = 'enviado' | 'guardado' | 'aguardando';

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
  onde,
}: Opcoes<T>) {
  const [itens, setItens] = useState<ItemFilaOffline<T>[]>(() =>
    tenantId ? fila.ler(tenantId) : []
  );
  const enviarRef = useRef(enviar);
  const entregarRef = useRef(aoEntregar);
  useEffect(() => {
    enviarRef.current = enviar;
    entregarRef.current = aoEntregar;
  });

  const recarregar = useCallback(() => {
    setItens(tenantId ? fila.ler(tenantId) : []);
  }, [fila, tenantId]);

  const enviarUmRegistro = useCallback(async (registro: T) => {
    if (navigator.onLine === false) {
      throw new TypeError('Failed to fetch');
    }
    const envio = async () => {
      // sem sessão a chamada iria como visitante e morreria no controle de acesso: fica pendente
      const { data } = await supabase.auth.getSession();
      if (!data.session) {
        throw Object.assign(new Error(MSG_SESSAO_EXPIRADA), { code: 'SESSAO_EXPIRADA' });
      }
      await enviarRef.current(registro);
    };
    let timer = 0;
    try {
      await Promise.race([
        envio(),
        new Promise((_, recusar) => {
          timer = window.setTimeout(
            () => recusar(new TypeError('network timed out')),
            LIMITE_ENVIO_MS
          );
        }),
      ]);
    } finally {
      window.clearTimeout(timer);
    }
  }, []);

  const enviarItens = useCallback(
    async (somenteIds?: string[], silencioso = false) => {
      if (!tenantId || fila.ler(tenantId).length === 0) {
        return;
      }
      const r = await processarFila<T>({ fila, tenantId, somenteIds, enviar: enviarUmRegistro });
      recarregar();
      if (r.enviados > 0) {
        entregarRef.current();
        toast.success(`${r.enviados} ${rotulo} guardado(s) no aparelho foram enviados.`);
      }
      if (r.recusados > 0) {
        toast.error(
          `${r.recusados} ${rotulo} foram recusados pelo sistema e continuam guardados: veja o motivo em "Pendências do aparelho"${onde ? `, em ${onde}` : ''}.`
        );
      }
      const falha = r.ultimaFalha;
      if (falha && !silencioso && falha.tipo !== 'REDE' && falha.tipo !== 'RECUSADO') {
        toast.error(`${falha.mensagem} Os registros continuam guardados neste aparelho.`);
      }
    },
    [fila, tenantId, recarregar, rotulo, onde, enviarUmRegistro]
  );

  /**
   * Caminho único para salvar no campo: guarda no aparelho ANTES de enviar, e só tira de lá quando o
   * servidor confirma. O sinal pode cair, ou o app fechar, no meio do envio sem perder nem duplicar.
   * Recusa do servidor é lançada para a tela mostrar: lançamento novo volta para o formulário aberto;
   * o que já estava nas pendências continua lá com o motivo.
   */
  const salvar = useCallback(
    async (registro: T): Promise<ResultadoSalvar> => {
      if (!tenantId) {
        throw new Error('Não foi possível identificar a conta. Entre de novo.');
      }
      const jaGuardado = fila.ler(tenantId).some((i) => i.id === registro.id);
      try {
        fila.enfileirar(tenantId, registro);
      } catch (semEspaco) {
        // aparelho sem espaço: ainda dá para enviar direto; só sem sinal é que não há onde deixar
        try {
          await enviarUmRegistro(registro);
          return 'enviado';
        } catch (err) {
          const c = classificarErro(err);
          if (c.tipo === 'ENTREGUE') {
            return 'enviado';
          }
          throw c.tipo === 'RECUSADO' || c.tipo === 'DO_ITEM' ? err : semEspaco;
        }
      }
      const r = await processarFila<T>({
        fila,
        tenantId,
        somenteIds: [registro.id],
        enviar: enviarUmRegistro,
      });
      const falha = r.ultimaFalha;
      if (falha && (falha.tipo === 'RECUSADO' || falha.tipo === 'DO_ITEM')) {
        if (!jaGuardado) {
          const deixar =
            DEPENDE_DE_OUTRO.test(falha.mensagem) &&
            (await confirmar(
              `${falha.mensagem} Se o lançamento está certo, ele pode ficar guardado neste aparelho para reenviar depois que o escritório resolver.`,
              { confirmText: 'Guardar no aparelho', cancelText: 'Voltar e corrigir' }
            ));
          if (deixar) {
            fila.atualizar(tenantId, registro.id, { situacao: 'RECUSADO' });
            recarregar();
            toast('Guardado em "Pendências do aparelho". Reenvie quando estiver resolvido.', {
              duration: 7000,
            });
            return 'aguardando';
          }
          fila.remover(tenantId, registro.id);
        }
        recarregar();
        throw Object.assign(new Error(falha.mensagem), { regra: falha.regra ?? null });
      }
      recarregar();
      return falha ? 'guardado' : 'enviado';
    },
    [fila, tenantId, recarregar, enviarUmRegistro]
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
    window.addEventListener(EVENTO_FILA, recarregar);
    return () => {
      window.clearTimeout(t);
      window.removeEventListener(EVENTO_FILA, recarregar);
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
    /** o mesmo, sem avisar quando o servidor continua fora */
    tentarDeNovo: () => enviarItens(undefined, true),
    /** reenvia um item específico, inclusive recusado (depois de corrigir) */
    reenviarUm: (id: string) => enviarItens([id]),
    salvar,
    descartar,
    recarregar,
  };
}
