import React, { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { motion, AnimatePresence } from 'framer-motion';
import { X, KeyRound, ShieldCheck, Loader2 } from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../../../lib/supabase';
import { redefinirMfaComoSuporte } from '../../../../lib/suporteAcesso';
import { MOTIVO_MINIMO, motivoValido } from '../../../../utils/suporteAcesso';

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
  const [redefinindo, setRedefinindo] = useState<string | null>(null);
  const [alvo, setAlvo] = useState<UsuarioCliente | null>(null);
  const [motivo, setMotivo] = useState('');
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

  const confirmarRedefinicao = async () => {
    if (!tenantId || !alvo || !motivoValido(motivo)) {
      return;
    }
    setRedefinindo(alvo.user_id);
    try {
      await redefinirMfaComoSuporte(tenantId, alvo.user_id, motivo);
      toast.success('Verificação redefinida. A pessoa já pode entrar só com e-mail e senha.');
      setAlvo(null);
      setMotivo('');
      void refetch();
    } catch (err) {
      toast.error(mensagemDeErro(err));
    } finally {
      setRedefinindo(null);
    }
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
                        onClick={() => {
                          setAlvo(u);
                          setMotivo('');
                        }}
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

            {alvo && (
              <div
                style={{
                  border: '1px solid hsl(var(--border))',
                  borderRadius: '12px',
                  padding: '14px 16px',
                  display: 'flex',
                  flexDirection: 'column',
                  gap: '10px',
                }}
              >
                <strong style={{ fontSize: '13px' }}>
                  Redefinir a verificação de {alvo.nome || alvo.email || 'esta pessoa'}
                </strong>
                <span
                  style={{ fontSize: '12px', color: 'hsl(var(--text-muted))', lineHeight: 1.4 }}
                >
                  A pessoa entra só com e-mail e senha e cadastra o aplicativo de novo; os códigos
                  de recuperação atuais deixam de valer. Isso abre um acesso de suporte curto a este
                  cliente, e o administrador dele vê o motivo abaixo.
                </span>
                <textarea
                  value={motivo}
                  onChange={(e) => setMotivo(e.target.value)}
                  rows={2}
                  maxLength={300}
                  placeholder="Motivo. Ex.: perdeu o celular e os códigos, chamado 123"
                  style={{
                    width: '100%',
                    padding: '8px 12px',
                    borderRadius: '10px',
                    border: '1px solid hsl(var(--border))',
                    background: 'hsl(var(--bg-main))',
                    color: 'hsl(var(--text-main))',
                    fontSize: '13px',
                    boxSizing: 'border-box',
                  }}
                />
                {!motivoValido(motivo) && (
                  <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                    Escreva o motivo (pelo menos {MOTIVO_MINIMO} caracteres).
                  </span>
                )}
                <div style={{ display: 'flex', justifyContent: 'flex-end', gap: '10px' }}>
                  <button
                    type="button"
                    className="glass-btn secondary"
                    disabled={redefinindo !== null}
                    onClick={() => setAlvo(null)}
                  >
                    Cancelar
                  </button>
                  <button
                    type="button"
                    className="primary-btn"
                    disabled={!motivoValido(motivo) || redefinindo !== null}
                    onClick={() => void confirmarRedefinicao()}
                  >
                    {redefinindo ? <Loader2 size={14} className="spin" /> : <KeyRound size={14} />}
                    Redefinir
                  </button>
                </div>
              </div>
            )}
          </motion.div>
        </motion.div>
      )}
    </AnimatePresence>
  );
};
