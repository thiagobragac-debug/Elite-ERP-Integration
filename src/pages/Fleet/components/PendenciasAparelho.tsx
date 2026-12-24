import { concordar } from '../../../lib/concordar';
import React from 'react';
import { RefreshCw, Trash2, WifiOff, Pencil } from 'lucide-react';
import { useConfirm } from '../../../contexts/ConfirmContext';

interface LinhaPendencia {
  id: string;
  titulo: string;
  detalhe?: string;
  guardadoEm: string;
  recusado: boolean;
  motivo?: string | null;
  tentativas?: number;
}

interface Props {
  linhas: LinhaPendencia[];
  /** reenvia o item (ou todos, sem id) */
  onReenviar: (id?: string) => void;
  onDescartar: (id: string) => void;
  /** abre o formulário já preenchido para o usuário corrigir e reenviar */
  onCorrigir?: (id: string) => void;
  rotulo: string;
}

const quando = (iso: string) => {
  const d = new Date(iso);
  return Number.isNaN(d.getTime())
    ? ''
    : d.toLocaleString('pt-BR', {
        day: '2-digit',
        month: '2-digit',
        hour: '2-digit',
        minute: '2-digit',
      });
};

/** "Pendências do aparelho": o que ficou guardado sem sinal, com o motivo e as ações. */
export const PendenciasAparelho: React.FC<Props> = ({
  linhas,
  onReenviar,
  onDescartar,
  onCorrigir,
  rotulo,
}) => {
  const { confirm } = useConfirm();
  if (linhas.length === 0) {
    return null;
  }
  const recusados = linhas.filter((l) => l.recusado).length;

  const descartar = async (l: LinhaPendencia) => {
    const ok = await confirm({
      title: 'Descartar registro guardado',
      description:
        l.tentativas && !l.recusado
          ? `${l.titulo} já teve tentativa de envio, sem confirmação do sistema. Se descartar e ele não tiver chegado, o registro é perdido de vez.`
          : `${l.titulo} não está no sistema. Se descartar, o registro é perdido de vez.`,
      confirmText: 'Descartar',
      cancelText: 'Voltar',
      variant: 'danger',
    });
    if (ok) {
      onDescartar(l.id);
    }
  };

  return (
    <div
      style={{
        marginBottom: '16px',
        borderRadius: '12px',
        border: `1px solid ${recusados ? 'rgba(220,38,38,0.35)' : 'rgba(245,158,11,0.4)'}`,
        background: recusados ? 'rgba(220,38,38,0.06)' : 'rgba(245,158,11,0.10)',
        overflow: 'hidden',
      }}
    >
      <div
        style={{
          display: 'flex',
          alignItems: 'center',
          gap: '10px',
          padding: '10px 14px',
          fontSize: '13px',
          fontWeight: 700,
          color: recusados ? '#b91c1c' : '#b45309',
        }}
      >
        <WifiOff size={16} />
        {concordar(
          `Pendências de envio: ${linhas.length} ${rotulo} guardado(s), ainda não enviado(s).`
        )}
        <button
          type="button"
          className="secondary-btn"
          style={{ marginLeft: 'auto' }}
          onClick={() => onReenviar()}
        >
          <RefreshCw size={14} /> Enviar agora
        </button>
      </div>
      <ul style={{ listStyle: 'none', margin: 0, padding: 0 }}>
        {linhas.map((l) => (
          <li
            key={l.id}
            style={{
              display: 'flex',
              flexWrap: 'wrap',
              alignItems: 'center',
              gap: '10px',
              padding: '8px 14px',
              borderTop: '1px solid hsl(var(--border))',
              fontSize: '13px',
            }}
          >
            <div style={{ flex: 1, minWidth: '220px' }}>
              <strong>{l.titulo}</strong>
              {l.detalhe && <span style={{ color: 'hsl(var(--text-muted))' }}> · {l.detalhe}</span>}
              <div style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                Guardado em {quando(l.guardadoEm)}
                {l.tentativas ? concordar(` · ${l.tentativas} tentativa(s)`) : ''}
              </div>
              {l.motivo && (
                <div
                  style={{
                    fontSize: '12px',
                    fontWeight: 600,
                    color: l.recusado ? '#b91c1c' : '#b45309',
                  }}
                >
                  {l.recusado ? 'Recusado: ' : ''}
                  {l.motivo}
                </div>
              )}
            </div>
            {onCorrigir && l.recusado && (
              <button type="button" className="secondary-btn" onClick={() => onCorrigir(l.id)}>
                <Pencil size={14} /> Corrigir e reenviar
              </button>
            )}
            <button type="button" className="secondary-btn" onClick={() => onReenviar(l.id)}>
              <RefreshCw size={14} /> Reenviar
            </button>
            <button type="button" className="secondary-btn" onClick={() => descartar(l)}>
              <Trash2 size={14} /> Descartar
            </button>
          </li>
        ))}
      </ul>
    </div>
  );
};
