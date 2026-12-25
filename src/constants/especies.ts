import { GESTACAO_DIAS_PADRAO, KG_POR_ARROBA, RENDIMENTO_CARCACA_PADRAO } from './livestock';
import { GMD_MAX, GMD_MIN, RENDIMENTO_MAX, RENDIMENTO_MIN } from '../utils/limitesZootecnicos';
import { WEIGHT_LIMITS } from '../utils/zootecnia';

/**
 * Regras de cada espécie. O banco guarda as mesmas na tabela `especies`: mudou aqui, mude lá em migration nova
 * (a trava regrasPorEspecie.test.ts compara os dois). A cópia existe para as telas funcionarem sem sinal.
 */
export interface RegrasDaEspecie {
  nome: string;
  /** false: vende por quilo ou por cabeça, e nunca entra em conta de arroba. */
  vendePorArroba: boolean;
  /** Quilos de carcaça em uma arroba. */
  kgPorArroba: number;
  rendimentoPadraoPct: number;
  rendimentoMinPct: number;
  rendimentoMaxPct: number;
  gestacaoPadraoDias: number;
  gestacaoMinDias: number;
  gestacaoMaxDias: number;
  /** Cobertura mais antiga que ainda pode ter gerado um parto. */
  coberturaAtePartoMaxDias: number;
  intervaloEntrePartosMinDias: number;
  desmamaMinDias: number;
  desmamaMaxDias: number;
  gmdMinKg: number;
  gmdMaxKg: number;
  pesoMinKg: number;
  pesoMaxKg: number;
}

export type EspecieId = 'bovino';

export const REGRAS_POR_ESPECIE: Record<EspecieId, RegrasDaEspecie> = {
  bovino: {
    nome: 'Bovinos',
    vendePorArroba: true,
    kgPorArroba: KG_POR_ARROBA,
    rendimentoPadraoPct: RENDIMENTO_CARCACA_PADRAO,
    rendimentoMinPct: RENDIMENTO_MIN,
    rendimentoMaxPct: RENDIMENTO_MAX,
    gestacaoPadraoDias: GESTACAO_DIAS_PADRAO,
    gestacaoMinDias: 250,
    gestacaoMaxDias: 320,
    coberturaAtePartoMaxDias: 330,
    intervaloEntrePartosMinDias: 270,
    desmamaMinDias: 90,
    desmamaMaxDias: 365,
    gmdMinKg: GMD_MIN,
    gmdMaxKg: GMD_MAX,
    pesoMinKg: WEIGHT_LIMITS.default.min,
    pesoMaxKg: WEIGHT_LIMITS.default.max,
  },
};

/** O que um cadastro novo grava enquanto a fazenda só cria bovinos de corte. Edição não reenvia a espécie. */
export const ESPECIE_DO_CADASTRO: { especie_id: EspecieId; aptidao_id: string } = {
  especie_id: 'bovino',
  aptidao_id: 'corte',
};

/** Regras da espécie, ou null quando ela não existe: quem chama decide, nunca trata como boi. */
export const regrasDaEspecie = (especieId?: string | null): RegrasDaEspecie | null =>
  especieId && Object.prototype.hasOwnProperty.call(REGRAS_POR_ESPECIE, especieId)
    ? REGRAS_POR_ESPECIE[especieId as EspecieId]
    : null;
