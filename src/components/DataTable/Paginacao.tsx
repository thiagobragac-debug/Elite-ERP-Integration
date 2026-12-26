import React from 'react';
import { ChevronLeft, ChevronRight } from 'lucide-react';
import './ModernTable.css';

interface Props {
  pagina: number;
  total: number;
  porPagina: number;
  aoMudar: (pagina: number) => void;
  carregando?: boolean;
  /** Abaixo dos cartões: sem o fundo de rodapé de tabela. */
  solta?: boolean;
  /** Quantos itens por página a pessoa pode escolher. */
  opcoes?: { rotulo: string; valores: readonly number[]; aoEscolher: (n: number) => void };
}

const numero = (n: number) => n.toLocaleString('pt-BR');

/** Paginação única do sistema: embaixo da tabela e embaixo dos cartões. */
export const Paginacao: React.FC<Props> = ({
  pagina,
  total,
  porPagina,
  aoMudar,
  carregando = false,
  solta = false,
  opcoes,
}) => {
  const paginas = Math.max(1, Math.ceil(total / porPagina));
  const botao = (p: number) => (
    <button
      key={p}
      type="button"
      className={`page-btn ${pagina === p ? 'active' : ''}`}
      aria-current={pagina === p ? 'page' : undefined}
      onClick={() => aoMudar(p)}
      disabled={carregando}
    >
      {p}
    </button>
  );

  return (
    <div className={`table-pagination ${solta ? 'solta' : ''}`} data-testid="paginacao">
      <span className="pagination-info">
        Mostrando <b>{numero(total > 0 ? (pagina - 1) * porPagina + 1 : 0)}</b>-
        <b>{numero(Math.min(total, pagina * porPagina))}</b> de <b>{numero(total)}</b>
      </span>
      {opcoes && (
        <select
          className="pagination-size"
          aria-label={opcoes.rotulo}
          title={opcoes.rotulo}
          value={porPagina}
          onChange={(e) => opcoes.aoEscolher(Number(e.target.value))}
        >
          {opcoes.valores.map((n) => (
            <option key={n} value={n}>
              {n} por página
            </option>
          ))}
        </select>
      )}
      <div className="pagination-controls">
        <button
          type="button"
          className="pagination-btn"
          aria-label="Página anterior"
          disabled={pagina <= 1 || carregando}
          onClick={() => aoMudar(pagina - 1)}
        >
          <ChevronLeft size={18} />
        </button>
        <div className="pages">
          {Array.from({ length: Math.min(5, paginas) }, (_, i) => botao(i + 1))}
          {paginas > 5 && pagina > 5 && pagina < paginas && (
            <>
              <span className="dots">...</span>
              {botao(pagina)}
            </>
          )}
          {paginas > 6 && pagina !== paginas - 1 && <span className="dots">...</span>}
          {paginas > 5 && botao(paginas)}
        </div>
        <button
          type="button"
          className="pagination-btn"
          aria-label="Próxima página"
          disabled={pagina >= paginas || carregando}
          onClick={() => aoMudar(pagina + 1)}
        >
          <ChevronRight size={18} />
        </button>
      </div>
    </div>
  );
};
