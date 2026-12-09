import React, { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { motion, AnimatePresence } from 'framer-motion';
import { X, KeyRound, ShieldCheck, Loader2 } from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../../../lib/supabase';
import { useConfirm } from '../../../../contexts/ConfirmContext';

interface UsuarioCliente {
  user_id: string;
  nome: string | null;
  email: string | null;
  papel: string | null;
  ativo: boolean;
  tem_verificacao: boolean;
}

interface TenantUsersModalProps {
  tenant: { id: string; name?: string; nome?: string } | null;
  onClose: () => void;
}

const mensagemDeErro = (err: unknown): string =>
  (err as { message?: string })?.message || 'Não foi possível concluir. Tente novamente.';

/**
 * Pessoas de um cliente e redefinição da verificação em duas etapas (pedido do PCT-07).
 * Serve para quem perdeu o celular e os códigos de recuperação. O servidor decide quem pode e registra
 * a ação para o dono e para o cliente.
 */
export const TenantUsersModal: React.FC<TenantUsersModalProps> = ({ tenant, onClose }) => {
  const { confirm } = useConfirm();
  const [redefinindo, setRedefinindo] = useState<string | null>(null);
  const tenantId = tenant?.id ?? null;
  const nomeCliente = tenant?.name || tenant?.nome || 'cliente';

  const {
    data: usuarios = [],
    isLoading: carregando,
    isError,
    refetch,
  } = useQuery<UsuarioCliente[]>({
    queryKey: ['saas-usuarios-tenant', tenantId],
    enabled: !!tenantId,
    staleTime: 0,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('saas_listar_usuarios_tenant', {
        p_tenant_id: tenantId,
      });
      if (error) {
        throw error;
      }
      return (data ?? []) as UsuarioCliente[];
    },
  });

  const redefinir = async (u: UsuarioCliente) => {
    if (!tenantId) {
      return;
    }
    const ok = await confirm({
      title: 'Redefinir verificação em duas etapas',
      description: `${u.nome || u.email || 'Esta pessoa'} vai entrar só com e-mail e senha e cadastrar o aplicativo de verificação de novo. Os códigos de recuperação atuais deixam de valer. Use quando a pessoa perdeu o celular e os códigos.`,
      confirmText: 'Redefinir',
      variant: 'danger',
    });
    if (!ok) {
      return;
    }
    setRedefinindo(u.user_id);
    const { error } = await supabase.rpc('saas_redefinir_mfa_usuario', {
      p_tenant_id: tenantId,
      p_user_id: u.user_id,
    });
    setRedefinindo(null);
    if (error) {
      toast.error(mensagemDeErro(error));
      return;
    }
    toast.success('Verificação redefinida. A pessoa já pode entrar só com e-mail e senha.');
    void refetch();
  };

  return (
    <AnimatePresence>
      {tenant && (
        <motion.div
          initial={{ opacity: 0 }}
          animate={{ opacity: 1 }}
          exit={{ opacity: 0 }}
          onClick={onClose}
          style={{
            position: 'fixed',
            inset: 0,
            zIndex: 9999,
            background: 'rgba(0,0,0,0.6)',
            backdropFilter: 'blur(4px)',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            padding: '24px',
          }}
        >
          <motion.div
            initial={{ opacity: 0, scale: 0.95, y: 20 }}
            animate={{ opacity: 1, scale: 1, y: 0 }}
            exit={{ opacity: 0, scale: 0.95, y: 20 }}
            onClick={(e) => e.stopPropagation()}
            role="dialog"
            aria-label={`Usuários de ${nomeCliente}`}
            style={{
              background: 'hsl(var(--bg-card))',
              borderRadius: '20px',
              border: '1px solid hsl(var(--border))',
              boxShadow: '0 24px 80px rgba(0,0,0,0.3)',
              width: '100%',
              maxWidth: '640px',
              maxHeight: '80vh',
              overflow: 'auto',
              padding: '24px 28px',
              display: 'flex',
              flexDirection: 'column',
              gap: '14px',
            }}
          >
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'start' }}>
              <div>
                <h2
                  style={{
                    margin: 0,
                    fontSize: '16px',
                    fontWeight: 900,
                    color: 'hsl(var(--text-main))',
                  }}
                >
                  Usuários de {nomeCliente}
                </h2>
                <p
                  style={{
                    margin: '6px 0 0',
                    fontSize: '13px',
                    color: 'hsl(var(--text-muted))',
                    lineHeight: 1.4,
                  }}
                >
                  Se alguém perdeu o celular e os códigos de recuperação, redefina a verificação em
                  duas etapas. O cliente vê esse registro em Auditoria.
                </p>
              </div>
              <button
                type="button"
                onClick={onClose}
                aria-label="Fechar"
                style={{
                  background: 'transparent',
                  border: 'none',
                  cursor: 'pointer',
                  color: 'hsl(var(--text-muted))',
                }}
              >
                <X size={18} />
              </button>
            </div>

            {isError ? (
              <p style={{ color: 'hsl(var(--text-muted))' }}>
                Não foi possível carregar os usuários. Feche e abra de novo.
              </p>
            ) : carregando ? (
              <p style={{ color: 'hsl(var(--text-muted))' }}>Carregando…</p>
            ) : usuarios.length === 0 ? (
              <p style={{ color: 'hsl(var(--text-muted))' }}>Nenhum usuário neste cliente.</p>
            ) : (
              <div style={{ display: 'flex', flexDirection: 'column', gap: '8px' }}>
                {usuarios.map((u) => (
                  <div
                    key={u.user_id}
                    style={{
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'space-between',
                      gap: '12px',
                      border: '1px solid hsl(var(--border))',
                      borderRadius: '12px',
                      padding: '10px 14px',
                    }}
                  >
                    <div style={{ minWidth: 0 }}>
                      <div style={{ fontWeight: 700, fontSize: '13px' }}>
                        {u.nome || 'Sem nome'}
                        {!u.ativo && (
                          <span style={{ color: 'hsl(var(--text-muted))', fontWeight: 500 }}>
                            {' '}
                            (inativo)
                          </span>
                        )}
                      </div>
                      <div style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                        {u.email || '—'}
                        {u.papel ? ` · ${u.papel}` : ''}
                      </div>
                    </div>
                    <div style={{ display: 'flex', alignItems: 'center', gap: '10px' }}>
                      {u.tem_verificacao ? (
                        <span
                          style={{
                            display: 'inline-flex',
                            alignItems: 'center',
                            gap: '4px',
                            fontSize: '12px',
                            color: '#10b981',
                            fontWeight: 700,
                          }}
                        >
                          <ShieldCheck size={14} /> Verificação ativa
                        </span>
                      ) : (
                        <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                          Sem verificação
                        </span>
                      )}
                      <button
                        type="button"
                        className="glass-btn secondary"
                        disabled={!u.tem_verificacao || redefinindo !== null}
                        onClick={() => void redefinir(u)}
                        title={
                          u.tem_verificacao
                            ? 'Redefinir a verificação em duas etapas'
                            : 'Esta pessoa não tem verificação cadastrada'
                        }
                      >
                        {redefinindo === u.user_id ? (
                          <Loader2 size={14} className="spin" />
                        ) : (
                          <KeyRound size={14} />
                        )}
                        Redefinir verificação
                      </button>
                    </div>
                  </div>
                ))}
              </div>
            )}
          </motion.div>
        </motion.div>
      )}
    </AnimatePresence>
  );
};
