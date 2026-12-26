import { useLocation } from 'react-router-dom';
import { APARELHO_DE_MAO, useEntrada } from '../lib/entradaDoAparelho';
import { useMediaQuery } from './useMediaQuery';

/** Tablet deitado: cabe a lista de tarefas ao lado da tarefa aberta. */
const CABE_AO_LADO = '(min-width: 900px)';

/**
 * No celular, no tablet e no computador que usa só o Campo, as telas do Campo ocupam a tela inteira, como
 * um aplicativo: sem o menu e sem a barra de cima. `aoLado` é a tarefa aberta com espaço para a lista de tarefas ao lado.
 */
export function useCampoNoAparelho(): { soCampo: boolean; aoLado: boolean } {
  const { pathname, search } = useLocation();
  const deMao = useMediaQuery(APARELHO_DE_MAO);
  const cabe = useMediaQuery(CABE_AO_LADO);
  const entrada = useEntrada();
  const soCampo = (deMao || entrada === 'campo') && /^\/(rebanho|frota)\/campo/.test(pathname);
  const tarefa = new URLSearchParams(search).get('tarefa');
  const naTarefa = pathname.startsWith('/frota/campo') || !!tarefa;
  return { soCampo, aoLado: soCampo && cabe && naTarefa };
}
