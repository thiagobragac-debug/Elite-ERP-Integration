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

/** "12 anos", "5 meses", "Menos de 1 mês". */
export const idadeEmTexto = (meses: number): string => {
  const anos = Math.floor(meses / 12);
  if (anos >= 1) {
    return anos === 1 ? '1 ano' : `${anos} anos`;
  }
  if (meses < 1) {
    return 'Menos de 1 mês';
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
  cobertura_metodo: string | null;
  /** De onde conta a prenhez: a ovulação, a cobertura ou, na receptora, a idade do embrião. */
  dia_zero: string | null;
  garanhao_id: string | null;
  garanhao_nome: string | null;
  cria_muar: boolean;
  passo: 'inseminar' | 'controlar' | 'coletar' | 'ultrassom' | 'receptora' | null;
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

/** Doses de um garanhão num depósito. */
export interface SemenEmEstoque {
  produto_id: string;
  nome: string;
  garanhao_id: string | null;
  garanhao_nome: string | null;
  deposito_id: string;
  deposito: string;
  doses: number;
}

export interface Acompanhamento {
  eguas: EguaAcompanhada[];
  garanhoes: GaranhaoDoHaras[];
  /** Falta na lista guardada no celular antes desta versão. */
  semens?: SemenEmEstoque[];
}

export interface EguaPrenhe {
  id: string;
  nome: string;
  brinco: string;
  raca: string | null;
  papel: PapelNoPlantel;
  garanhao_nome: string | null;
  /** Na receptora: o código do embrião e a doadora. */
  embriao: string | null;
  doadora_nome: string | null;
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
  acao: 'inseminar' | 'controlar' | 'coletar' | 'ultrassom';
  /** Entra em "para hoje": é hoje ou já passou. */
  paraHoje: boolean;
}

const NOME_DO_PASSO = {
  inseminar: 'Inseminar',
  controlar: 'Controlar',
  coletar: 'Coletar',
  ultrassom: 'Ultrassom',
};
/** Doadora que passou do dia da coleta vira égua coberta: ultrassom no 14º dia. */
const DIAS_ATE_O_ULTRASSOM = 14;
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
  if (passo === 'coletar') {
    if (e.passo_ate && hoje <= e.passo_ate && hoje >= data) {
      return {
        texto: hoje === e.passo_ate ? 'Coletar hoje' : `Coletar até ${diaCurto(e.passo_ate, hoje)}`,
        tom: 'warning',
        acao: 'coletar',
        paraHoje: true,
      };
    }
    if (e.passo_ate && hoje > e.passo_ate) {
      passo = 'ultrassom';
      data = somarDiasData(e.ovulacao ?? data, DIAS_ATE_O_ULTRASSOM);
    }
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
  /** De onde saiu o sêmen: '' ainda não disse; FRESCO; ou a chave de `chaveDoSemen`. */
  semen: string;
  doses: string;
}

export const FRESCO = 'fresco';
export const chaveDoSemen = (s: SemenEmEstoque): string => `${s.produto_id}|${s.deposito_id}`;

/** As doses guardadas que servem para o garanhão escolhido. Sêmen sem garanhão no cadastro serve para qualquer um. */
export const semensDoGaranhao = (
  semens: SemenEmEstoque[] | undefined,
  c: Pick<DadosDoControle, 'garanhaoId' | 'garanhaoNome'>
): SemenEmEstoque[] => {
  const nome = c.garanhaoNome.trim().toLowerCase();
  return nome
    ? (semens ?? []).filter(
        (s) =>
          !s.garanhao_nome ||
          (s.garanhao_id && c.garanhaoId
            ? s.garanhao_id === c.garanhaoId
            : s.garanhao_nome.toLowerCase() === nome)
      )
    : [];
};

/** O que falta para gravar, ou null. As mesmas regras de haras_controle_salvar: sem sinal, o servidor só recusaria depois. */
export const erroDoControle = (c: DadosDoControle, semens?: SemenEmEstoque[]): string | null => {
  const mm = c.foliculo ? Number(c.foliculo) : null;
  if (mm !== null && !(mm >= FOLICULO_MIN && mm <= FOLICULO_MAX)) {
    return `Confira o folículo: de ${FOLICULO_MIN} a ${FOLICULO_MAX} mm.`;
  }
  if (cobriuAgora(c.feito) && !c.garanhaoNome.trim()) {
    return 'Escolha o garanhão da cobertura.';
  }
  const guardados = c.feito === 'inseminou' ? semensDoGaranhao(semens, c) : [];
  if (guardados.length > 0) {
    const usado = guardados.find((s) => chaveDoSemen(s) === c.semen);
    if (!usado && c.semen !== FRESCO) {
      return 'Informe de onde saiu o sêmen: fresco ou do estoque.';
    }
    if (usado && !(Number(c.doses) >= 1 && Number(c.doses) <= usado.doses)) {
      return `Confira as doses: há ${usado.doses.toLocaleString('pt-BR')} em ${usado.deposito}.`;
    }
  }
  return mm === null && !c.edema && !c.ovulou && c.feito === 'nada'
    ? 'Informe o folículo, o útero, a ovulação ou o que foi feito.'
    : null;
};

// ─── Embriões ────────────────────────────────────────────────────────────────

export type SituacaoDoEmbriao =
  | 'sem_embriao'
  | 'disponivel'
  | 'congelado'
  | 'descartado'
  | 'aguardando'
  | 'confirmada'
  | 'vazia'
  | 'perdida'
  | 'nasceu';

/** Meses do calendário; 31/08 mais 6 meses dá o último dia de fevereiro, como no banco. */
export const somarMesesData = (dia: string, meses: number): string => {
  const [a, m, d] = dia.split('-').map(Number);
  const ultimo = new Date(Date.UTC(a, m + meses, 0));
  ultimo.setUTCDate(Math.min(d, ultimo.getUTCDate()));
  return ultimo.toISOString().slice(0, 10);
};

export type ModoDaCompra = 'congelado' | 'fresco' | 'receptora';

/** De onde veio o embrião comprado. O valor só chega para quem vê o Financeiro. */
export interface CompraDoEmbriao {
  id: string;
  modo: ModoDaCompra;
  comprado_em: string;
  fornecedor: string | null;
  raca: string;
  guardado_em: string | null;
  cobertura_em: string | null;
  nota_nome: string | null;
  nota_caminho: string | null;
  laudo_nome: string | null;
  laudo_caminho: string | null;
  valor: number | null;
}

/** Uma linha por embrião; a coleta sem embrião também aparece, com `id` e `codigo` vazios. */
export interface EmbriaoDaEstacao {
  id: string | null;
  /** Vazio no embrião comprado. */
  coleta_id: string | null;
  codigo: string | null;
  /** Vazio quando a receptora já chegou prenhe. */
  coletado_em: string | null;
  coleta_vet: string | null;
  /** Vazio na doadora de fora: ela não é animal do plantel. */
  doadora_id: string | null;
  doadora_nome: string;
  doadora_registro: string | null;
  garanhao_nome: string;
  garanhao_registro: string | null;
  congelado_em: string | null;
  transferido_em: string | null;
  transferencia_vet: string | null;
  receptora_id: string | null;
  receptora_nome: string | null;
  receptora_registro: string | null;
  /** Dia do primeiro ultrassom da receptora. */
  ultrassom_em: string | null;
  parto_previsto: string | null;
  situacao: SituacaoDoEmbriao;
  compra?: CompraDoEmbriao | null;
}

/** Embrião que não virou potro: o valor pago por ele é perda da reprodução. */
export const embriaoPerdido = (e: Pick<EmbriaoDaEstacao, 'situacao'>): boolean =>
  ['descartado', 'vazia', 'perdida'].includes(e.situacao);

export interface Receptora {
  id: string;
  nome: string;
  data_nascimento: string | null;
  prenhe: boolean;
  ovulacao: string | null;
  cobertura_data: string | null;
}

export interface EmbrioesDoHaras {
  embrioes: EmbriaoDaEstacao[];
  receptoras: Receptora[];
  resumo: {
    coletas: number;
    com_embriao: number;
    transferidos: number;
    congelados: number;
    examinados: number;
    confirmados: number;
  };
  serie: { mes: string; coletas: number }[];
}

export const paraTransferir = (e: Pick<EmbriaoDaEstacao, 'situacao'>): boolean =>
  e.situacao === 'disponivel' || e.situacao === 'congelado';

export const seloDoEmbriao = (
  e: Pick<EmbriaoDaEstacao, 'situacao' | 'ultrassom_em'>,
  hoje: string
): { texto: string; tom: PassoDaEgua['tom'] } => {
  switch (e.situacao) {
    case 'sem_embriao':
      return { texto: 'Sem embrião', tom: 'neutral' };
    case 'disponivel':
      return { texto: 'A transferir', tom: 'warning' };
    case 'congelado':
      return { texto: 'Congelado', tom: 'info' };
    case 'descartado':
      return { texto: 'Descartado', tom: 'neutral' };
    case 'confirmada':
      return { texto: 'Confirmada', tom: 'active' };
    case 'nasceu':
      return { texto: 'Nasceu', tom: 'active' };
    case 'vazia':
      return { texto: 'Vazia', tom: 'danger' };
    case 'perdida':
      return { texto: 'Perdida', tom: 'danger' };
    default:
      return e.ultrassom_em
        ? {
            texto: `Ultrassom ${quando(e.ultrassom_em, hoje)}`,
            tom: e.ultrassom_em < hoje ? 'danger' : e.ultrassom_em === hoje ? 'warning' : 'info',
          }
        : { texto: 'Aguarda ultrassom', tom: 'info' };
  }
};

const MESES_DA_RECEPTORA = 30;
const PRONTA_DE = 4;
const PRONTA_ATE = 8;

const mesesNoDia = (nascimento: string, dia: string): number => {
  const [a1, m1, d1] = nascimento.split('-').map(Number);
  const [a2, m2, d2] = dia.split('-').map(Number);
  return (a2 - a1) * 12 + (m2 - m1) - (d2 < d1 ? 1 : 0);
};
const dias = (n: number) => `${n} ${n === 1 ? 'dia' : 'dias'}`;

export interface AptidaoDaReceptora {
  /** 'pronta'; 'aviso' pode transferir confirmando; 'nao' não recebe. */
  nivel: 'pronta' | 'aviso' | 'nao';
  selo: string;
  /** "7 anos · ovulou há 6 dias" */
  detalhe: string;
}

/** A receptora serve neste dia? As mesmas regras de haras_embriao_transferir. */
export const aptidaoDaReceptora = (r: Receptora, dia: string): AptidaoDaReceptora => {
  const meses = r.data_nascimento ? mesesNoDia(r.data_nascimento, dia) : null;
  const desde = r.ovulacao ? diasEntre(r.ovulacao, dia) : null;
  const detalhe = [
    meses !== null && idadeEmTexto(meses),
    r.prenhe
      ? 'prenhe'
      : r.cobertura_data
        ? 'espera o ultrassom'
        : desde === null
          ? 'sem ovulação lançada'
          : desde < 0
            ? 'ovulou depois deste dia'
            : desde === 0
              ? 'ovulou neste dia'
              : `ovulou há ${dias(desde)}`,
  ]
    .filter(Boolean)
    .join(' · ');
  if (r.prenhe || r.cobertura_data) {
    return { nivel: 'nao', selo: r.prenhe ? 'Prenhe' : 'Ocupada', detalhe };
  }
  if (meses !== null && meses < MESES_DA_RECEPTORA) {
    return { nivel: 'aviso', selo: `Menos de ${MESES_DA_RECEPTORA} meses`, detalhe };
  }
  if (desde === null) {
    return { nivel: 'aviso', selo: 'Sem ovulação', detalhe };
  }
  if (desde < PRONTA_DE) {
    const faltam = PRONTA_DE - Math.max(desde, 0);
    return {
      nivel: 'aviso',
      selo: `${faltam === 1 ? 'Falta' : 'Faltam'} ${dias(faltam)}`,
      detalhe,
    };
  }
  return desde > PRONTA_ATE
    ? { nivel: 'aviso', selo: 'Passou do dia', detalhe }
    : { nivel: 'pronta', selo: 'Indicada', detalhe };
};

// ─── Sêmen ───────────────────────────────────────────────────────────────────

export interface SemenDoHaras {
  id: string;
  nome: string;
  estocavel: boolean;
  garanhao_id: string | null;
  garanhao_nome: string | null;
  doses: number;
  depositos: { id: string; nome: string; doses: number }[];
  /** Inseminações na estação, quantas já têm resultado e quantas deram prenhez ou embrião. */
  usos: number;
  com_resultado: number;
  acertos: number;
}

/** O servidor pede confirmação começando a mensagem assim; o resto é o texto para a pessoa. */
export const avisoParaConfirmar = (mensagem: string): string | null =>
  mensagem.match(/CONFIRMAR: ([\s\S]*)$/)?.[1] ?? null;
