import { concordar } from '../lib/concordar';
import React, { createContext, useCallback, useContext, useEffect, useRef, useState } from 'react';
import toast from 'react-hot-toast';
import { useQueryClient } from '@tanstack/react-query';
import {
  discardJob,
  getJobStore,
  onJobsChanged,
  processQueue,
  reopenJob,
  type OfflineJob,
} from '../lib/offlineJobs';
import { jobHandlers, usuarioAtualId } from '../lib/offlineJobHandlers';

interface OfflineJobsContextType {
  /** Trabalhos guardados neste aparelho para o usuário logado (mais antigos primeiro). */
  jobs: OfflineJob[];
  /** Aguardando conexão/envio. */
  pendingCount: number;
  /** Recusados pelo servidor: precisam de decisão do usuário. */
  rejectedCount: number;
  syncing: boolean;
  syncNow: () => Promise<void>;
  discard: (id: string) => Promise<void>;
  reopen: (id: string) => Promise<void>;
}

const OfflineJobsContext = createContext<OfflineJobsContextType>({
  jobs: [],
  pendingCount: 0,
  rejectedCount: 0,
  syncing: false,
  syncNow: async () => {},
  discard: async () => {},
  reopen: async () => {},
});

export const useOfflineJobs = () => useContext(OfflineJobsContext);

/** Reenvio periódico enquanto houver pendência (navigator.onLine não é confiável em curral). */
const INTERVALO_REENVIO_MS = 30_000;

export const OfflineJobsProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const queryClient = useQueryClient();
  const [jobs, setJobs] = useState<OfflineJob[]>([]);
  const [syncing, setSyncing] = useState(false);
  const jobsRef = useRef<OfflineJob[]>([]);

  const refresh = useCallback(async () => {
    try {
      const uid = await usuarioAtualId();
      const todos = await getJobStore().list();
      const meus = todos
        .filter((j) => !!uid && j.userId === uid)
        .sort((a, b) => a.createdAt.localeCompare(b.createdAt));
      jobsRef.current = meus;
      setJobs((prev) => (JSON.stringify(prev) === JSON.stringify(meus) ? prev : meus));
    } catch (e) {
      console.error('[offline-jobs] falha ao ler a fila', e);
    }
  }, []);

  const sync = useCallback(
    async (manual: boolean) => {
      const uid = await usuarioAtualId();
      if (!uid) {
        return;
      }
      setSyncing(true);
      try {
        const r = await processQueue(uid, { handlers: jobHandlers });
        if (r.done > 0) {
          toast.success(
            concordar(`${r.done} lançamento(s) guardado(s) no aparelho foram enviado(s).`)
          );
          // Sem isto o histórico de tratos seguia sem o trato enviado (cache de 10 min) e dava a
          // impressão de que ele se perdeu.
          ['report', 'tratosHistory', 'cochoDia', 'campoHoje', 'insumosList', 'haras'].forEach(
            (k) => queryClient.invalidateQueries({ queryKey: [k] })
          );
        }
        if (r.rejected > 0) {
          toast.error(
            concordar(
              `${r.rejected} lançamento(s) foram recusado(s) pelo sistema. Abra "Pendências de envio" para ver o motivo.`
            ),
            { duration: 8000 }
          );
        }
        if (manual && r.done === 0 && r.rejected === 0 && r.stillPending > 0) {
          toast.error('Ainda sem sinal. Os lançamentos continuam guardados neste aparelho.');
        }
      } finally {
        setSyncing(false);
      }
    },
    [queryClient]
  );

  useEffect(() => {
    // adiado: evita setState síncrono no efeito
    queueMicrotask(() => {
      refresh().then(() => sync(false));
    });
    const off = onJobsChanged(() => {
      refresh();
    });
    const aoVoltarRede = () => {
      sync(false);
    };
    const aoVoltarAba = () => {
      if (
        document.visibilityState === 'visible' &&
        jobsRef.current.some((j) => j.state === 'pending')
      ) {
        sync(false);
      }
    };
    window.addEventListener('online', aoVoltarRede);
    document.addEventListener('visibilitychange', aoVoltarAba);
    const timer = window.setInterval(() => {
      if (jobsRef.current.some((j) => j.state === 'pending')) {
        sync(false);
      }
    }, INTERVALO_REENVIO_MS);
    return () => {
      off();
      window.removeEventListener('online', aoVoltarRede);
      document.removeEventListener('visibilitychange', aoVoltarAba);
      window.clearInterval(timer);
    };
  }, [refresh, sync]);

  const syncNow = useCallback(() => sync(true), [sync]);
  const discard = useCallback(async (id: string) => {
    await discardJob(id);
  }, []);
  const reopen = useCallback(
    async (id: string) => {
      await reopenJob(id);
      await sync(true);
    },
    [sync]
  );

  const pendingCount = jobs.filter((j) => j.state === 'pending').length;
  const rejectedCount = jobs.filter((j) => j.state === 'rejected').length;

  return (
    <OfflineJobsContext.Provider
      value={{ jobs, pendingCount, rejectedCount, syncing, syncNow, discard, reopen }}
    >
      {children}
    </OfflineJobsContext.Provider>
  );
};
