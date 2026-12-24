import { renderToString } from 'react-dom/server';
import { Inicio } from '../pages/Inicio/Inicio';
import { lerDadosDoSite, type DadosDoSite } from '../pages/Inicio/dados';

export { ID_DADOS } from '../pages/Inicio/dados';
export { TEMA_LANDING_KEY } from '../lib/temaLanding';

/** Página inicial com planos e contatos lidos na hora do build (scripts/prerender-landing.mjs). */
export const renderizarInicio = (inicial: DadosDoSite | null) =>
  renderToString(<Inicio inicial={inicial} />);

/** Sem rede ou sem tabela de preços, devolve null e a página busca sozinha ao abrir. */
export const lerDadosParaGravar = async () => {
  const dados = await lerDadosDoSite();
  return dados.planos?.length ? dados : null;
};
