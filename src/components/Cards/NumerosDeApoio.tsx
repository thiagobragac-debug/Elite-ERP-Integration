import React from 'react';

export interface NumeroDeApoio {
  rotulo: string;
  valor: string;
  detalhe?: string;
}

/**
 * Números que não estão entre os 4 cartões da tela (docs/padrao-indicadores.md).
 * É uma lista num quadro só, de propósito: um quinto cartão quebraria a linha dos indicadores.
 */
export const NumerosDeApoio: React.FC<{ titulo: string; itens: NumeroDeApoio[] }> = ({
  titulo,
  itens,
}) =>
  itens.length === 0 ? null : (
    <section className="numeros-de-apoio" aria-label={titulo}>
      <strong>{titulo}</strong>
      <dl>
        {itens.map((i) => (
          <div key={i.rotulo}>
            <dt>
              {i.rotulo}
              {i.detalhe && <small>{i.detalhe}</small>}
            </dt>
            <dd>{i.valor}</dd>
          </div>
        ))}
      </dl>
    </section>
  );
