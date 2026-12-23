import React, { useEffect, useState } from 'react';
import toast from 'react-hot-toast';
import {
  ativarPush,
  desativarPush,
  estadoPush,
  type PushEstado,
} from '../../lib/pushNotifications';

/** Liga/desliga o aviso diário (carência, estoque, revisão) neste aparelho. */
export const AvisosNoAparelho: React.FC<{
  tenantId: string | null | undefined;
  texto?: string;
}> = ({ tenantId, texto = 'Aviso diário neste aparelho: carência, estoque e revisões.' }) => {
  const [estado, setEstado] = useState<PushEstado | null>(null);
  const [ocupado, setOcupado] = useState(false);
  useEffect(() => {
    let vivo = true;
    void estadoPush().then((e) => vivo && setEstado(e));
    return () => {
      vivo = false;
    };
  }, []);

  if (!tenantId || (estado !== 'ativo' && estado !== 'desativado')) {
    return null;
  }
  const alternar = async () => {
    setOcupado(true);
    try {
      await (estado === 'ativo' ? desativarPush() : ativarPush(tenantId));
      setEstado(await estadoPush());
    } catch (e) {
      toast.error((e as Error).message);
    } finally {
      setOcupado(false);
    }
  };
  return (
    <div
      style={{
        display: 'flex',
        justifyContent: 'space-between',
        alignItems: 'center',
        gap: 8,
        padding: '10px 16px',
        borderBottom: '1px solid hsl(var(--border))',
        fontSize: '0.75rem',
        color: 'hsl(var(--text-muted))',
      }}
    >
      <span>{texto}</span>
      <button type="button" className="glass-btn secondary" disabled={ocupado} onClick={alternar}>
        {estado === 'ativo' ? 'Desativar' : 'Ativar'}
      </button>
    </div>
  );
};
