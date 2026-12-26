import React, { useCallback, useEffect, useRef, useState } from 'react';
import { CampoCombobox, type Option } from './CampoCombobox';
import { useMarcarAlterado } from '../Layout/painelContexto';

interface SearchableSelectProps {
  value: string;
  onChange: (value: string) => void;
  options: Option[];
  placeholder?: string;
  icon?: React.ReactNode;
  creatable?: boolean;
  disabled?: boolean;
  height?: string;
  ariaLabel?: string;
}

const minusculo = (v: unknown) => (v || '').toString().toLowerCase();

export const SearchableSelect: React.FC<SearchableSelectProps> = ({
  value,
  onChange,
  options,
  placeholder = 'Selecione...',
  icon,
  creatable = false,
  disabled = false,
  height,
  ariaLabel,
}) => {
  const [isOpen, setIsOpen] = useState(false);
  const [busca, setBusca] = useState('');
  // Clicar numa opção tira o foco do campo. Sem esta marca, o onBlur (que confirma o texto
  // digitado nos campos "creatable") rodava 200 ms depois e trocava a opção escolhida pelo
  // pedaço digitado no filtro (ex.: digitar "decu", clicar em "Brachiaria decumbens" e
  // gravar "decu").
  const escolheuOpcaoRef = useRef(false);
  const marcarAlterado = useMarcarAlterado();
  // Os formulários passam `(v) => setForm({ ...form, campo: v })`. Confirmar depois com a função antiga
  // devolvia o formulário velho e apagava o que já tinha sido digitado no campo seguinte.
  const onChangeAtual = useRef(onChange);
  useEffect(() => {
    onChangeAtual.current = onChange;
  });

  const selectedOption =
    options.find((opt) => opt.value === value) ||
    (creatable && value ? { value, label: value } : undefined);

  const filtradas = options.filter((opt) => minusculo(opt.label).includes(minusculo(busca)));
  const existe = options.some((opt) => minusculo(opt.label) === minusculo(busca));
  const podeCriar = creatable && busca.trim().length > 0 && !existe;

  const fechar = useCallback(() => setIsOpen(false), []);

  const escolher = (novo: string) => {
    escolheuOpcaoRef.current = true;
    setBusca('');
    onChange(novo);
  };

  return (
    <CampoCombobox
      value={value}
      opcoes={filtradas}
      texto={isOpen ? busca : (selectedOption?.label ?? '')}
      onTexto={(t) => {
        escolheuOpcaoRef.current = false;
        setBusca(t);
      }}
      aberto={isOpen}
      onAbrir={() => {
        setBusca('');
        setIsOpen(true);
      }}
      onFechar={fechar}
      onEscolher={(opt) => escolher(opt.value)}
      onCriar={podeCriar ? () => escolher(busca.trim()) : undefined}
      onFoco={() => {
        escolheuOpcaoRef.current = false;
      }}
      onSair={(foiParaOutroCampo) => {
        const digitado = busca.trim();
        const confirmar = () => {
          if (escolheuOpcaoRef.current) {
            escolheuOpcaoRef.current = false;
            return;
          }
          if (creatable && digitado.length > 0) {
            const igual = options.find((opt) => minusculo(opt.label) === minusculo(digitado));
            setBusca('');
            marcarAlterado();
            onChangeAtual.current(igual ? igual.value : digitado);
          }
        };
        // Foi para outro campo ou para o Salvar: confirma já. Senão, dá tempo de o clique numa opção acontecer antes.
        if (foiParaOutroCampo) {
          confirmar();
        } else {
          setTimeout(confirmar, 200);
        }
      }}
      placeholder={selectedOption ? selectedOption.label : placeholder}
      icon={icon}
      disabled={disabled}
      height={height}
      ariaLabel={ariaLabel}
    />
  );
};
