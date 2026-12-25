import React from 'react';
import { createPortal } from 'react-dom';
import './PainelRebanho.css';

export interface Periodo {
  ini: string;
  fim: string;
}

/** O que a tela do painel entrega a cada aba: o seletor de abas e o lugar dos botões do cabeçalho. */
export interface AbaDoPainelProps {
  abas: React.ReactNode;
  lugarDasAcoes: HTMLElement | null;
}

export interface AbaComPeriodoProps extends AbaDoPainelProps {
  periodo: Periodo;
  aoMudarPeriodo: (p: Periodo) => void;
}

/** Botões da aba, desenhados no cabeçalho da tela, que é um só para as três abas. */
export const AcoesDaAba: React.FC<{ lugar: HTMLElement | null; children: React.ReactNode }> = ({
  lugar,
  children,
}) => (lugar ? createPortal(children, lugar) : null);

/** De e Até: o período escolhido numa aba continua valendo na outra. Fica dentro da barra. */
export const PeriodoDaBarra: React.FC<{
  periodo: Periodo;
  hoje: string;
  aoMudar: (p: Periodo) => void;
}> = ({ periodo, hoje, aoMudar }) => (
  <>
    <div className="barra-campo">
      <label htmlFor="painel-ini">De</label>
      <input
        id="painel-ini"
        type="date"
        className="tauze-input"
        value={periodo.ini}
        max={periodo.fim || undefined}
        onChange={(e) => aoMudar({ ...periodo, ini: e.target.value })}
      />
    </div>
    <div className="barra-campo">
      <label htmlFor="painel-fim">Até</label>
      <input
        id="painel-fim"
        type="date"
        className="tauze-input"
        value={periodo.fim}
        min={periodo.ini || undefined}
        max={hoje}
        onChange={(e) => aoMudar({ ...periodo, fim: e.target.value })}
      />
    </div>
  </>
);

interface QuadroProps {
  titulo: string;
  icone: React.ElementType;
  /** Fica à direita do título: período do gráfico, contagem de atrasados. */
  lado?: React.ReactNode;
  /** Ligação para a tela completa, no pé do quadro. */
  abrir?: { rotulo: string; aoClicar: () => void };
  nota?: React.ReactNode;
  children: React.ReactNode;
}

/** Quadro da Visão geral: título, conteúdo e pé iguais em todos. */
export const QuadroDoPainel: React.FC<QuadroProps> = ({
  titulo,
  icone: Icone,
  lado,
  abrir,
  nota,
  children,
}) => (
  <section className="pr-quadro" aria-label={titulo}>
    <header className="pr-quadro-topo">
      <Icone size={18} aria-hidden="true" />
      <h2>{titulo}</h2>
      {lado}
    </header>
    <div className="pr-quadro-corpo">{children}</div>
    {(nota || abrir) && (
      <footer className="pr-quadro-pe">
        <span>{nota}</span>
        {abrir && (
          <button type="button" onClick={abrir.aoClicar}>
            {abrir.rotulo}
          </button>
        )}
      </footer>
    )}
  </section>
);
