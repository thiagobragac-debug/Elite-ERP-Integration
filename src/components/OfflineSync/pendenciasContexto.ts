import { createContext, useContext } from 'react';

/** Um lançamento guardado no aparelho, venha ele do curral ou das máquinas. */
export interface PendenciaDeEnvio {
  id: string;
  titulo: string;
  feitoEm: string;
  tentativas: number;
  recusado: boolean;
  motivo?: string | null;
  /** Onde corrigir o lançamento, quando a tela dele tem essa opção. */
  corrigirEm?: string;
  reenviar: () => void | Promise<void>;
  descartar: () => void | Promise<void>;
}

interface PendenciasDeEnvioContexto {
  itens: PendenciaDeEnvio[];
  aguardando: number;
  recusados: number;
  semSinal: boolean;
  enviando: boolean;
  enviarTudo: () => void;
  aberta: boolean;
  setAberta: (v: boolean) => void;
}

export const PendenciasContexto = createContext<PendenciasDeEnvioContexto>({
  itens: [],
  aguardando: 0,
  recusados: 0,
  semSinal: false,
  enviando: false,
  enviarTudo: () => {},
  aberta: false,
  setAberta: () => {},
});

export const usePendenciasDeEnvio = () => useContext(PendenciasContexto);
