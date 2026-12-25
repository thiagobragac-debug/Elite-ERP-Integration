import {
  GESTACAO_DIAS_PADRAO,
  KG_POR_ARROBA,
  KG_VIVO_POR_ARROBA,
  RACAS_GESTACAO,
  RENDIMENTO_CARCACA_PADRAO,
  semAcento,
  UA_KG,
} from './livestock';
import { GMD_MAX, GMD_MIN, RENDIMENTO_MAX, RENDIMENTO_MIN } from '../utils/limitesZootecnicos';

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
  /** Parto antes disso, contado da cobertura, é aborto ou data errada. */
  partoMinDias: number;
  /** Maior idade de gestação aceita no toque. */
  toqueMaxDias: number;
  pesoNascerMaxKg: number;
  desmamaMinDias: number;
  desmamaMaxDias: number;
  gmdMinKg: number;
  gmdMaxKg: number;
  pesoMinKg: number;
  pesoMaxKg: number;
  /** Idades, em meses, em que o animal deixa de ser cria e de ser jovem. */
  criaMaxMeses: number;
  jovemMaxMeses: number;
  /** Fêmea acima desta idade é matriz mesmo sem parto lançado. */
  matrizIdadeMeses: number;
  /** Meta de peso do macho e da fêmea sem raça conhecida. */
  pesoTerminadoKg: number;
  pesoTerminadoFemeaKg: number;
  /** Peso presumido, na conta de UA, de quem nunca foi pesado. */
  pesoSemPesagemKg: number;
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
    partoMinDias: 240,
    toqueMaxDias: 300,
    pesoNascerMaxKg: 90,
    desmamaMinDias: 90,
    desmamaMaxDias: 365,
    gmdMinKg: GMD_MIN,
    gmdMaxKg: GMD_MAX,
    pesoMinKg: 15,
    pesoMaxKg: 1200,
    criaMaxMeses: 12,
    jovemMaxMeses: 24,
    matrizIdadeMeses: 36,
    pesoTerminadoKg: 500,
    pesoTerminadoFemeaKg: 440,
    pesoSemPesagemKg: 450,
  },
};

/** O que um cadastro novo grava enquanto a fazenda só cria bovinos de corte. Edição não reenvia a espécie. */
export const ESPECIE_DO_CADASTRO: { especie_id: EspecieId; aptidao_id: string } = {
  especie_id: 'bovino',
  aptidao_id: 'corte',
};

/** O que o cadastro novo grava na criação aberta. A finalidade de criação das outras espécies entra com cada uma. */
export const cadastroDaEspecie = (
  especieId?: string | null
): { especie_id: string; aptidao_id?: string } =>
  !especieId || especieId === ESPECIE_DO_CADASTRO.especie_id
    ? ESPECIE_DO_CADASTRO
    : { especie_id: especieId };

/** Regras da espécie, ou null quando ela não existe: quem chama decide, nunca trata como boi. */
export const regrasDaEspecie = (especieId?: string | null): RegrasDaEspecie | null =>
  especieId && Object.prototype.hasOwnProperty.call(REGRAS_POR_ESPECIE, especieId)
    ? REGRAS_POR_ESPECIE[especieId as EspecieId]
    : null;

/**
 * Regras do animal que a tela leu. Sem a espécie (dado guardado no aparelho antes de ela existir) vale a do
 * cadastro; espécie que esta versão não conhece dá null.
 */
export const regrasDoAnimal = (especieId?: string | null): RegrasDaEspecie | null =>
  regrasDaEspecie(especieId || ESPECIE_DO_CADASTRO.especie_id);

/** false também para a espécie que esta versão não conhece: ela nunca entra em conta de arroba. */
export const vendePorArroba = (especieId?: string | null): boolean =>
  regrasDoAnimal(especieId)?.vendePorArroba ?? false;

/** Arrobas de uma carcaça (kg), ou null quando a espécie não é vendida por arroba. */
export const arrobasDeCarcaca = (carcacaKg: number, especieId?: string | null): number | null =>
  vendePorArroba(especieId) ? carcacaKg / KG_POR_ARROBA : null;

/** "@ viva" (30 kg de peso vivo), ou null quando a espécie não é vendida por arroba. */
export const arrobasVivas = (pesoVivoKg: number, especieId?: string | null): number | null =>
  vendePorArroba(especieId) ? pesoVivoKg / KG_VIVO_POR_ARROBA : null;

/** Rendimento de carcaça (%): o configurado na fazenda é do gado; as outras espécies usam o da tabela. */
export const rendimentoDaEspecie = (daFazendaPct: number, especieId?: string | null): number =>
  usaMetasDoGado(especieId)
    ? daFazendaPct
    : (regrasDoAnimal(especieId)?.rendimentoPadraoPct ?? daFazendaPct);

/**
 * Filtro de espécie das médias da fazenda. Sem espécie escolhida o parâmetro nem é enviado: a função soma todas,
 * e a tela funciona também no banco que ainda não o conhece.
 */
export const filtroDeEspecie = (especieId?: unknown): { p_especie?: string } =>
  typeof especieId === 'string' && especieId ? { p_especie: especieId } : {};

/** Só o que é da criação aberta. Sem criação escolhida a consulta segue como está: a fazenda só tem gado. */
export const soDaEspecie = <Q>(consulta: Q, especieId?: unknown, coluna = 'especie_id'): Q =>
  typeof especieId === 'string' && especieId
    ? // eslint-disable-next-line @typescript-eslint/no-explicit-any
      (consulta as any).eq(coluna, especieId)
    : consulta;

/** O mesmo filtro para lista já lida. Dado guardado no aparelho antes de a espécie existir continua na lista. */
export const daMesmaEspecie =
  (especieId?: string | null) =>
  (item: { especie_id?: string | null }): boolean =>
    !especieId || !item.especie_id || item.especie_id === especieId;

/** Gestação média por raça em cada espécie. */
export const RACAS_POR_ESPECIE: Record<EspecieId, { raca: string; dias: number }[]> = {
  bovino: RACAS_GESTACAO,
};

/**
 * Dias de gestação: valor editado pela fazenda > referência da raça > padrão da espécie (igual a fn_dias_gestacao).
 * Espécie desconhecida dá null: sem previsão, em vez de contar gestação de vaca.
 */
export function diasGestacaoPorRaca(
  raca?: string | null,
  overrides?: Record<string, number | string> | null,
  especieId?: string | null
): number | null {
  const especie = especieId || ESPECIE_DO_CADASTRO.especie_id;
  const regra = regrasDaEspecie(especie);
  if (!regra) {
    return null;
  }
  if (raca) {
    const alvo = semAcento(raca);
    for (const [k, v] of Object.entries(overrides ?? {})) {
      const n = Number(v);
      if (semAcento(k) === alvo && n >= regra.gestacaoMinDias && n <= regra.gestacaoMaxDias) {
        return n;
      }
    }
    const ref = RACAS_POR_ESPECIE[especie as EspecieId].find((r) => semAcento(r.raca) === alvo);
    if (ref) {
      return ref.dias;
    }
  }
  return regra.gestacaoPadraoDias;
}

export type PapelNoRebanho =
  | 'cria_macho'
  | 'cria_femea'
  | 'jovem_inteiro'
  | 'jovem_castrado'
  | 'jovem_femea'
  | 'matriz'
  | 'reprodutor'
  | 'terminado'
  | 'magro'
  | 'adulto';

export interface CategoriaDaEspecie {
  papel: PapelNoRebanho;
  nome: string;
  /** Acha também o que foi digitado parecido (Vaca de descarte). Mesma expressão do banco. */
  reconhece: string;
  uaSemPesagem: number;
  /** Faixa aceita na pesagem; sem ela vale a da espécie. */
  pesoKg?: { min: number; max: number };
}

/** Nome que cada espécie dá a cada papel no rebanho. Igual a `especies_categorias`; a faixa de pesagem só existe aqui. */
export const CATEGORIAS_POR_ESPECIE: Record<EspecieId, CategoriaDaEspecie[]> = {
  bovino: [
    {
      papel: 'cria_macho',
      nome: 'Bezerro',
      reconhece: '^bezerr',
      uaSemPesagem: 0.3,
      pesoKg: { min: 20, max: 300 },
    },
    {
      papel: 'cria_femea',
      nome: 'Bezerra',
      reconhece: '^bezerr',
      uaSemPesagem: 0.3,
      pesoKg: { min: 20, max: 280 },
    },
    {
      papel: 'jovem_inteiro',
      nome: 'Garrote',
      reconhece: '^garrote',
      uaSemPesagem: 0.6,
      pesoKg: { min: 80, max: 480 },
    },
    {
      papel: 'jovem_castrado',
      nome: 'Novilho',
      reconhece: '^novilh',
      uaSemPesagem: 0.6,
      pesoKg: { min: 150, max: 550 },
    },
    {
      papel: 'jovem_femea',
      nome: 'Novilha',
      reconhece: '^novilh',
      uaSemPesagem: 0.6,
      pesoKg: { min: 80, max: 420 },
    },
    {
      papel: 'matriz',
      nome: 'Vaca',
      reconhece: '^(vaca|matriz)',
      uaSemPesagem: 1,
      pesoKg: { min: 200, max: 750 },
    },
    {
      papel: 'reprodutor',
      nome: 'Touro',
      reconhece: '^touro',
      uaSemPesagem: 1.25,
      pesoKg: { min: 200, max: 900 },
    },
    { papel: 'terminado', nome: 'Boi Gordo', reconhece: '^boi gordo', uaSemPesagem: 1 },
    { papel: 'magro', nome: 'Boi Magro', reconhece: '^boi magro', uaSemPesagem: 1 },
    {
      papel: 'adulto',
      nome: 'Boi',
      reconhece: '^boi$',
      uaSemPesagem: 1,
      pesoKg: { min: 200, max: 900 },
    },
  ],
};

/** Meta de peso (kg) por raça e sexo. Igual às colunas de `especies_racas`; sem a raça vale a da espécie. */
export const METAS_POR_RACA: Record<EspecieId, Record<string, { macho: number; femea: number }>> = {
  bovino: {
    Nelore: { macho: 480, femea: 420 },
    Brangus: { macho: 510, femea: 450 },
    Angus: { macho: 520, femea: 460 },
    Brahman: { macho: 500, femea: 430 },
    Simental: { macho: 540, femea: 470 },
    Limousin: { macho: 530, femea: 460 },
    Hereford: { macho: 510, femea: 450 },
    Gir: { macho: 470, femea: 400 },
    Guzerá: { macho: 480, femea: 410 },
    Girolando: { macho: 450, femea: 380 },
  },
};

/** Peso do boi gordo e idade de vaca das Configurações são do gado; as outras espécies usam o padrão da tabela. */
export const usaMetasDoGado = (especieId?: string | null): boolean =>
  (especieId || ESPECIE_DO_CADASTRO.especie_id) === 'bovino';

/** Categorias da espécie; lista vazia quando ela não existe. */
export const categoriasDaEspecie = (especieId?: string | null): CategoriaDaEspecie[] => {
  const especie = especieId || ESPECIE_DO_CADASTRO.especie_id;
  return regrasDaEspecie(especie) ? CATEGORIAS_POR_ESPECIE[especie as EspecieId] : [];
};

export const nomeDaCategoria = (papel: PapelNoRebanho, especieId?: string | null): string | null =>
  categoriasDaEspecie(especieId).find((c) => c.papel === papel)?.nome ?? null;

/**
 * UA de um animal pelo peso vivo; sem peso, pela categoria (igual a fn_ua_sem_pesagem) ou pelo peso presumido da
 * espécie. Uma UA vale 450 kg para todas: é o que permite somar espécies no mesmo pasto.
 */
export function uaFromPeso(
  peso: unknown,
  categoria?: string | null,
  especieId?: string | null
): number {
  const p = typeof peso === 'number' ? peso : parseFloat(String(peso ?? ''));
  if (Number.isFinite(p) && p > 0) {
    return p / UA_KG;
  }
  const achada = categoriasDaEspecie(especieId).find((c) =>
    new RegExp(c.reconhece, 'i').test(categoria || '')
  );
  return achada?.uaSemPesagem ?? (regrasDoAnimal(especieId)?.pesoSemPesagemKg ?? UA_KG) / UA_KG;
}
