import { createContext, useContext } from 'react';

interface CriacaoDaRota {
  /** Criação que a área do sistema impõe: no Haras são sempre os cavalos, sem seletor. */
  fixa?: string;
  /** Criação que tem área própria e por isso sai do seletor do Rebanho. */
  fora?: string;
}

export const CriacaoDaRotaContext = createContext<CriacaoDaRota>({});

export const useCriacaoDaRota = (): CriacaoDaRota => useContext(CriacaoDaRotaContext);

/** Endereços e nomes da área aberta: a mesma tela serve ao Rebanho e ao Haras. */
export const useAreaDosAnimais = () => {
  const haras = useCriacaoDaRota().fixa === 'equino';
  return haras
    ? { haras, nome: 'Haras', inicio: '/haras/plantel', lista: '/haras/plantel', titulo: 'Plantel' }
    : {
        haras,
        nome: 'Rebanho',
        inicio: '/rebanho/dashboard',
        lista: '/rebanho/animal',
        titulo: 'Animais',
      };
};

/** Ficha do animal na área aberta. */
export const fichaDoAnimal = (haras: boolean, id: string): string =>
  haras ? `/haras/animal/${id}` : `/rebanho/animal/${id}`;
