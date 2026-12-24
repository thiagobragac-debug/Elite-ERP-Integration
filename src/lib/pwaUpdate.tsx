/**
 * Atualização do PWA SEM recarregar a página sozinha.
 *
 * Antes (registerType 'autoUpdate' + skipWaiting): ao sair uma versão nova, o service worker
 * assumia na hora e a página recarregava no meio do trabalho do usuário (formulário perdido).
 * Agora o service worker novo fica em espera e o usuário escolhe quando atualizar.
 */
import toast from 'react-hot-toast';

const TOAST_ID = 'pwa-update';

let registro: Promise<void> | null = null;

/** Pode ser chamada mais de uma vez (na abertura e no login): só registra uma. */
export function initPwaUpdate(): Promise<void> {
  registro ??= registrar();
  return registro;
}

async function registrar(): Promise<void> {
  // O service worker só existe no build de produção (devOptions.enabled = false).
  if (!import.meta.env.PROD || typeof window === 'undefined' || !('serviceWorker' in navigator)) {
    return;
  }

  try {
    const { registerSW } = await import('virtual:pwa-register');

    const updateSW = registerSW({
      immediate: true,
      onNeedRefresh() {
        toast(
          (t) => {
            const botao = {
              marginLeft: 12,
              padding: '4px 10px',
              borderRadius: 6,
              border: 'none',
              cursor: 'pointer',
              fontWeight: 700,
            } as const;
            return (
              <span style={{ display: 'flex', alignItems: 'center' }}>
                Nova versão disponível.
                <button
                  type="button"
                  style={{ ...botao, background: '#27a376', color: '#fff' }}
                  onClick={() => {
                    toast.dismiss(t.id);
                    // Recarrega assim que o service worker novo assumir (não dependemos só do reload do
                    // registerSW): sem isso a aba ficaria com o JS antigo e chunks da versão velha dariam 404.
                    navigator.serviceWorker.addEventListener(
                      'controllerchange',
                      () => window.location.reload(),
                      {
                        once: true,
                      }
                    );
                    void updateSW(false); // só pede ao service worker em espera para ativar
                  }}
                >
                  Atualizar
                </button>
                <button
                  type="button"
                  style={{ ...botao, background: 'transparent', color: 'inherit' }}
                  onClick={() => toast.dismiss(t.id)}
                >
                  Depois
                </button>
              </span>
            );
          },
          { id: TOAST_ID, duration: Infinity, icon: '🔄' }
        );
      },
    });
  } catch (error) {
    console.warn('[PWA] Falha ao registrar o service worker:', error);
  }
}
