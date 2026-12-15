import { useState, useEffect, useRef } from 'react';
import { supabase } from '../lib/supabase';
import { useTenantCore } from '../contexts/TenantContext';

// Estados de seleção (item aberto, lista pedida) não vão para a nuvem: reabrir o item de outra sessão confunde.
const CHAVE_SEM_NUVEM = /_(selectedProduct|requestedProducts)$/;

/**
 * A custom hook that works exactly like useState, but persists the state in sessionStorage
 * AND syncs automatically to the cloud (user_drafts) for Enterprise Auto-Save.
 *
 * Na nuvem a chave leva o tenant ativo e é única por (user_id, draft_key) — EST-27.
 *
 * @param key Unique key for sessionStorage/Cloud Draft
 * @param initialValue Default value if nothing is saved
 */
export function usePersistentState<T>(
  key: string,
  initialValue: T
): [T, (value: T | ((val: T) => T)) => void] {
  // Fora do provedor (telas isoladas/testes) o rascunho fica só na sessão.
  const activeTenantId = (() => {
    try {
      // useContext roda sempre (mesma ordem de hooks); só o erro do provedor ausente é engolido.
      // eslint-disable-next-line react-hooks/rules-of-hooks
      return useTenantCore().activeTenantId;
    } catch {
      return null;
    }
  })();
  const isComplex =
    typeof initialValue === 'object' &&
    !Array.isArray(initialValue) &&
    initialValue !== null &&
    !CHAVE_SEM_NUVEM.test(key) &&
    !!activeTenantId;
  // Quem alterna entre empresas não reabre o rascunho da outra.
  const chaveNuvem = `${activeTenantId}:${key}`;
  const isInitialMount = useRef(true);
  const skipNextCloudSave = useRef(false);

  const [state, setState] = useState<T>(() => {
    try {
      const item = sessionStorage.getItem(key);
      return item ? JSON.parse(item) : initialValue;
    } catch (error) {
      console.warn(`Error reading sessionStorage key "${key}":`, error);
      return initialValue;
    }
  });

  // Local Storage Sync
  useEffect(() => {
    try {
      if (state === undefined || state === null) {
        sessionStorage.removeItem(key);
      } else {
        sessionStorage.setItem(key, JSON.stringify(state));
      }
    } catch (error) {
      console.warn(`Error setting sessionStorage key "${key}":`, error);
    }
  }, [key, state]);

  // Cloud Draft - Hydration
  useEffect(() => {
    if (!isComplex) {
      return;
    }

    let isMounted = true;
    const fetchCloudDraft = async () => {
      try {
        const { data, error } = await supabase
          .from('user_drafts')
          .select('payload')
          .eq('draft_key', chaveNuvem)
          .maybeSingle();

        if (error && error.code !== 'PGRST116') {
          console.warn('Failed to fetch cloud draft:', error);
          return;
        }

        if (data && data.payload && isMounted) {
          // Evita regravar na nuvem o que acabou de ser baixado.
          skipNextCloudSave.current = true;
          setState(data.payload as T);
        }
      } catch (err) {
        console.error('Error hydrating draft:', err);
      }
    };

    fetchCloudDraft();

    return () => {
      isMounted = false;
    };
  }, [chaveNuvem, isComplex]);

  // Cloud Draft - Auto-Save
  useEffect(() => {
    if (state === undefined || state === null) {
      return;
    }
    if (!isComplex) {
      return;
    }

    if (isInitialMount.current) {
      isInitialMount.current = false;
      return;
    }

    if (skipNextCloudSave.current) {
      skipNextCloudSave.current = false;
      return;
    }

    const timeoutId = setTimeout(async () => {
      try {
        const { data: userData } = await supabase.auth.getUser();
        if (!userData?.user) {
          return;
        }

        const { error } = await supabase.from('user_drafts').upsert(
          {
            user_id: userData.user.id,
            draft_key: chaveNuvem,
            payload: state,
            updated_at: new Date().toISOString(),
          },
          { onConflict: 'user_id,draft_key' }
        );
        if (error) {
          console.warn('Falha ao salvar rascunho na nuvem:', error.message);
        }
      } catch (error) {
        console.warn('Falha ao salvar rascunho na nuvem:', error);
      }
    }, 3000);

    return () => clearTimeout(timeoutId);
  }, [chaveNuvem, state, isComplex]);

  return [state, setState];
}
