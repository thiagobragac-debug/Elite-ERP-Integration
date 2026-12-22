/**
 * Indicador de "registros guardados neste aparelho": aparece só quando há pendência
 * (aguardando conexão ou recusada pelo servidor) e abre a lista com o motivo de cada uma.
 */
import React, { useState } from 'react';
import { CloudOff, RefreshCw, Trash2, RotateCcw, X, AlertTriangle } from 'lucide-react';
import { useOfflineJobs } from '../../contexts/OfflineJobsContext';
import { useConfirm } from '../../contexts/ConfirmContext';

const fmt = (iso: string) =>
  new Date(iso).toLocaleString('pt-BR', {
    day: '2-digit',
    month: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
  });

/** Só é montado quando há registros na fila (usa o ConfirmProvider apenas aqui). */
const BotaoDescartar: React.FC<{ onConfirmado: () => void | Promise<void> }> = ({
  onConfirmado,
}) => {
  const { confirm } = useConfirm();
  return (
    <button
      type="button"
      onClick={async () => {
        const ok = await confirm({
          title: 'Descartar registro',
          description:
            'Este registro NÃO foi enviado ao servidor e será perdido para sempre. Descartar mesmo assim?',
          confirmText: 'Descartar',
          cancelText: 'Manter',
          variant: 'danger',
        });
        if (ok) {
          await onConfirmado();
        }
      }}
      style={{
        fontSize: 11,
        padding: '4px 8px',
        display: 'flex',
        gap: 4,
        alignItems: 'center',
        color: '#dc2626',
        background: 'none',
        border: '1px solid #fecaca',
        borderRadius: 6,
        cursor: 'pointer',
      }}
    >
      <Trash2 size={12} /> Descartar
    </button>
  );
};

export const OfflineJobsIndicator: React.FC = () => {
  const { jobs, pendingCount, rejectedCount, syncing, syncNow, discard, reopen } = useOfflineJobs();
  const [open, setOpen] = useState(false);

  if (jobs.length === 0) {
    return null;
  }

  const temRecusado = rejectedCount > 0;
  const cor = temRecusado ? '#dc2626' : '#d97706';

  return (
    <div
      data-testid="offline-jobs-indicator"
      style={{
        position: 'fixed',
        right: 20,
        // acima da barra de botões dos painéis: embaixo ele cobria o "Salvar"
        bottom: 96,
        zIndex: 2147483000,
        maxWidth: 'min(420px, 92vw)',
      }}
    >
      {open && (
        <div
          role="dialog"
          aria-label="Pendências de envio"
          style={{
            marginBottom: 10,
            background: 'hsl(var(--card, 0 0% 100%))',
            color: 'hsl(var(--foreground, 222 47% 11%))',
            border: '1px solid hsl(var(--border, 214 32% 91%))',
            borderRadius: 12,
            boxShadow: '0 12px 30px rgba(0,0,0,0.25)',
            padding: 14,
            maxHeight: '60vh',
            overflowY: 'auto',
          }}
        >
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
            <strong style={{ fontSize: 14 }}>Pendências de envio</strong>
            <button
              type="button"
              onClick={() => setOpen(false)}
              aria-label="Fechar"
              style={{ background: 'none', border: 0, cursor: 'pointer', color: 'inherit' }}
            >
              <X size={16} />
            </button>
          </div>
          <p style={{ fontSize: 12, opacity: 0.75, margin: '6px 0 10px' }}>
            Estes registros foram feitos sem conexão e estão guardados neste aparelho. Eles são
            enviados automaticamente quando o sinal voltar.
          </p>
          <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
            {jobs.map((j) => (
              <div
                key={j.id}
                style={{
                  border: '1px solid hsl(var(--border, 214 32% 91%))',
                  borderLeft: `4px solid ${j.state === 'rejected' ? '#dc2626' : '#d97706'}`,
                  borderRadius: 8,
                  padding: '8px 10px',
                  fontSize: 12,
                }}
              >
                <div style={{ fontWeight: 700 }}>{j.label}</div>
                <div style={{ opacity: 0.7 }}>
                  Feito em {fmt(j.createdAt)}
                  {j.attempts > 0 ? ` · ${j.attempts} tentativa(s)` : ''}
                </div>
                {j.error && (
                  <div
                    style={{ color: j.state === 'rejected' ? '#dc2626' : 'inherit', marginTop: 2 }}
                  >
                    {j.state === 'rejected' ? 'Recusado: ' : 'Aguardando: '}
                    {j.error}
                  </div>
                )}
                <div style={{ display: 'flex', gap: 6, marginTop: 6 }}>
                  {j.state === 'rejected' && (
                    <button
                      type="button"
                      className="tauze-btn-secondary"
                      onClick={() => reopen(j.id)}
                      style={{
                        fontSize: 11,
                        padding: '4px 8px',
                        display: 'flex',
                        gap: 4,
                        alignItems: 'center',
                      }}
                    >
                      <RotateCcw size={12} /> Tentar de novo
                    </button>
                  )}
                  <BotaoDescartar onConfirmado={() => discard(j.id)} />
                </div>
              </div>
            ))}
          </div>
        </div>
      )}
      <div style={{ display: 'flex', gap: 8, justifyContent: 'flex-end' }}>
        <button
          type="button"
          onClick={() => setOpen((v) => !v)}
          aria-expanded={open}
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: 8,
            background: cor,
            color: '#fff',
            border: 0,
            borderRadius: 999,
            padding: '10px 14px',
            fontSize: 13,
            fontWeight: 700,
            cursor: 'pointer',
            boxShadow: '0 6px 18px rgba(0,0,0,0.3)',
          }}
        >
          {temRecusado ? <AlertTriangle size={16} /> : <CloudOff size={16} />}
          {pendingCount > 0 && <span>{pendingCount} aguardando envio</span>}
          {temRecusado && (
            <span>
              {pendingCount > 0 ? ' · ' : ''}
              {rejectedCount} recusado(s)
            </span>
          )}
        </button>
        {pendingCount > 0 && (
          <button
            type="button"
            onClick={syncNow}
            disabled={syncing}
            aria-label="Enviar agora"
            title="Enviar agora"
            style={{
              background: '#fff',
              color: cor,
              border: `2px solid ${cor}`,
              borderRadius: 999,
              width: 40,
              height: 40,
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
              cursor: syncing ? 'wait' : 'pointer',
            }}
          >
            <RefreshCw size={16} className={syncing ? 'animate-spin' : ''} />
          </button>
        )}
      </div>
    </div>
  );
};
