import { useState } from 'react';
import { temaInicial, TEMA_LANDING_KEY, type TemaLanding } from '../../../lib/temaLanding';

/** Tema das telas públicas (página inicial, login e cadastro): uma escolha só para as três. */
export function useTemaPublico(): [TemaLanding, (t: TemaLanding) => void] {
  const [tema, setTema] = useState<TemaLanding>(temaInicial);
  // só grava quando a pessoa escolhe: sem isso o padrão viraria "escolha" na primeira visita
  const escolherTema = (t: TemaLanding) => {
    localStorage.setItem(TEMA_LANDING_KEY, t);
    setTema(t);
  };
  return [tema, escolherTema];
}
