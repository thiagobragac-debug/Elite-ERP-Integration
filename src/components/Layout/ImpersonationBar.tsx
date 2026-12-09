import React, { useEffect, useRef, useState } from 'react';
import { ShieldAlert, LogOut } from 'lucide-react';
import { useTenantCore, useTenantProfile } from '../../contexts/TenantContext';
import { sairDoModoSuporte } from '../../lib/suporteAcesso';
import {
  SUPORTE_STORAGE_KEY,
  acessoExpirado,
  lerAcessoSuporte,
  minutosRestantes,
  type AcessoSuporte,
} from '../../utils/suporteAcesso';

/**
 * Faixa fixa de alerta enquanto o suporte está dentro da conta de um cliente (SAAS-12).
 * Só aparece para super admin com acesso vigente; avisa o prazo, expira sozinha e tem saída clara.
 * Vencido o prazo (ou clicado em Sair), a faixa fica na tela com o aviso de saída até a página trocar
 * para o painel do dono: o suporte nunca fica na conta do cliente sem aviso.
 */
export const ImpersonationBar: React.FC = () => {
  const { tenant } = useTenantCore();
  const { userProfile } = useTenantProfile();
  const [acesso, setAcesso] = useState<AcessoSuporte | null>(() => lerAcessoSuporte());
  const [agora, setAgora] = useState(() => new Date());
  const [saindo, setSaindo] = useState(false);
  const saidaIniciada = useRef(false);

  // Mantém a faixa em sincronia com outras abas (entrar/sair) e conta o tempo. Ao voltar para a aba
  // (o navegador atrasa os relógios de abas escondidas), confere o prazo na hora.
  useEffect(() => {
    const onStorage = (e: StorageEvent) => {
      if (e.key === SUPORTE_STORAGE_KEY) {
        setAcesso(lerAcessoSuporte());
      }
    };
    const atualizar = () => setAgora(new Date());
    window.addEventListener('storage', onStorage);
    document.addEventListener('visibilitychange', atualizar);
    window.addEventListener('focus', atualizar);
    const timer = window.setInterval(atualizar, 15000);
    return () => {
      window.removeEventListener('storage', onStorage);
      document.removeEventListener('visibilitychange', atualizar);
      window.removeEventListener('focus', atualizar);
      window.clearInterval(timer);
    };
  }, []);

  const ativo = !!acesso && userProfile?.role === 'SAAS_ADMIN';
  const vencido = !!acesso && acessoExpirado(acesso, agora);

  useEffect(() => {
    if (ativo && vencido && !saidaIniciada.current) {
      saidaIniciada.current = true;
      void sairDoModoSuporte('expirado');
    }
  }, [ativo, vencido]);

  if (!ativo || !acesso) {
    return null;
  }

  const sair = () => {
    if (saidaIniciada.current) {
      return;
    }
    saidaIniciada.current = true;
    setSaindo(true);
    void sairDoModoSuporte('manual');
  };

  const nome = tenant?.nome || acesso.tenantNome || 'o cliente';
  const restante = minutosRestantes(acesso, agora);
  const encerrando = vencido || saindo;

  return (
    <div
      role="alert"
      style={{
        position: 'sticky',
        top: 0,
        zIndex: 1200,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        gap: '12px',
        flexWrap: 'wrap',
        padding: '8px 16px',
        background: '#b45309',
        color: '#fff',
        fontSize: '13px',
        fontWeight: 600,
      }}
    >
      <ShieldAlert size={16} style={{ flexShrink: 0 }} />
      {encerrando ? (
        <span>Acesso ao suporte encerrado. Saindo da conta de {nome}…</span>
      ) : (
        <>
          <span>
            Você está acessando {nome} como suporte — o acesso termina em {restante}{' '}
            {restante === 1 ? 'minuto' : 'minutos'}.
          </span>
          <button
            type="button"
            onClick={sair}
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              gap: '6px',
              padding: '4px 12px',
              borderRadius: '8px',
              border: '1px solid rgba(255,255,255,0.7)',
              background: 'rgba(255,255,255,0.15)',
              color: '#fff',
              fontWeight: 700,
              cursor: 'pointer',
            }}
          >
            <LogOut size={14} />
            Sair
          </button>
        </>
      )}
    </div>
  );
};
