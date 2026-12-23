import React, { useEffect, useRef } from 'react';
import { createPortal } from 'react-dom';

interface Props {
  temRascunho: boolean;
  rascunhoSemItens?: boolean;
  onContinuar: () => void;
  onGuardar: () => void;
  onDescartar: () => void;
}

/** Pergunta feita pelo SidePanel quando a pessoa sai com algo digitado. */
export const DialogoSairSemSalvar: React.FC<Props> = ({
  temRascunho,
  rascunhoSemItens = false,
  onContinuar,
  onGuardar,
  onDescartar,
}) => {
  const caixa = useRef<HTMLDivElement>(null);

  // Esc aqui é "continuar editando". Na captura, para não chegar ao painel de trás.
  useEffect(() => {
    const aoTeclar = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        e.stopPropagation();
        onContinuar();
      }
    };
    document.addEventListener('keydown', aoTeclar, true);
    return () => document.removeEventListener('keydown', aoTeclar, true);
  });

  const prenderTab = (e: React.KeyboardEvent) => {
    if (e.key !== 'Tab') {
      return;
    }
    e.preventDefault();
    e.stopPropagation();
    const botoes = [...(caixa.current?.querySelectorAll<HTMLElement>('button') ?? [])];
    const i = botoes.indexOf(document.activeElement as HTMLElement);
    botoes[(i + (e.shiftKey ? -1 : 1) + botoes.length) % botoes.length]?.focus();
  };

  return createPortal(
    <div
      style={{
        position: 'fixed',
        inset: 0,
        background: 'rgba(5, 8, 15, 0.75)',
        zIndex: 999999,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
      }}
    >
      <div
        ref={caixa}
        role="alertdialog"
        aria-modal="true"
        aria-label="Sair sem salvar?"
        aria-describedby="sair-sem-salvar-descricao"
        onKeyDown={prenderTab}
        style={{
          background: 'hsl(var(--bg-card))',
          color: 'hsl(var(--text-main))',
          borderRadius: '16px',
          padding: '24px',
          maxWidth: '420px',
          width: '90%',
          border: '1px solid hsl(var(--border))',
        }}
      >
        <h3 style={{ margin: '0 0 8px', fontSize: '16px', fontWeight: 800 }}>Sair sem salvar?</h3>
        <p
          id="sair-sem-salvar-descricao"
          style={{ margin: '0 0 20px', fontSize: '13px', lineHeight: 1.5 }}
        >
          {temRascunho
            ? `Você preencheu dados que ainda não foram salvos. O rascunho fica guardado nesta aba do navegador.${
                rascunhoSemItens ? ' Ele guarda os campos, mas não os itens da lista.' : ''
              }`
            : 'Você alterou dados que ainda não foram salvos. Ao sair, eles se perdem.'}
        </p>
        <div style={{ display: 'flex', flexDirection: 'column', gap: '8px' }}>
          <button type="button" autoFocus className="primary-btn" onClick={onContinuar}>
            Continuar editando
          </button>
          {temRascunho && (
            <button type="button" className="glass-btn secondary" onClick={onGuardar}>
              Sair e guardar rascunho
            </button>
          )}
          <button
            type="button"
            className="glass-btn secondary"
            style={{ color: 'hsl(var(--danger))' }}
            onClick={onDescartar}
          >
            {temRascunho ? 'Descartar' : 'Sair e perder o que digitei'}
          </button>
        </div>
      </div>
    </div>,
    document.body
  );
};
