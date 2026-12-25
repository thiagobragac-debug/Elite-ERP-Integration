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
