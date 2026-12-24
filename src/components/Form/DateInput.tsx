import React, { useState, useEffect, useId, useRef } from 'react';
import { Calendar } from 'lucide-react';
import { lerDataDigitada } from '../../utils/dataDigitada';
import { ATRIBUTO_CAMPO_INVALIDO, useMarcarAlterado } from '../Layout/painelContexto';

interface DateInputProps extends Omit<
  React.InputHTMLAttributes<HTMLInputElement>,
  'value' | 'onChange'
> {
  value?: string | number | readonly string[];
  onChange?: React.ChangeEventHandler<HTMLInputElement>;
}

// Helper para converter YYYY-MM-DD em DD/MM/YYYY
const toDisplayFormat = (isoDate: string) => {
  if (!isoDate) {
    return '';
  }
  const [y, m, d] = isoDate.split('-');
  if (!y || !m || !d) {
    return isoDate;
  }
  return `${d}/${m}/${y}`;
};

export const DateInput: React.FC<DateInputProps> = ({
  value,
  onChange,
  onBlur,
  onKeyDown,
  className,
  style,
  disabled,
  ...props
}) => {
  const [displayText, setDisplayText] = useState('');
  // Texto que não é uma data (31/02): fica na tela para a pessoa corrigir, e o campo vale vazio.
  const [invalida, setInvalida] = useState(false);
  const inputRef = useRef<HTMLInputElement>(null);
  const idErro = useId();
  const marcarAlterado = useMarcarAlterado();

  // Sincroniza o prop value (YYYY-MM-DD) com o texto exibido (DD/MM/YYYY)
  useEffect(() => {
    const strVal = value?.toString() || '';
    if (strVal && document.activeElement !== inputRef.current) {
      setDisplayText(toDisplayFormat(strVal));
      setInvalida(false);
    } else if (!strVal && !invalida && document.activeElement !== inputRef.current) {
      setDisplayText('');
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps -- só reage à troca do valor vindo de fora
  }, [value]);

  const handleApplyDate = (rawText: string) => {
    const baseIso = value?.toString() || undefined;
    const lida = lerDataDigitada(rawText, baseIso);
    const parsedIso = lida.iso;
    setInvalida(lida.invalida);

    if (parsedIso !== (value?.toString() ?? '')) {
      marcarAlterado();
      // Dispara o onChange simulando o evento nativo
      if (onChange) {
        const syntheticEvent = {
          target: { value: parsedIso, name: props.name },
          currentTarget: { value: parsedIso, name: props.name },
          preventDefault: () => {},
          stopPropagation: () => {},
        } as unknown as React.ChangeEvent<HTMLInputElement>;
        onChange(syntheticEvent);
      }
    }
    setDisplayText(lida.invalida ? rawText : toDisplayFormat(parsedIso));
  };

  const handleBlur = (e: React.FocusEvent<HTMLInputElement>) => {
    handleApplyDate(displayText);
    if (onBlur) {
      onBlur(e);
    }
  };

  const handleKeyDown = (e: React.KeyboardEvent<HTMLInputElement>) => {
    if (e.key === 'Enter') {
      e.preventDefault();
      handleApplyDate(displayText);
      // Opcional: focar no próximo campo
    } else if (e.key === 'ArrowUp') {
      e.preventDefault();
      handleApplyDate('+1');
    } else if (e.key === 'ArrowDown') {
      e.preventDefault();
      handleApplyDate('-1');
    }
    if (onKeyDown) {
      onKeyDown(e);
    }
  };

  const { width, flex, margin, marginTop, marginBottom, marginLeft, marginRight, ...inputStyle } =
    (style || {}) as any;
  const wrapperStyle = {
    width: width || '100%',
    flex,
    margin,
    marginTop,
    marginBottom,
    marginLeft,
    marginRight,
  };

  return (
    <div style={wrapperStyle}>
      <div style={{ position: 'relative', display: 'flex', alignItems: 'center' }}>
        <input
          {...props}
          ref={inputRef}
          type="text"
          className={className || 'tauze-input'}
          value={displayText}
          onChange={(e) => {
            setDisplayText(e.target.value);
            setInvalida(false);
          }}
          onBlur={handleBlur}
          onKeyDown={handleKeyDown}
          placeholder="DD/MM/AAAA"
          disabled={disabled}
          autoComplete="off"
          aria-invalid={invalida || props['aria-invalid']}
          aria-describedby={invalida ? idErro : props['aria-describedby']}
          {...(invalida ? { [ATRIBUTO_CAMPO_INVALIDO]: 'Data inexistente' } : {})}
          style={{ width: '100%', paddingRight: '36px', ...inputStyle }}
        />

        {/* Ícone de Calendário Simulado */}
        <div
          style={{
            position: 'absolute',
            right: '8px',
            pointerEvents: 'none',
            color: disabled ? 'hsl(var(--text-muted))' : 'hsl(var(--text-primary))',
            opacity: 0.6,
          }}
        >
          <Calendar size={16} />
        </div>

        {/* Input de Data Nativo Invisível para permitir o uso do DatePicker nativo via clique */}
        {!disabled && (
          <input
            type="date"
            value={value?.toString() || ''}
            onChange={(e) => {
              const iso = e.target.value;
              if (onChange) {
                const syntheticEvent = {
                  ...e,
                  target: { ...e.target, value: iso, name: props.name },
                  currentTarget: { ...e.currentTarget, value: iso, name: props.name },
                } as unknown as React.ChangeEvent<HTMLInputElement>;
                onChange(syntheticEvent);
              }
              setDisplayText(toDisplayFormat(iso));
              setInvalida(false);
            }}
            style={{
              position: 'absolute',
              right: 0,
              top: 0,
              width: '36px',
              height: '100%',
              opacity: 0,
              cursor: 'pointer',
            }}
          />
        )}
      </div>
      {invalida && (
        <span
          id={idErro}
          role="alert"
          className="tauze-field-error"
          style={{ display: 'block', marginTop: 6 }}
        >
          Data inexistente
        </span>
      )}
    </div>
  );
};
