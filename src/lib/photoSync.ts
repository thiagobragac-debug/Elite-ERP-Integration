/**
 * Photo Background Sync Utilities
 *
 * This module provides utilities for queueing photos for background sync
 * and communicating with the service worker.
 */

import { supabase } from './supabase';

interface QueuedPhotoData {
  id: string;
  blob: string; // Base64 data URL
  bucket: string;
  path: string;
  entityType: string;
  entityId: string;
  timestamp: number;
  /** Quem tirou a foto: só a sessão dessa pessoa envia. */
  userId?: string;
}

let envioEmAndamento: Promise<void> | null = null;

/**
 * Envia a fila de fotos com a sessão do usuário logado (nunca com a chave anônima).
 * Sem sessão nada é enviado e a fila é mantida.
 */
export function enviarFotosPendentes(): Promise<void> {
  envioEmAndamento ??= enviarFila().finally(() => {
    envioEmAndamento = null;
  });
  return envioEmAndamento;
}

async function enviarFila(): Promise<void> {
  if (typeof caches === 'undefined' || !navigator.onLine) {
    return;
  }
  const { data } = await supabase.auth.getSession();
  const userId = data.session?.user.id;
  if (!userId) {
    return;
  }
  const cache = await caches.open('pending-photos');
  let successCount = 0;
  let failedCount = 0;

  for (const request of await cache.keys()) {
    try {
      const resposta = await cache.match(request);
      if (!resposta) {
        continue;
      }
      const foto = (await resposta.json()) as QueuedPhotoData;
      if (foto.userId && foto.userId !== userId) {
        continue; // foto de outra pessoa no mesmo aparelho: espera ela entrar
      }
      const arquivo = dataUrlToBlob(foto.blob);
      const { error } = await supabase.storage
        .from(foto.bucket)
        .upload(foto.path, arquivo, { contentType: arquivo.type, upsert: false });
      // "já existe" = um envio anterior chegou ao servidor
      if (error && !/already exists|duplicate/i.test(error.message)) {
        throw error;
      }
      await cache.delete(request);
      successCount++;
    } catch (error) {
      failedCount++;
      console.error('[PhotoSync] Failed to upload queued photo:', error);
    }
  }

  if ((successCount > 0 || failedCount > 0) && 'serviceWorker' in navigator) {
    // mesmo canal que a tela já escuta para avisar o resultado
    navigator.serviceWorker.dispatchEvent(
      new MessageEvent('message', {
        data: { type: 'PHOTO_SYNC_COMPLETE', successCount, failedCount },
      })
    );
  }
}

/** Liga o envio: pedido do service worker, volta da rede e abertura do app. */
export function iniciarEnvioDeFotos(): () => void {
  const enviar = () => void enviarFotosPendentes().catch((e) => console.error(e));
  const parar = listenToServiceWorkerMessages((m) => {
    if (m.type === 'PHOTO_SYNC_REQUEST') {
      enviar();
    }
  });
  window.addEventListener('online', enviar);
  enviar();
  return () => {
    parar();
    window.removeEventListener('online', enviar);
  };
}

// Helper Functions

/** data URL -> Blob sem fetch (a CSP pode barrar `data:`). */
function dataUrlToBlob(dataUrl: string): Blob {
  const [cabecalho, base64] = dataUrl.split(',');
  const bytes = Uint8Array.from(atob(base64), (c) => c.charCodeAt(0));
  return new Blob([bytes], { type: /data:([^;]*)/.exec(cabecalho)?.[1] ?? '' });
}

/**
 * Listen for service worker messages
 *
 * This function sets up a listener for messages from the service worker,
 * such as photo sync completion notifications.
 *
 * @param callback - Function to call when a message is received
 */
export function listenToServiceWorkerMessages(callback: (message: any) => void): () => void {
  const handler = (event: MessageEvent) => {
    if (event.data && event.data.type) {
      callback(event.data);
    }
  };

  const hasSW = typeof navigator !== 'undefined' && 'serviceWorker' in navigator;

  if (hasSW) {
    navigator.serviceWorker.addEventListener('message', handler);
  }

  // Return cleanup function
  return () => {
    if (hasSW) {
      navigator.serviceWorker.removeEventListener('message', handler);
    }
  };
}
