import { useCallback, useEffect, useRef, useState } from 'react';
import { useLocation } from 'react-router-dom';
import { supabase } from '../lib/supabase';
import { useAuth } from '../contexts/AuthContext';
import { useTenant } from '../contexts/TenantContext';
import { lerUltimaAtividade, registrarAtividade } from '../lib/ultimaAtividade';
import toast from 'react-hot-toast';

// Aplica no app do cliente as chaves da aba Administração › Usuários › Segurança
// (tenant_security_settings): modo de manutenção, IP bloqueado, sessão única e desconexão por
// inatividade (com aviso 60 s antes). O papel vem do perfil (profiles.role), não do `user_metadata`,
// que é 'user' para todos — por isso o modo de manutenção não derruba o próprio administrador.

const LIMITE_INATIVIDADE_MS = 30 * 60 * 1000;
const AVISO_INATIVIDADE_MS = 60 * 1000;

export const useSecurityEnforcer = () => {
  const { user, logout } = useAuth();
  const { activeTenantId, userProfile } = useTenant();
  const location = useLocation();

  const [politica, setPolitica] = useState<any>(null);
  const [segundosParaSair, setSegundosParaSair] = useState<number | null>(null);
  const emAviso = useRef(false);
  // `logout` muda a cada atualização do contexto: pela referência, a contagem não recomeça à toa
  const sair = useRef(logout);
  useEffect(() => {
    sair.current = logout;
  }, [logout]);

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

  const continuarSessao = useCallback(() => {
    registrarAtividade();
    emAviso.current = false;
    setSegundosParaSair(null);
  }, []);

  // 3. Inatividade (só quando a chave está ligada). O tempo é um só para todas as abas do aparelho.
  // Durante o aviso, só o botão "Continuar" renova (nesta ou em outra aba).
  const ligado = !!user && politica?.inactivity_30m === true;
  useEffect(() => {
    if (!ligado) {
      emAviso.current = false;
      // eslint-disable-next-line react-hooks/set-state-in-effect -- chave desligada: some o aviso
      setSegundosParaSair(null);
      return;
    }
    continuarSessao();
    const conferir = () => {
      const agora = Date.now();
      const restante = lerUltimaAtividade(agora) + LIMITE_INATIVIDADE_MS - agora;
      if (restante <= 0) {
        clearInterval(relogio);
        emAviso.current = false;
        setSegundosParaSair(null);
        toast.error('Sessão encerrada por inatividade (30 min).');
        void sair.current({ soNesteAparelho: true });
        return;
      }
      emAviso.current = restante <= AVISO_INATIVIDADE_MS;
      setSegundosParaSair(emAviso.current ? Math.ceil(restante / 1000) : null);
    };
    const relogio = setInterval(conferir, 1000);
    const eventos = ['mousedown', 'keydown', 'scroll', 'touchstart'];
    const atividade = () => {
      if (!emAviso.current) {
        registrarAtividade();
      }
    };
    eventos.forEach((e) => document.addEventListener(e, atividade));
    return () => {
      clearInterval(relogio);
      eventos.forEach((e) => document.removeEventListener(e, atividade));
    };
  }, [ligado, continuarSessao, location.pathname]);

  return { segundosParaSair, continuarSessao };
};
