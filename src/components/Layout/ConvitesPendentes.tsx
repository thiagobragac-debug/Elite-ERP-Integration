import React, { useEffect, useState } from 'react';
import toast from 'react-hot-toast';
import { supabase } from '../../lib/supabase';
import { useDepoisDaTela } from '../../lib/depoisDaTela';

interface Convite {
  id: string;
  organizacao: string;
  papel: string;
}

/** ADM-15: convites para outra organização que aguardam o aceite da própria pessoa. */
export const ConvitesPendentes: React.FC<{ ativo: boolean; aoAceitar?: () => void }> = ({
  ativo,
  aoAceitar,
}) => {
  const [convites, setConvites] = useState<Convite[]>([]);
  const [enviando, setEnviando] = useState(false);
  const depoisDaTela = useDepoisDaTela();

  useEffect(() => {
    if (!ativo || !depoisDaTela) {
      return;
    }
    let vivo = true;
    // Sem a função (migration ainda não aplicada) vem erro e nada aparece.
    void Promise.resolve((supabase as any).rpc?.('meus_convites'))
      .then((res: any) => {
        if (vivo && Array.isArray(res?.data)) {
          setConvites(res.data as Convite[]);
        }
      })
      .catch(() => undefined);
    return () => {
      vivo = false;
    };
  }, [ativo, depoisDaTela]);

  const responder = async (convite: Convite, aceitar: boolean) => {
    setEnviando(true);
    const { error } = await (supabase as any).rpc('responder_convite', {
      p_id: convite.id,
      p_aceitar: aceitar,
    });
    setEnviando(false);
    if (error) {
      toast.error(error.message || 'Não foi possível responder ao convite.');
      return;
    }
    setConvites((lista) => lista.filter((c) => c.id !== convite.id));
    if (aceitar && aoAceitar) {
      aoAceitar();
      return;
    }
    toast.success(
      aceitar
        ? `Convite aceito. ${convite.organizacao} já aparece em Perfil › Segurança para você trocar de organização.`
        : 'Convite recusado.'
    );
  };

  return (
    <>
      {convites.map((c) => (
        <div
          key={c.id}
          role="status"
          style={{
            display: 'flex',
            flexWrap: 'wrap',
            alignItems: 'center',
            gap: 12,
            margin: '0 0 16px 0',
            padding: '12px 16px',
            borderRadius: 10,
            border: '1px solid hsl(var(--border))',
          }}
        >
          <span style={{ flex: '1 1 280px', fontSize: 13 }}>
            <strong>{c.organizacao}</strong> convidou você para participar como{' '}
            {c.papel === 'ADMIN' ? 'administrador' : 'usuário'}.
          </span>
          <button
            type="button"
            className="primary-btn"
            disabled={enviando}
            onClick={() => void responder(c, true)}
          >
            Aceitar
          </button>
          <button
            type="button"
            className="glass-btn secondary"
            disabled={enviando}
            onClick={() => void responder(c, false)}
          >
            Recusar
          </button>
        </div>
      ))}
    </>
  );
};
