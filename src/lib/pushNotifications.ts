/**
 * Notificações push (Web Push / VAPID) do navegador — usadas nos alertas de preço do Mercado.
 * A chave pública vem de VITE_VAPID_PUBLIC_KEY; a privada fica só no servidor (função market-push-alerta).
 */
import { supabase } from './supabase';

const VAPID_PUBLIC_KEY = (import.meta.env.VITE_VAPID_PUBLIC_KEY as string | undefined) ?? '';

export type PushEstado = 'indisponivel' | 'bloqueado' | 'desativado' | 'ativo';

export function pushSuportado(): boolean {
  return (
    typeof window !== 'undefined' &&
    'serviceWorker' in navigator &&
    'PushManager' in window &&
    'Notification' in window &&
    VAPID_PUBLIC_KEY.length > 0
  );
}

function chaveParaUint8(base64Url: string): Uint8Array<ArrayBuffer> {
  const pad = '='.repeat((4 - (base64Url.length % 4)) % 4);
  const bin = atob((base64Url + pad).replace(/-/g, '+').replace(/_/g, '/'));
  const saida = new Uint8Array(new ArrayBuffer(bin.length));
  for (let i = 0; i < bin.length; i++) {
    saida[i] = bin.charCodeAt(i);
  }
  return saida;
}

async function registro(): Promise<ServiceWorkerRegistration | null> {
  if (!('serviceWorker' in navigator)) {
    return null;
  }
  // No desenvolvimento não há service worker (só no build): não espera para sempre.
  const existente = await navigator.serviceWorker.getRegistration();
  return existente ?? null;
}

export async function estadoPush(): Promise<PushEstado> {
  if (!pushSuportado()) {
    return 'indisponivel';
  }
  if (Notification.permission === 'denied') {
    return 'bloqueado';
  }
  const reg = await registro();
  if (!reg) {
    return 'indisponivel';
  }
  const sub = await reg.pushManager.getSubscription();
  return sub && Notification.permission === 'granted' ? 'ativo' : 'desativado';
}

export async function ativarPush(tenantId: string): Promise<void> {
  const reg = await registro();
  if (!pushSuportado() || !reg) {
    throw new Error(
      'Este navegador não suporta notificações push (ou o app ainda não foi instalado/atualizado).'
    );
  }
  const permissao = await Notification.requestPermission();
  if (permissao !== 'granted') {
    throw new Error('Permissão de notificação negada no navegador.');
  }

  const sub =
    (await reg.pushManager.getSubscription()) ??
    (await reg.pushManager.subscribe({
      userVisibleOnly: true,
      applicationServerKey: chaveParaUint8(VAPID_PUBLIC_KEY),
    }));

  const json = sub.toJSON();
  if (!json.endpoint || !json.keys?.p256dh || !json.keys?.auth) {
    throw new Error('Inscrição de push incompleta.');
  }

  const { error } = await supabase.from('push_subscriptions').upsert(
    {
      tenant_id: tenantId,
      endpoint: json.endpoint,
      p256dh: json.keys.p256dh,
      auth: json.keys.auth,
      user_agent: navigator.userAgent.slice(0, 200),
    },
    { onConflict: 'endpoint' }
  );
  if (error) {
    throw error;
  }
}

export async function desativarPush(): Promise<void> {
  const reg = await registro();
  const sub = await reg?.pushManager.getSubscription();
  if (!sub) {
    return;
  }
  await supabase.from('push_subscriptions').delete().eq('endpoint', sub.endpoint);
  await sub.unsubscribe();
}
