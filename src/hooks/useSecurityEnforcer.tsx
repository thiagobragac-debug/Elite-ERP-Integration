import { useCallback, useEffect, useRef, useState } from 'react';
import { useLocation } from 'react-router-dom';
import { supabase } from '../lib/supabase';
import { useAuth } from '../contexts/AuthContext';
import { useTenant } from '../contexts/TenantContext';
import toast from 'react-hot-toast';

// Aplica no app do cliente as chaves da aba Administração › Usuários › Segurança
// (tenant_security_settings): modo de manutenção, IP bloqueado, sessão única e desconexão por
// inatividade (com aviso 60 s antes). O papel vem do perfil (profiles.role), não do `user_metadata`,
// que é 'user' para todos — por isso o modo de manutenção não derruba o próprio administrador.

export const LIMITE_INATIVIDADE_MS = 30 * 60 * 1000;
export const AVISO_INATIVIDADE_MS = 60 * 1000;

export const useSecurityEnforcer = () => {
  const { user, logout } = useAuth();
  const { activeTenantId, userProfile } = useTenant();
  const location = useLocation();

  const [politica, setPolitica] = useState<any>(null);
  const [segundosParaSair, setSegundosParaSair] = useState<number | null>(null);
  const timerAviso = useRef<ReturnType<typeof setTimeout> | null>(null);
  const timerSair = useRef<ReturnType<typeof setTimeout> | null>(null);
  const timerContagem = useRef<ReturnType<typeof setInterval> | null>(null);
  const emAviso = useRef(false);

  const papel = String(userProfile?.role ?? '').toUpperCase();

  // 1. Lê a política da organização ativa.
  useEffect(() => {
    if (!user || !activeTenantId) {
      return;
    }
    let vivo = true;
    void (async () => {
      try {
        const { data } = await supabase
          .from('tenant_security_settings')
          .select('*')
          .eq('tenant_id', activeTenantId)
          .maybeSingle();
        if (vivo) {
          setPolitica(data ?? null);
        }
      } catch {
        // tabela indisponível neste ambiente: nada a aplicar
      }
    })();
    return () => {
      vivo = false;
    };
  }, [user, activeTenantId]);

  // 2. Manutenção, IP bloqueado, sessão única.
  useEffect(() => {
    if (!user || !politica || !userProfile) {
      return;
    }
    let vivo = true;
    void (async () => {
      try {
        const { data: bloqueado } = await supabase.rpc('check_ip_banned');
        if (vivo && bloqueado) {
          toast.error('Acesso bloqueado: o seu IP está na lista de bloqueios de segurança.');
          await logout();
          return;
        }
      } catch {
        // sem resposta: não derruba ninguém por falha de rede
      }
      if (
        vivo &&
        politica.maintenance_mode &&
        !['SAAS_ADMIN', 'ADMIN', 'ADMINISTRADOR'].includes(papel)
      ) {
        toast.error('Sistema em manutenção. Acesso restrito a administradores.');
        await logout();
        return;
      }
      if (vivo && politica.multi_device === false) {
        try {
          await supabase.rpc('enforce_single_session');
        } catch {
          // idem
        }
      }
    })();
    return () => {
      vivo = false;
    };
  }, [user, politica, userProfile, papel, logout]);

  const limparTimers = useCallback(() => {
    [timerAviso, timerSair].forEach((t) => {
      if (t.current) {
        clearTimeout(t.current);
        t.current = null;
      }
    });
    if (timerContagem.current) {
      clearInterval(timerContagem.current);
      timerContagem.current = null;
    }
  }, []);

  const armar = useCallback(() => {
    limparTimers();
    emAviso.current = false;
    setSegundosParaSair(null);
    timerAviso.current = setTimeout(() => {
      emAviso.current = true;
      const fim = Date.now() + AVISO_INATIVIDADE_MS;
      setSegundosParaSair(Math.ceil(AVISO_INATIVIDADE_MS / 1000));
      timerContagem.current = setInterval(() => {
        setSegundosParaSair(Math.max(0, Math.ceil((fim - Date.now()) / 1000)));
      }, 1000);
    }, LIMITE_INATIVIDADE_MS - AVISO_INATIVIDADE_MS);
    timerSair.current = setTimeout(() => {
      limparTimers();
      setSegundosParaSair(null);
      toast.error('Sessão encerrada por inatividade (30 min).');
      void logout();
    }, LIMITE_INATIVIDADE_MS);
  }, [limparTimers, logout]);

  // 3. Inatividade (só quando a chave está ligada). Durante o aviso, só o botão "Continuar" renova.
  const ligado = !!user && politica?.inactivity_30m === true;
  useEffect(() => {
    if (!ligado) {
      limparTimers();
      // eslint-disable-next-line react-hooks/set-state-in-effect -- chave desligada: some o aviso
      setSegundosParaSair(null);
      return;
    }
    armar();
    const eventos = ['mousedown', 'keydown', 'scroll', 'touchstart'];
    const atividade = () => {
      if (!emAviso.current) {
        armar();
      }
    };
    eventos.forEach((e) => document.addEventListener(e, atividade));
    return () => {
      limparTimers();
      eventos.forEach((e) => document.removeEventListener(e, atividade));
    };
  }, [ligado, armar, limparTimers, location.pathname]);

  return { segundosParaSair, continuarSessao: armar };
};
