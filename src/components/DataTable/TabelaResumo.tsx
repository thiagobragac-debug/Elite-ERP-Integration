import React from 'react';
import './ModernTable.css';

export interface ColunaResumo<T> {
  titulo: string;
  valor: (linha: T) => React.ReactNode;
  /** Número alinha à direita. */
  numero?: boolean;
  total?: React.ReactNode;
}

interface Props<T> {
  titulo?: string;
  /** Frase curta abaixo do título. */
  apoio?: string;
  linhas: T[];
  chave: (linha: T) => string;
  colunas: ColunaResumo<T>[];
  /** Última linha, em negrito, com o `total` de cada coluna. */
  comTotal?: boolean;
  vazio: string;
  /** Abaixo da tabela, como o botão que mostra o resto. */
  rodape?: React.ReactNode;
}

/** Quadro curto, sem páginas e com linha de total: o mesmo desenho das listas do sistema. */
export function TabelaResumo<T>({
  titulo,
  apoio,
  linhas,
  chave,
  colunas,
  comTotal,
  vazio,
  rodape,
}: Props<T>) {
  const lado = (c: ColunaResumo<T>) => ({ textAlign: c.numero ? 'right' : 'left' }) as const;
  return (
    <section className="modern-table-container tabela-resumo">
      {titulo && <h2 className="tabela-resumo-titulo">{titulo}</h2>}
      {apoio && <p className="tabela-resumo-apoio">{apoio}</p>}
      {linhas.length === 0 ? (
        <p className="tabela-resumo-vazia">{vazio}</p>
      ) : (
        <div className="table-wrapper">
          <table className="modern-table">
            <thead>
              <tr>
                {colunas.map((c) => (
                  <th key={c.titulo} style={lado(c)}>
                    {c.titulo}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {linhas.map((l) => (
                <tr key={chave(l)}>
                  {colunas.map((c) => (
                    <td key={c.titulo} style={lado(c)}>
                      {c.valor(l)}
                    </td>
                  ))}
                </tr>
              ))}
            </tbody>
            {comTotal && (
              <tfoot>
                <tr>
                  {colunas.map((c) => (
                    <td key={c.titulo} style={lado(c)}>
                      {c.total}
                    </td>
                  ))}
                </tr>
              </tfoot>
            )}
          </table>
        </div>
      )}
      {rodape && <div className="tabela-resumo-rodape">{rodape}</div>}
    </section>
  );
}
