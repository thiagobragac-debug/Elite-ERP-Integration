import React from 'react';
import { Link } from 'react-router-dom';
import {
  alternarEspecie,
  temOQuePerguntar,
  type EspecieParaEscolher,
} from '../../utils/especiesDaFazenda';
import './OQueVoceCria.css';

/** "O que você cria?": a mesma pergunta no primeiro acesso e no cadastro da fazenda. */
export const OQueVoceCria: React.FC<{
  opcoes: EspecieParaEscolher[];
  marcadas: string[];
  aoMudar: (marcadas: string[]) => void;
  primeiroAcesso?: boolean;
}> = ({ opcoes, marcadas, aoMudar, primeiroAcesso }) => {
  if (!temOQuePerguntar(opcoes)) {
    return null;
  }
  return (
    <fieldset className="o-que-cria">
      <legend className={primeiroAcesso ? undefined : 'tauze-label'}>
        O que você cria nesta fazenda?
      </legend>
      <div className="o-que-cria-opcoes">
        {opcoes.map((o) => {
          const marcada = marcadas.includes(o.id);
          const foraDoPlano = o.incluida === false;
          return (
            <label key={o.id} className="o-que-cria-opcao">
              <input
                type="checkbox"
                checked={marcada}
                // fora do plano não se marca, mas quem já tinha consegue desmarcar
                disabled={foraDoPlano && !marcada}
                onChange={() => aoMudar(alternarEspecie(marcadas, o.id))}
              />
              <span>
                {o.nome}
                {foraDoPlano && (
                  <small>
                    Não está no seu plano. <Link to="/admin/assinatura">Ver planos</Link>
                  </small>
                )}
                {o.em_teste && <small>Em teste</small>}
              </span>
            </label>
          );
        })}
      </div>
      <small>
        Marque tudo o que tiver.
        {primeiroAcesso && ' Dá para mudar depois, no cadastro da fazenda.'}
      </small>
    </fieldset>
  );
};
