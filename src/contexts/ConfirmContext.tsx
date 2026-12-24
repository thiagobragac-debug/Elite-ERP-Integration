import React, { createContext, useContext, useState, useRef, useEffect } from 'react';
import ReactDOM from 'react-dom';
import { AlertCircle, HelpCircle, AlertTriangle } from 'lucide-react';
import { registrarDialogos } from '../lib/dialogos';

interface ConfirmOptions {
  title: string;
  description: string;
  confirmText?: string;
  cancelText?: string;
  variant?: 'danger' | 'warning' | 'primary';
  /** Pede um texto junto (ex.: motivo). O botão só habilita com `minLength` caracteres. */
  input?: { label: string; placeholder?: string; minLength?: number };
}

interface ConfirmContextType {
  confirm: (options: ConfirmOptions) => Promise<boolean>;
  /** Diálogo do app com campo de texto (no lugar de window.prompt, que o painel/PWA bloqueia). null = cancelou. */
  askText: (
    options: ConfirmOptions & { input: NonNullable<ConfirmOptions['input']> }
  ) => Promise<string | null>;
}

const ConfirmContext = createContext<ConfirmContextType | undefined>(undefined);

export const ConfirmProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const [isOpen, setIsOpen] = useState(false);
  const [options, setOptions] = useState<ConfirmOptions | null>(null);
  const resolveRef = useRef<(value: boolean) => void>(null);
  const [valor, setValor] = useState('');
  const valorRef = useRef('');

  // o foco volta para quem abriu o diálogo (senão cai fora do painel lateral)
  const origemRef = useRef<HTMLElement | null>(null);
  const devolverFoco = () => setTimeout(() => origemRef.current?.focus?.(), 0);

  const confirm = (opts: ConfirmOptions): Promise<boolean> => {
    origemRef.current = document.activeElement as HTMLElement | null;
    setValor('');
    valorRef.current = '';
    setOptions(opts);
    setIsOpen(true);
    return new Promise<boolean>((resolve) => {
      (resolveRef as any).current = resolve;
    });
  };

  const askText: ConfirmContextType['askText'] = async (opts) => {
    const ok = await confirm(opts);
    return ok ? valorRef.current.trim() : null;
  };

  const handleConfirm = () => {
    setIsOpen(false);
    devolverFoco();
    if (resolveRef.current) {
      resolveRef.current(true);
    }
  };

  const handleCancel = () => {
    setIsOpen(false);
    devolverFoco();
    if (resolveRef.current) {
      resolveRef.current(false);
    }
  };

  // Diálogos para quem não está num componente (lib/dialogos).
  useEffect(() => {
    registrarDialogos(
      (mensagem, rotulos) =>
        confirm({
          title: 'Confirmar',
          description: mensagem,
          variant: /exclu|descart|revogar|cancelar|apagar|remover|diverg/i.test(mensagem)
            ? 'danger'
            : 'warning',
          ...rotulos,
        }),
      (rotulo, o) =>
        askText({
          title: o?.titulo ?? 'Informe',
          description: rotulo,
          confirmText: o?.confirmar,
          cancelText: o?.cancelar,
          variant: o?.titulo ? 'warning' : undefined,
          input: { label: o?.rotulo ?? 'Resposta', minLength: o?.minimo ?? 0 },
        })
    );
    return () => registrarDialogos(null, null);
  });

  // Esc cancela, como em qualquer diálogo.
  useEffect(() => {
    if (!isOpen) {
      return;
    }
    const aoTeclar = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        e.stopPropagation();
        handleCancel();
      }
    };
    document.addEventListener('keydown', aoTeclar, true);
    return () => document.removeEventListener('keydown', aoTeclar, true);
  });

  const variantColors = {
    danger: {
      iconBg: 'hsl(var(--danger)/0.1)',
      iconColor: 'hsl(var(--danger))',
      btnBg: 'hsl(var(--danger))',
      btnText: '#ffffff',
      Icon: AlertTriangle,
    },
    warning: {
      iconBg: 'hsl(var(--warning)/0.1)',
      iconColor: 'hsl(var(--warning))',
      btnBg: 'hsl(var(--warning))',
      btnText: '#ffffff',
      Icon: AlertCircle,
    },
    primary: {
      iconBg: 'hsl(var(--brand)/0.1)',
      iconColor: 'hsl(var(--brand))',
      btnBg: 'hsl(var(--brand))',
      btnText: '#ffffff',
      Icon: HelpCircle,
    },
  };

  // "lançar mesmo assim" / "forçar" passa por cima de uma regra: nunca aparece como ação principal verde
  const passaPorCima = /mesmo assim|for[çc]ar/i.test(options?.confirmText ?? '');
  const selectedVariant = passaPorCima ? 'danger' : options?.variant || 'primary';
  const colors = variantColors[selectedVariant];
  const IconComponent = colors.Icon;

  const modalOverlay =
    isOpen && options
      ? ReactDOM.createPortal(
          <div
            style={{
              position: 'fixed',
              inset: 0,
              background: 'rgba(5, 8, 15, 0.75)',
              backdropFilter: 'blur(4px)',
              zIndex: 999999,
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
            }}
          >
            <div
              role="alertdialog"
              onKeyDown={(e) => {
                if (e.key !== 'Tab') {
                  return;
                }
                // Tab não sai do diálogo
                e.stopPropagation();
                const itens = [
                  ...e.currentTarget.querySelectorAll<HTMLElement>(
                    'textarea, button:not(:disabled)'
                  ),
                ];
                const i = itens.indexOf(document.activeElement as HTMLElement);
                const prox = (i + (e.shiftKey ? -1 : 1) + itens.length) % itens.length;
                e.preventDefault();
                itens[prox]?.focus();
              }}
              aria-modal="true"
              aria-label={options.title}
              aria-describedby="confirm-descricao"
              style={{
                background: 'hsl(var(--bg-card))',
                borderRadius: '16px',
                padding: '24px',
                maxWidth: '420px',
                width: '90%',
                boxShadow: '0 24px 80px rgba(0,0,0,0.5)',
                border: '1px solid hsl(var(--border))',
              }}
            >
              <div
                style={{ display: 'flex', alignItems: 'center', gap: '12px', marginBottom: '16px' }}
              >
                <div
                  style={{
                    width: '40px',
                    height: '40px',
                    borderRadius: '10px',
                    background: colors.iconBg,
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'center',
                    color: colors.iconColor,
                  }}
                >
                  <IconComponent size={20} />
                </div>
                <div>
                  <h3
                    style={{
                      margin: 0,
                      fontSize: '15px',
                      fontWeight: 800,
                      color: 'hsl(var(--text-main))',
                    }}
                  >
                    {options.title}
                  </h3>
                  <p style={{ margin: 0, fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                    Confirmação necessária
                  </p>
                </div>
              </div>
              <p
                id="confirm-descricao"
                style={{
                  whiteSpace: 'pre-line',
                  margin: '0 0 24px 0',
                  fontSize: '13px',
                  color: 'hsl(var(--text-main))',
                  lineHeight: 1.5,
                }}
              >
                {options.description}
              </p>
              {options.input && (
                <div style={{ margin: '-8px 0 20px 0' }}>
                  <label
                    style={{
                      display: 'block',
                      fontSize: '11px',
                      fontWeight: 700,
                      color: 'hsl(var(--text-muted))',
                      marginBottom: '6px',
                    }}
                  >
                    {options.input.label}
                  </label>
                  <textarea
                    autoFocus
                    rows={3}
                    value={valor}
                    onKeyDown={(e) => {
                      // Enter envia; Shift+Enter quebra a linha
                      if (
                        e.key === 'Enter' &&
                        !e.shiftKey &&
                        valor.trim().length >= (options.input?.minLength ?? 1)
                      ) {
                        e.preventDefault();
                        handleConfirm();
                      }
                    }}
                    placeholder={options.input.placeholder}
                    onChange={(e) => {
                      setValor(e.target.value);
                      valorRef.current = e.target.value;
                    }}
                    style={{
                      width: '100%',
                      boxSizing: 'border-box',
                      padding: '10px 12px',
                      borderRadius: '10px',
                      border: '1px solid hsl(var(--border))',
                      background: 'hsl(var(--bg-main))',
                      color: 'hsl(var(--text-main))',
                      fontSize: '13px',
                      resize: 'vertical',
                    }}
                  />
                </div>
              )}
              <div style={{ display: 'flex', gap: '12px', justifyContent: 'flex-end' }}>
                <button
                  type="button"
                  // o foco começa no botão seguro: Enter por reflexo não confirma
                  autoFocus={!options.input}
                  onClick={handleCancel}
                  style={{
                    padding: '10px 16px',
                    borderRadius: '10px',
                    border: '1px solid hsl(var(--border))',
                    background: 'hsl(var(--bg-main))',
                    color: 'hsl(var(--text-main))',
                    cursor: 'pointer',
                    fontWeight: 700,
                    fontSize: '13px',
                  }}
                >
                  {options.cancelText || 'Cancelar'}
                </button>
                <button
                  type="button"
                  onClick={handleConfirm}
                  disabled={!!options.input && valor.trim().length < (options.input.minLength ?? 1)}
                  style={{
                    padding: '10px 16px',
                    borderRadius: '10px',
                    border: 'none',
                    background: colors.btnBg,
                    color: colors.btnText,
                    opacity:
                      options.input && valor.trim().length < (options.input.minLength ?? 1)
                        ? 0.5
                        : 1,
                    cursor: 'pointer',
                    fontWeight: 700,
                    fontSize: '13px',
                  }}
                >
                  {options.confirmText || 'Confirmar'}
                </button>
              </div>
            </div>
          </div>,
          document.body
        )
      : null;

  return (
    <ConfirmContext.Provider value={{ confirm, askText }}>
      {children}
      {modalOverlay}
    </ConfirmContext.Provider>
  );
};

export const useConfirm = () => {
  const context = useContext(ConfirmContext);
  if (!context) {
    throw new Error('useConfirm must be used within a ConfirmProvider');
  }
  return context;
};
