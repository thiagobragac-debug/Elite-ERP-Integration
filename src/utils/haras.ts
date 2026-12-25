import { somarDiasData } from './date';

/** Nome do módulo no plano e no adicional (metadata.module_id). Igual a fn_haras_ativo, no banco. */
export const MODULO_HARAS = 'Haras';

export type UsoDoCavalo = 'lida' | 'criacao';

export const NOME_DO_USO: Record<UsoDoCavalo, string> = { lida: 'Lida', criacao: 'Criação' };

interface ContaComPlano {
  plano?: string | null;
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  plan_details?: any;
}

/**
 * A conta contratou o Haras? É pago à parte: plano sem lista de módulos, ou marcado como "sem restrição", NÃO inclui.
 */
export const harasContratado = (conta?: ContaComPlano | null): boolean => {
  const { modulos_adicionais: adicionais, modules } = conta?.plan_details ?? {};
  return [adicionais, modules].some((m) => Array.isArray(m) && m.includes(MODULO_HARAS));
};

/** Vazio = ainda não separado, e vale como Lida (igual ao banco). */
export const usoDoCavalo = (uso?: string | null): UsoDoCavalo =>
  uso === 'criacao' ? 'criacao' : 'lida';

/** Sugestão do primeiro acesso: quem está em reprodução, ou não tem função e já tem registro, vai para a Criação. */
export const usoSugerido = (a: {
  haras_uso?: string | null;
  funcao?: string | null;
  registro_associacao?: string | null;
}): UsoDoCavalo => {
  if (a.haras_uso) {
    return usoDoCavalo(a.haras_uso);
  }
  return a.funcao === 'Reprodução' || (!a.funcao && !!a.registro_associacao) ? 'criacao' : 'lida';
};

/** Papel no plantel. Lida e potro saem sozinhos; "outro" é o castrado ou o muar que ficou na Criação. */
export type PapelNoPlantel =
  | 'garanhao'
  | 'doadora'
  | 'matriz'
  | 'receptora'
  | 'potro'
  | 'lida'
  | 'outro';

const MESES_DE_POTRO = 36;

export const nomeDoPapel = (papel: PapelNoPlantel, sexo?: string | null): string =>
  ({
    garanhao: 'Garanhão',
    doadora: 'Doadora',
    matriz: 'Matriz',
    receptora: 'Receptora',
    potro: sexo === 'F' ? 'Potra' : 'Potro',
    lida: 'Lida',
    outro: 'Sem reprodução',
  })[papel];

/** Só o que a pessoa pode escolher: o resto o sistema decide pela idade e pelo sexo. */
const PAPEIS_POR_SEXO: Record<string, PapelNoPlantel[]> = {
  M: ['garanhao'],
  F: ['matriz', 'doadora', 'receptora'],
};

/** Os papéis que cabem no animal. Castrado não tem nenhum: fica no automático. */
export const papeisPossiveis = (a: {
  sexo?: string | null;
  castrado?: boolean | null;
}): PapelNoPlantel[] => (a.sexo === 'M' && a.castrado ? [] : (PAPEIS_POR_SEXO[a.sexo ?? ''] ?? []));

/** Igual a fn_haras_papel, no banco. */
export const papelDoCavalo = (
  a: {
    haras_uso?: string | null;
    haras_papel?: string | null;
    sexo?: string | null;
    castrado?: boolean | null;
    data_nascimento?: string | null;
    categoria?: string | null;
    tipo_id?: string | null;
  },
  idadeEmMeses: number
): PapelNoPlantel => {
  if (usoDoCavalo(a.haras_uso) === 'lida') {
    return 'lida';
  }
  if (a.haras_papel) {
    return a.haras_papel as PapelNoPlantel;
  }
  if (a.data_nascimento ? idadeEmMeses < MESES_DE_POTRO : /^potr/i.test(a.categoria ?? '')) {
    return 'potro';
  }
  if (a.tipo_id === 'muar') {
    return 'outro';
  }
  if (a.sexo === 'F') {
    return 'matriz';
  }
  return a.sexo === 'M' && !a.castrado ? 'garanhao' : 'outro';
};

/** Situação da égua na lista: a de sempre da reprodução, com as palavras do haras. */
export const SITUACAO_DA_EGUA: Record<string, { texto: string; tom: string }> = {
  PRENHA: { texto: 'Prenhe', tom: 'info' },
  COBERTA: { texto: 'Coberta', tom: 'warning' },
  PARIDA: { texto: 'Parida', tom: 'active' },
  VAZIA: { texto: 'Vazia', tom: 'neutral' },
};

/** "12 anos", "5 meses". */
export const idadeEmTexto = (meses: number): string => {
  const anos = Math.floor(meses / 12);
  if (anos >= 1) {
    return anos === 1 ? '1 ano' : `${anos} anos`;
  }
  return meses === 1 ? '1 mês' : `${meses} meses`;
};

// ─── Reprodução ──────────────────────────────────────────────────────────────

export type EdemaDoUtero = 'nao' | 'leve' | 'forte';
export type FeitoNoControle = 'nada' | 'induziu' | 'inseminou' | 'cobriu';

/** Uma égua vazia ou coberta, como haras_acompanhamento devolve. */
export interface EguaAcompanhada {
  id: string;
  nome: string;
  brinco: string;
  chip: string | null;
  raca: string | null;
  tipo_id: string | null;
  fazenda_id: string | null;
  papel: PapelNoPlantel;
  controle_data: string | null;
  foliculo_mm: number | null;
  edema: EdemaDoUtero | null;
  ovulou: boolean | null;
  feito: FeitoNoControle | null;
  ovulacao: string | null;
  cobertura_data: string | null;
  garanhao_id: string | null;
  garanhao_nome: string | null;
  cria_muar: boolean;
  passo: 'inseminar' | 'controlar' | 'ultrassom' | 'receptora' | null;
  passo_data: string | null;
  passo_ate: string | null;
  /** false: sem controle recente, fica fora da lista até alguém voltar a controlar. */
  ativa: boolean;
}

export interface GaranhaoDoHaras {
  id: string;
  nome: string;
  tipo_id: string | null;
}

export interface Acompanhamento {
  eguas: EguaAcompanhada[];
  garanhoes: GaranhaoDoHaras[];
}

export interface EguaPrenhe {
  id: string;
  nome: string;
  brinco: string;
  raca: string | null;
  papel: PapelNoPlantel;
  garanhao_nome: string | null;
  cria_muar: boolean;
  ultimo_exame: string | null;
  gemeos: boolean;
  dia_zero: string | null;
  parto_previsto: string | null;
  passo: 'ultrassom' | 'parto';
  passo_data: string | null;
}

/** Dias corridos entre dois dias AAAA-MM-DD. */
export const diasEntre = (de: string, ate: string): number =>
  Math.round((Date.parse(`${ate}T12:00:00Z`) - Date.parse(`${de}T12:00:00Z`)) / 86_400_000);

/** "24/12". O ano só aparece quando não é o de hoje. */
export const diaCurto = (iso: string, hoje: string): string => {
  const [ano, mes, dia] = iso.split('-');
  const longe = Math.abs(diasEntre(hoje, iso)) > 180;
  return longe ? `${dia}/${mes}/${ano}` : `${dia}/${mes}`;
};

const quando = (data: string, hoje: string): string => {
  const faltam = diasEntre(hoje, data);
  if (faltam < 0) {
    return `desde ${diaCurto(data, hoje)}`;
  }
  return faltam === 0 ? 'hoje' : faltam === 1 ? 'amanhã' : diaCurto(data, hoje);
};

export interface PassoDaEgua {
  texto: string;
  tom: 'warning' | 'danger' | 'info' | 'active' | 'neutral';
  /** O que o botão da linha abre. */
  acao: 'inseminar' | 'controlar' | 'ultrassom';
  /** Entra em "para hoje": é hoje ou já passou. */
  paraHoje: boolean;
}

const NOME_DO_PASSO = { inseminar: 'Inseminar', controlar: 'Controlar', ultrassom: 'Ultrassom' };
/** Receptora que não recebeu embrião: o próximo cio vem daí. */
const DIAS_ATE_O_PROXIMO_CIO = 16;

/** O servidor manda o dia do próximo passo; "hoje" e "amanhã" saem aqui, para valer também na cópia sem sinal. */
export const passoDaEgua = (
  e: Pick<EguaAcompanhada, 'passo' | 'passo_data' | 'passo_ate' | 'ovulacao'>,
  hoje: string
): PassoDaEgua | null => {
  let { passo, passo_data: data } = e;
  if (!passo || !data) {
    return null;
  }
  if (passo === 'receptora') {
    if (hoje <= (e.passo_ate ?? data)) {
      return {
        texto:
          hoje < data
            ? `Pronta ${quando(data, hoje)}`
            : `Pronta até ${diaCurto(e.passo_ate ?? data, hoje)}`,
        tom: hoje < data ? 'neutral' : 'active',
        acao: 'controlar',
        paraHoje: false,
      };
    }
    passo = 'controlar';
    data = somarDiasData(e.ovulacao ?? data, DIAS_ATE_O_PROXIMO_CIO);
  }
  const faltam = diasEntre(hoje, data);
  return {
    texto: `${NOME_DO_PASSO[passo]} ${quando(data, hoje)}`,
    tom: faltam < 0 ? 'danger' : faltam === 0 ? 'warning' : faltam === 1 ? 'info' : 'neutral',
    acao: passo,
    paraHoje: faltam <= 0,
  };
};

const UTERO: Record<EdemaDoUtero, string> = {
  nao: 'útero sem edema',
  leve: 'útero com edema leve',
  forte: 'útero com edema forte',
};
export const NOME_DO_FEITO: Record<FeitoNoControle, string> = {
  nada: 'Nada',
  induziu: 'Induziu',
  inseminou: 'Inseminou',
  cobriu: 'Cobriu',
};

export interface AchadosDoControle {
  foliculo_mm: number | null;
  edema: EdemaDoUtero | null;
  ovulou: boolean | null;
  feito: FeitoNoControle | null;
}

/** "Folículo 41 mm" e, separado, o resto do que foi visto e feito. */
export const textoDoControle = (c: AchadosDoControle): { principal: string; resto: string[] } => {
  const partes = [
    c.ovulou && 'Ovulou',
    c.foliculo_mm && `Folículo ${c.foliculo_mm} mm`,
    c.edema && UTERO[c.edema],
    c.feito && c.feito !== 'nada' && NOME_DO_FEITO[c.feito].toLowerCase(),
  ].filter(Boolean) as string[];
  const [primeira = 'Sem anotação', ...resto] = partes;
  return { principal: primeira[0].toUpperCase() + primeira.slice(1), resto };
};

/** Próximo exame ou o parto da égua prenhe. */
export const passoDaPrenhez = (
  p: Pick<EguaPrenhe, 'passo' | 'passo_data'>,
  hoje: string
): Omit<PassoDaEgua, 'acao'> => {
  if (!p.passo_data) {
    return { texto: 'Sem data de parto', tom: 'neutral', paraHoje: false };
  }
  const faltam = diasEntre(hoje, p.passo_data);
  if (p.passo === 'parto') {
    return {
      texto:
        faltam < 0
          ? `Parto previsto para ${diaCurto(p.passo_data, hoje)}`
          : `Parto ${quando(p.passo_data, hoje)}`,
      tom: faltam < 0 ? 'danger' : faltam <= 30 ? 'warning' : 'neutral',
      paraHoje: faltam <= 0,
    };
  }
  return {
    texto: `Ultrassom ${quando(p.passo_data, hoje)}`,
    tom: faltam < 0 ? 'danger' : faltam === 0 ? 'warning' : 'info',
    paraHoje: faltam <= 0,
  };
};

export const FOLICULO_MIN = 5;
export const FOLICULO_MAX = 80;
export const cobriuAgora = (feito: FeitoNoControle): boolean =>
  feito === 'inseminou' || feito === 'cobriu';

export interface DadosDoControle {
  foliculo: string;
  edema: EdemaDoUtero | '';
  ovulou: boolean;
  feito: FeitoNoControle;
  garanhaoId: string;
  garanhaoNome: string;
}

/** O que falta para gravar, ou null. As mesmas regras de haras_controle_salvar: sem sinal, o servidor só recusaria depois. */
export const erroDoControle = (c: DadosDoControle): string | null => {
  const mm = c.foliculo ? Number(c.foliculo) : null;
  if (mm !== null && !(mm >= FOLICULO_MIN && mm <= FOLICULO_MAX)) {
    return `Confira o folículo: de ${FOLICULO_MIN} a ${FOLICULO_MAX} mm.`;
  }
  if (cobriuAgora(c.feito) && !c.garanhaoNome.trim()) {
    return 'Escolha o garanhão da cobertura.';
  }
  return mm === null && !c.edema && !c.ovulou && c.feito === 'nada'
    ? 'Informe o folículo, o útero, a ovulação ou o que foi feito.'
    : null;
};
