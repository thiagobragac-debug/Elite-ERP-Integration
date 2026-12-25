import React from 'react';

export interface Dado {
  nome: string;
  valor: string;
  /** Pinta o valor: verde para ganho, amarelo para o que pede atenção. */
  tom?: 'bom' | 'atencao';
}

/** Tela larga: os números que ajudam a decidir, ao lado do que está sendo lançado. No celular não aparece. */
export const DadosDaFicha: React.FC<{ dados: (Dado | false | null)[] }> = ({ dados }) => (
  <dl className="campo-dados">
    {dados.map(
      (d) =>
        d && (
          <div key={d.nome}>
            <dt>{d.nome}</dt>
            <dd data-tom={d.tom}>{d.valor}</dd>
          </div>
        )
    )}
  </dl>
);
