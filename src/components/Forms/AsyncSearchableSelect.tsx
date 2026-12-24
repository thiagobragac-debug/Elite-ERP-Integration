import React, { useCallback, useEffect, useState } from 'react';
import { CampoCombobox, type Option } from './CampoCombobox';

export type { Option };

interface AsyncSearchableSelectProps {
  value: string;
  onChange: (value: string, label: string) => void;
  loadOptions: (inputValue: string) => Promise<Option[]>;
  /** Opções iniciais; `true` é aceito por compatibilidade (carrega ao abrir). */
  defaultOptions?: Option[] | boolean;
  /** Rótulo do valor atual quando ele ainda não está nas opções carregadas (ex.: edição). */
  selectedLabel?: string;
  placeholder?: string;
  icon?: React.ReactNode;
  creatable?: boolean;
  disabled?: boolean;
  height?: string;
  ariaLabel?: string;
}

export const AsyncSearchableSelect: React.FC<AsyncSearchableSelectProps> = ({
  value,
  onChange,
  loadOptions,
  defaultOptions = [],
  selectedLabel,
  placeholder = 'Digite para buscar...',
  icon,
  creatable = false,
  disabled = false,
  height,
  ariaLabel,
}) => {
  const [isOpen, setIsOpen] = useState(false);
  const [busca, setBusca] = useState('');
  const [options, setOptions] = useState<Option[]>(
    Array.isArray(defaultOptions) ? defaultOptions : []
  );
  // Texto da busca que trouxe as opções atuais; diferente do digitado = resposta a caminho.
  const [buscaRespondida, setBuscaRespondida] = useState<string | null>(null);

  const rotulo = options.find((opt) => opt.value === value)?.label ?? selectedLabel ?? '';
  const rotuloEscolhido = value && rotulo !== value ? rotulo : '';

  useEffect(() => {
    if (!isOpen) {
      return;
    }
    let valida = true;
    const espera = setTimeout(async () => {
      try {
        const r = await loadOptions(busca);
        if (valida) {
          setOptions(Array.isArray(r) ? r : []);
        }
      } catch (error) {
        console.error('Error loading options', error);
      } finally {
        if (valida) {
          setBuscaRespondida(busca);
        }
      }
    }, 300);
    return () => {
      valida = false; // resposta atrasada de uma busca anterior não troca a lista
      clearTimeout(espera);
    };
  }, [busca, isOpen, loadOptions]);

  const existe = options.some(
    (opt) => (opt.label || '').toLowerCase() === (busca || '').toLowerCase()
  );
  const podeCriar = creatable && busca.trim().length > 0 && !existe;
  const fechar = useCallback(() => setIsOpen(false), []);

  return (
    <CampoCombobox
      value={value}
      opcoes={options}
      texto={isOpen ? busca : rotuloEscolhido}
      onTexto={setBusca}
      aberto={isOpen}
      onAbrir={() => {
        setBusca('');
        setIsOpen(true);
      }}
      onFechar={fechar}
      onEscolher={(opt) => onChange(opt.value, opt.label)}
      onCriar={podeCriar ? () => onChange(busca.trim(), busca.trim()) : undefined}
      carregando={isOpen && buscaRespondida !== busca}
      placeholder={rotuloEscolhido || placeholder}
      icon={icon}
      disabled={disabled}
      height={height}
      ariaLabel={ariaLabel}
    />
  );
};
