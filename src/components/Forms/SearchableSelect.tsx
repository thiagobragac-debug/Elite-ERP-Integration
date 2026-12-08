import React, { useState, useRef, useEffect } from 'react';
import { createPortal } from 'react-dom';
import { ChevronDown, Check } from 'lucide-react';

interface Option {
  value: string;
  label: string;
}

interface SearchableSelectProps {
  value: string;
  onChange: (value: string) => void;
  options: Option[];
  placeholder?: string;
  icon?: React.ReactNode;
  creatable?: boolean;
  disabled?: boolean;
  height?: string;
}

export const SearchableSelect: React.FC<SearchableSelectProps> = ({
  value,
  onChange,
  options,
  placeholder = 'Selecione...',
  icon,
  creatable = false,
  disabled = false,
  height,
}) => {
  const [isOpen, setIsOpen] = useState(false);
  const [inputValue, setInputValue] = useState(
    () =>
      options.find((opt) => opt.value === value)?.label ?? (creatable && value ? String(value) : '')
  );
  const wrapperRef = useRef<HTMLDivElement>(null);
  const inputRef = useRef<HTMLInputElement>(null);
  // Clicar numa opção tira o foco do campo. Sem esta marca, o onBlur (que confirma o texto
  // digitado nos campos "creatable") rodava 200 ms depois e trocava a opção escolhida pelo
  // pedaço digitado no filtro (ex.: digitar "decu", clicar em "Brachiaria decumbens" e
  // gravar "decu").
  const escolheuOpcaoRef = useRef(false);

  const selectedOption =
    options.find((opt) => opt.value === value) ||
    (creatable && value ? { value, label: value } : undefined);
  const displayPlaceholder = selectedOption ? selectedOption.label : placeholder;

  // Sync inputValue with the actual selected option label
  // (ajuste de estado durante a renderização quando value/isOpen/options mudam)
  const [syncKey, setSyncKey] = useState({ value, isOpen, options });
  if (syncKey.value !== value || syncKey.isOpen !== isOpen || syncKey.options !== options) {
    setSyncKey({ value, isOpen, options });
    setInputValue(!isOpen && selectedOption ? selectedOption.label : '');
  }

  const [dropdownStyle, setDropdownStyle] = useState<React.CSSProperties>({});

  useEffect(() => {
    function handleClickOutside(event: MouseEvent) {
      if (wrapperRef.current && !wrapperRef.current.contains(event.target as Node)) {
        // Also check if they clicked inside the portal dropdown
        const dropdown = document.getElementById('searchable-select-portal');
        if (dropdown && dropdown.contains(event.target as Node)) {
          return;
        }
        setIsOpen(false);
      }
    }

    function handleScroll(event: Event) {
      // Don't close if they are scrolling the dropdown itself
      const dropdown = document.getElementById('searchable-select-portal');
      if (dropdown && dropdown.contains(event.target as Node)) {
        return;
      }
      setIsOpen(false);
    }

    document.addEventListener('mousedown', handleClickOutside);
    window.addEventListener('scroll', handleScroll, true);

    return () => {
      document.removeEventListener('mousedown', handleClickOutside);
      window.removeEventListener('scroll', handleScroll, true);
    };
  }, []);

  useEffect(() => {
    if (isOpen && wrapperRef.current) {
      const rect = wrapperRef.current.getBoundingClientRect();
      const spaceBelow = window.innerHeight - rect.bottom;
      const spaceAbove = rect.top;
      const dropdownHeight = 250; // default max height of dropdown

      if (spaceBelow < dropdownHeight && spaceAbove > spaceBelow) {
        // Open upwards
        setDropdownStyle({
          position: 'fixed',
          bottom: window.innerHeight - rect.top + 4,
          left: rect.left,
          width: rect.width,
          minWidth: Math.max(rect.width, 220),
          zIndex: 99999,
        });
      } else {
        // Open downwards
        setDropdownStyle({
          position: 'fixed',
          top: rect.bottom + 4,
          left: rect.left,
          width: rect.width,
          minWidth: Math.max(rect.width, 220),
          zIndex: 99999,
        });
      }
    }
  }, [isOpen, inputValue]); // Update if typed value changes layout

  const filteredOptions = options.filter((opt) => {
    const safeLabel = (opt.label || '').toString().toLowerCase();
    const safeInput = (inputValue || '').toString().toLowerCase();
    return safeLabel.includes(safeInput);
  });

  const exactMatch = options.some(
    (opt) =>
      (opt.label || '').toString().toLowerCase() === (inputValue || '').toString().toLowerCase()
  );

  const showCreatable = creatable && inputValue.trim().length > 0 && !exactMatch;

  return (
    <div ref={wrapperRef} style={{ position: 'relative', width: '100%' }}>
      <div
        className={`tauze-input ${isOpen ? 'focused' : ''} ${disabled ? 'disabled' : ''}`}
        style={{
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'space-between',
          padding: '0 14px',
          background: disabled ? 'hsl(var(--bg-main) / 0.5)' : 'var(--bg-main)',
          minHeight: height || '48px',
          height: height || 'auto',
          cursor: disabled ? 'not-allowed' : 'text',
          opacity: disabled ? 0.6 : 1,
          border: isOpen ? '1px solid hsl(var(--brand))' : undefined,
          boxShadow: isOpen ? '0 0 0 4px hsl(var(--brand) / 0.1)' : undefined,
        }}
        onClick={() => {
          if (disabled) {
            return;
          }
          setIsOpen(true);
          inputRef.current?.focus();
        }}
      >
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            flexWrap: 'nowrap',
            gap: '8px',
            overflow: 'hidden',
            flex: 1,
            minWidth: 0,
            height: '100%',
          }}
        >
          {icon && <span style={{ color: '#94a3b8', display: 'flex' }}>{icon}</span>}
          <input
            ref={inputRef}
            type="text"
            value={inputValue}
            placeholder={displayPlaceholder}
            onChange={(e) => {
              setInputValue(e.target.value);
              setIsOpen(true);
            }}
            onFocus={() => {
              escolheuOpcaoRef.current = false;
              setIsOpen(true);
              setInputValue('');
            }}
            onBlur={() => {
              const digitado = inputValue.trim();
              // Give click events on dropdown options time to fire first
              setTimeout(() => {
                if (escolheuOpcaoRef.current) {
                  // O usuário clicou numa opção (ou em "+ Criar"): a escolha já foi gravada.
                  escolheuOpcaoRef.current = false;
                  return;
                }
                if (creatable && digitado.length > 0) {
                  const exactMatch = options.find(
                    (opt) => (opt.label || '').toString().toLowerCase() === digitado.toLowerCase()
                  );
                  onChange(exactMatch ? exactMatch.value : digitado);
                }
              }, 200);
            }}
            disabled={disabled}
            style={{
              border: 'none',
              background: 'transparent',
              outline: 'none',
              width: '100%',
              minWidth: 0,
              padding: height ? '0' : '10px 0',
              height: height ? '100%' : 'auto',
              fontSize: '13px',
              color: 'inherit',
              cursor: disabled ? 'not-allowed' : 'inherit',
              textOverflow: 'ellipsis',
            }}
          />
        </div>
        <div
          style={{ cursor: 'pointer', padding: '4px' }}
          onClick={(e) => {
            e.stopPropagation();
            setIsOpen(!isOpen);
          }}
        >
          <ChevronDown
            size={16}
            color="#94a3b8"
            style={{ transform: isOpen ? 'rotate(180deg)' : 'none', transition: 'transform 0.2s' }}
          />
        </div>
      </div>

      {isOpen &&
        createPortal(
          <div
            id="searchable-select-portal"
            style={{
              ...dropdownStyle,
              background: 'hsl(var(--bg-card))',
              border: '1px solid hsl(var(--border))',
              borderRadius: '12px',
              boxShadow: '0 10px 30px -10px rgb(0 0 0 / 0.5)',
              maxHeight: '250px',
              display: 'flex',
              flexDirection: 'column',
              overflow: 'hidden',
              animation: 'slideDown 0.2s cubic-bezier(0.16, 1, 0.3, 1)',
            }}
          >
            <div style={{ overflowY: 'auto', padding: '4px' }}>
              {showCreatable && (
                <div
                  onClick={(e) => {
                    e.stopPropagation();
                    escolheuOpcaoRef.current = true;
                    onChange(inputValue.trim()); // o texto digitado, sem espaços nas pontas
                    setIsOpen(false);
                    inputRef.current?.blur();
                  }}
                  style={{
                    padding: '8px 12px',
                    cursor: 'pointer',
                    borderRadius: '4px',
                    display: 'flex',
                    alignItems: 'center',
                    background: 'hsl(var(--brand) / 0.1)',
                    color: 'hsl(var(--brand))',
                    fontWeight: 600,
                    marginBottom: '4px',
                  }}
                >
                  + Criar "{inputValue}"
                </div>
              )}

              {filteredOptions.length === 0 && !showCreatable ? (
                <div
                  style={{
                    padding: '16px',
                    textAlign: 'center',
                    color: 'hsl(var(--text-muted))',
                    fontSize: '13px',
                  }}
                >
                  Nenhum resultado encontrado.
                </div>
              ) : (
                filteredOptions.map((opt) => (
                  <div
                    key={opt.value}
                    onClick={(e) => {
                      e.stopPropagation();
                      escolheuOpcaoRef.current = true;
                      onChange(opt.value);
                      setIsOpen(false);
                      inputRef.current?.blur();
                    }}
                    style={{
                      padding: '8px 12px',
                      cursor: 'pointer',
                      borderRadius: '4px',
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'space-between',
                      background: value === opt.value ? 'hsl(var(--brand) / 0.08)' : 'transparent',
                      transition: 'all 0.2s',
                    }}
                    onMouseEnter={(e) => (e.currentTarget.style.background = 'hsl(var(--bg-main))')}
                    onMouseLeave={(e) =>
                      (e.currentTarget.style.background =
                        value === opt.value ? 'hsl(var(--brand) / 0.08)' : 'transparent')
                    }
                  >
                    <span
                      style={{
                        fontSize: '13px',
                        fontWeight: value === opt.value ? 700 : 500,
                        color: value === opt.value ? 'hsl(var(--brand))' : 'hsl(var(--text-main))',
                      }}
                    >
                      {opt.label}
                    </span>
                    {value === opt.value && <Check size={16} color="hsl(var(--brand))" />}
                  </div>
                ))
              )}
            </div>
          </div>,
          document.body
        )}
    </div>
  );
};
