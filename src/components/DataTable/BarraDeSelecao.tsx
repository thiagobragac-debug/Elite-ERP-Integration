import React, { useEffect, useRef, useState } from 'react';
import { ChevronUp } from 'lucide-react';
import './BarraDeSelecao.css';

export interface AcaoDaSelecao {
  rotulo: string;
  icone?: React.ReactNode;
  aoClicar: () => void;
  desabilitado?: boolean;
}

interface Props {
  total: number;
  /** Singular e plural: ['Título selecionado', 'Títulos selecionados']. */
  nome: [string, string];
  aoCancelar: () => void;
  /** A ação mais usada: o botão verde, à direita. */
  principal: AcaoDaSelecao;
  /** As demais ficam no menu "Mais ações"; `false` some, para a tela usar `condicao && {...}`. */
  outras?: (AcaoDaSelecao | false)[];
  /** Completar a seleção com tudo o que o filtro traz. */
  todos?: AcaoDaSelecao | false;
  /** Cuidado que vale para os itens marcados. */
  aviso?: string | false;
}

/** Barra dos itens marcados na lista: flutua no pé da página e o cabeçalho não muda. Pôr depois da lista. */
export const BarraDeSelecao: React.FC<Props> = ({
  total,
  nome,
  aoCancelar,
  principal,
  outras = [],
  todos,
  aviso,
}) => {
  const [aberto, setAberto] = useState(false);
  const menu = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!aberto) {
      return;
    }
    const fechar = (e: MouseEvent | KeyboardEvent) => {
      if (
        e instanceof KeyboardEvent ? e.key === 'Escape' : !menu.current?.contains(e.target as Node)
      ) {
        setAberto(false);
      }
    };
    document.addEventListener('mousedown', fechar);
    document.addEventListener('keydown', fechar);
    return () => {
      document.removeEventListener('mousedown', fechar);
      document.removeEventListener('keydown', fechar);
    };
  }, [aberto]);

  if (total === 0) {
    return null;
  }
  const demais = outras.filter((a): a is AcaoDaSelecao => !!a);

  return (
    <div className="barra-selecao" data-testid="barra-selecao" role="region" aria-label={nome[1]}>
      <div className="barra-selecao-info">
        <span className="barra-selecao-total">{total.toLocaleString('pt-BR')}</span>
        <div>
          <span aria-live="polite">{nome[total === 1 ? 0 : 1]}</span>
          {todos && (
            <button
              type="button"
              className="barra-selecao-link"
              disabled={todos.desabilitado}
              onClick={todos.aoClicar}
            >
              {todos.rotulo}
            </button>
          )}
          {aviso && <small>{aviso}</small>}
        </div>
      </div>
      <div className="barra-selecao-acoes">
        <button type="button" className="barra-selecao-btn" onClick={aoCancelar}>
          Cancelar
        </button>
        {demais.length > 0 && (
          <div className="barra-selecao-mais" ref={menu}>
            <button
              type="button"
              className="barra-selecao-btn"
              aria-haspopup="menu"
              aria-expanded={aberto}
              onClick={() => setAberto((v) => !v)}
            >
              Mais ações <ChevronUp size={16} />
            </button>
            {aberto && (
              <div className="barra-selecao-menu" role="menu">
                {demais.map((a) => (
                  <button
                    key={a.rotulo}
                    type="button"
                    role="menuitem"
                    disabled={a.desabilitado}
                    onClick={() => {
                      setAberto(false);
                      a.aoClicar();
                    }}
                  >
                    {a.icone}
                    {a.rotulo}
                  </button>
                ))}
              </div>
            )}
          </div>
        )}
        <button
          type="button"
          className="barra-selecao-btn principal"
          disabled={principal.desabilitado}
          onClick={principal.aoClicar}
        >
          {principal.icone}
          {principal.rotulo}
        </button>
      </div>
    </div>
  );
};
