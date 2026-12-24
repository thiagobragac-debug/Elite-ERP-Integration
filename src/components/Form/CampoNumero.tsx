import React, { forwardRef, useId, useRef, useState } from 'react';
import { formatarNumeroCampo, lerNumeroDigitado } from '../../utils/numeroDigitado';
import { ATRIBUTO_CAMPO_INVALIDO } from '../Layout/painelContexto';

interface CampoNumeroProps extends Omit<
  React.InputHTMLAttributes<HTMLInputElement>,
  'value' | 'type' | 'step' | 'inputMode'
> {
  value: string | number | null | undefined;
  /** Casas decimais aceitas. Peso 1, GMD 3, dinheiro e litros 2, contagem 0. */
  casas?: number;
  /** Casas sempre mostradas (dinheiro: 2). */
  casasMinimas?: number;
  /** Quantidade e preço unitário com 3 ou 4 casas: "10.000" é dez mil, não dez. */
  milharComPonto?: boolean;
  /**
   * Recebe `e.target.value` como o `type="number"` entregava: "1500.5", ou "" se vazio ou ilegível.
   * Quem já usa Number()/parseFloat() no valor não muda nada.
   */
  onChange?: React.ChangeEventHandler<HTMLInputElement>;
}

/**
 * Campo de número em padrão brasileiro. Substitui `type="number"`, que recusa vírgula conforme o
 * navegador, apaga o que foi colado como "1.234,56" e muda de valor com a roda do mouse.
 */
export const CampoNumero = forwardRef<HTMLInputElement, CampoNumeroProps>(
  (
    {
      value,
      casas = 2,
      casasMinimas = 0,
      milharComPonto = false,
      onChange,
      onFocus,
      onBlur,
      onClick,
      ...props
    },
    ref
  ) => {
    const ler = (texto: string) => lerNumeroDigitado(texto, casas, casas >= 3 && !milharComPonto);
    // Enquanto a pessoa digita, o campo mostra o texto dela; fora disso, o valor formatado.
    const [edicao, setEdicao] = useState<{ texto: string; enviado: string } | null>(null);
    const [erro, setErro] = useState<string | null>(null);
    const idErro = useId();
    // Entrou no campo e ainda não digitou nada: o conteúdo todo deve ficar selecionado.
    const aSelecionar = useRef(false);
    const selecionarTudo = (campo: HTMLInputElement) => {
      if (aSelecionar.current && document.activeElement === campo) {
        campo.select();
      }
    };

    // O valor mudou por fora (cálculo automático, balança, limpar): larga o texto digitado.
    if (edicao && Number(value || 0) !== Number(edicao.enviado || 0)) {
      setEdicao(null);
      setErro(null);
    }

    const conferir = (texto: string): string | null => {
      const n = ler(texto);
      if (n === null) {
        return null;
      }
      if (Number.isNaN(n)) {
        return 'Número inválido';
      }
      const f = (v: string | number) => formatarNumeroCampo(v, casas, 0);
      if (props.min !== undefined && props.min !== '' && n < Number(props.min)) {
        return Number(props.min) === 0 ? 'Não pode ser negativo' : `Mínimo ${f(props.min)}`;
      }
      if (props.max !== undefined && props.max !== '' && n > Number(props.max)) {
        return `Máximo ${f(props.max)}`;
      }
      return null;
    };

    return (
      <>
        <input
          className="tauze-input"
          enterKeyHint="next"
          autoComplete="off"
          {...props}
          ref={ref}
          type="text"
          inputMode={casas === 0 ? 'numeric' : 'decimal'}
          value={edicao ? edicao.texto : formatarNumeroCampo(value, casas, casasMinimas)}
          aria-invalid={!!erro || props['aria-invalid']}
          aria-describedby={erro ? idErro : props['aria-describedby']}
          {...(erro ? { [ATRIBUTO_CAMPO_INVALIDO]: erro } : {})}
          onFocus={(e) => {
            if (!props.readOnly && !edicao) {
              const atual = value === null || value === undefined ? '' : String(value);
              setEdicao({
                texto: formatarNumeroCampo(value, casas, casasMinimas, false),
                enviado: atual,
              });
              // Seleciona já (Tab), no clique (que desfaz a seleção) e no quadro seguinte (toque).
              // Aparelho lento: a tecla pode vir antes do quadro, e selecionar depois a apagaria.
              const campo = e.currentTarget;
              aSelecionar.current = true;
              queueMicrotask(() => selecionarTudo(campo));
              requestAnimationFrame(() => {
                selecionarTudo(campo);
                aSelecionar.current = false;
              });
            }
            onFocus?.(e);
          }}
          onClick={(e) => {
            selecionarTudo(e.currentTarget);
            onClick?.(e);
          }}
          onChange={(e) => {
            aSelecionar.current = false;
            const texto = e.target.value.replace(/[^\d.,\-R$\skg]/gi, '');
            const n = ler(texto);
            const enviado = n === null || Number.isNaN(n) ? '' : String(n);
            setEdicao({ texto, enviado });
            setErro(null);
            const alvo = { value: enviado, name: props.name, id: props.id };
            onChange?.({
              ...e,
              target: alvo,
              currentTarget: alvo,
            } as unknown as React.ChangeEvent<HTMLInputElement>);
          }}
          onBlur={(e) => {
            const problema = edicao ? conferir(edicao.texto) : null;
            setErro(problema);
            if (problema !== 'Número inválido') {
              setEdicao(null); // formata; o ilegível fica na tela para corrigir
            }
            onBlur?.(e);
          }}
        />
        {erro && (
          <span id={idErro} role="alert" className="tauze-field-error">
            {erro}
          </span>
        )}
      </>
    );
  }
);
CampoNumero.displayName = 'CampoNumero';

/** Valor em reais: sempre duas casas. */
export const CampoMoeda = forwardRef<HTMLInputElement, Omit<CampoNumeroProps, 'casas'>>(
  (props, ref) => <CampoNumero {...props} ref={ref} casas={2} casasMinimas={2} />
);
CampoMoeda.displayName = 'CampoMoeda';
