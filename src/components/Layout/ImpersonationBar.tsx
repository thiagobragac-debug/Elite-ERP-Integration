import React, { useEffect, useState } from 'react';
import { ShieldAlert, LogOut } from 'lucide-react';
import { useTenantCore, useTenantProfile } from '../../contexts/TenantContext';
import { encerrarAcessoSuporte } from '../../lib/suporteAcesso';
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
 */
export const ImpersonationBar: React.FC = () => {
  const { tenant } = useTenantCore();
  const { userProfile } = useTenantProfile();
  const [acesso, setAcesso] = useState<AcessoSuporte | null>(() => lerAcessoSuporte());
  const [agora, setAgora] = useState(() => new Date());

  // Mantém a faixa em sincronia com outras abas (entrar/sair) e conta o tempo.
  useEffect(() => {
    const onStorage = (e: StorageEvent) => {
      if (e.key === SUPORTE_STORAGE_KEY) {
        setAcesso(lerAcessoSuporte());
      }
    };
    window.addEventListener('storage', onStorage);
    const timer = window.setInterval(() => setAgora(new Date()), 15000);
    return () => {
      window.removeEventListener('storage', onStorage);
      window.clearInterval(timer);
    };
  }, []);

  const ativo = !!acesso && userProfile?.role === 'SAAS_ADMIN';
  const vencido = !!acesso && acessoExpirado(acesso, agora);

  useEffect(() => {
    if (ativo && vencido) {
      void encerrarAcessoSuporte('expirado').finally(() => {
        window.location.href = '/saas/tenants';
      });
    }
  }, [ativo, vencido]);

  if (!ativo || !acesso || vencido) {
    return null;
  }

  const sair = async () => {
    await encerrarAcessoSuporte('manual');
    window.location.href = '/saas/tenants';
  };

  const restante = minutosRestantes(acesso, agora);
  const nome = tenant?.nome || acesso.tenantNome || 'o cliente';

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
    </div>
  );
};
