import { regrasDoAnimal, usaMetasDoGado } from '../../../../constants/especies';
import type { FatoMatriz, TouroEstacao } from '../../../../utils/estacaoMonta';

export interface Estacao {
  id: string;
  fazenda_id: string;
  nome: string;
  data_inicio: string;
  data_fim: string;
  meta_prenhez_pct: number | null;
  meta_desmama_pct: number | null;
  observacoes: string | null;
}

export interface FatosEstacao {
  matrizes: FatoMatriz[];
  touros: TouroEstacao[];
}

export interface AbaEstacaoProps {
  estacao: Estacao;
  fatos: FatosEstacao;
  podeEscrever: boolean;
  aoMudar: () => void;
}

/** Passou deste prazo sem parto, a gestação não vingou. O do gado é o da própria conta da estação. */
export const gestacaoLimiteDaEstacao = (especieId?: string | null): number | undefined =>
  usaMetasDoGado(especieId) ? undefined : regrasDoAnimal(especieId)?.gestacaoMaxDias;

export const numero = (v: number | null, casas = 1, sufixo = '') =>
  v === null
    ? '—'
    : `${v.toLocaleString('pt-BR', { minimumFractionDigits: 0, maximumFractionDigits: casas })}${sufixo}`;

export const pct = (v: number | null) => numero(v, 1, '%');
