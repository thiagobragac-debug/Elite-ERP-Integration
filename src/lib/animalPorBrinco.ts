import { supabase } from './supabase';
import { STATUS_SEM_PESAGEM } from '../utils/zootecnia';

/**
 * Acha o animal pelo brinco. O brinco volta a ser usado depois que o animal sai, e fazendas
 * diferentes podem repetir o número: pegar "o primeiro que vier" ligava o lançamento ao animal
 * vendido ou ao da outra fazenda. Aqui o vivo e o da fazenda em uso vêm antes; empate não é escolhido.
 */
export interface AnimalAchado {
  id: string;
  brinco: string;
  sexo?: string | null;
  status?: string | null;
  fazenda_id?: string | null;
  data_nascimento?: string | null;
}

export type ResultadoBrinco<T extends AnimalAchado = AnimalAchado> =
  | { tipo: 'achado'; animal: T }
  | { tipo: 'nenhum' }
  | { tipo: 'ambiguo'; quantos: number };

const vivo = (a: AnimalAchado) => !STATUS_SEM_PESAGEM.includes(String(a.status ?? ''));

export function escolherPorBrinco<T extends AnimalAchado>(
  candidatos: T[],
  {
    fazendaId,
    sexo,
    soVivos,
  }: { fazendaId?: string | null; sexo?: 'M' | 'F'; soVivos?: boolean } = {}
): ResultadoBrinco<T> {
  let grupo = candidatos.filter((a) => (!sexo || a.sexo === sexo) && (!soVivos || vivo(a)));
  for (const criterio of [
    vivo,
    (a: AnimalAchado) => !!fazendaId && a.fazenda_id === fazendaId,
  ] as const) {
    const melhores = grupo.filter(criterio);
    if (melhores.length > 0) {
      grupo = melhores;
    }
  }
  if (grupo.length === 0) {
    return { tipo: 'nenhum' };
  }
  return grupo.length === 1
    ? { tipo: 'achado', animal: grupo[0] }
    : { tipo: 'ambiguo', quantos: grupo.length };
}

/** Valor entre aspas para o filtro `or()`: brinco com vírgula ou parêntese quebrava a busca. */
export const valorNoFiltro = (v: string): string => `"${v.replace(/(["\\])/g, '\\$1')}"`;

/** Filtro que aceita brinco visual ou eletrônico, como digitado ou sem os espaços do bastão. */
export const filtroDoBrinco = (lido: string): string => {
  const texto = lido.trim();
  const junto = texto.replace(/\s+/g, '');
  return [
    ...[...new Set([texto, junto])].map((b) => `brinco.eq.${valorNoFiltro(b)}`),
    `brinco_eletronico.eq.${valorNoFiltro(junto)}`,
  ].join(',');
};

export async function buscarAnimalPorBrinco(
  brinco: string,
  opcoes: {
    tenantId: string;
    fazendaId?: string | null;
    sexo?: 'M' | 'F';
    soVivos?: boolean;
  }
): Promise<ResultadoBrinco> {
  const b = brinco.trim();
  if (!b) {
    return { tipo: 'nenhum' };
  }
  const { data, error } = await supabase
    .from('animais')
    .select('id, brinco, sexo, status, fazenda_id, data_nascimento')
    .eq('tenant_id', opcoes.tenantId)
    .eq('brinco', b)
    .is('deleted_at', null)
    .limit(20);
  if (error) {
    throw error;
  }
  return escolherPorBrinco((data ?? []) as AnimalAchado[], opcoes);
}

/** Frase para quando o brinco não leva a um animal só. */
export const avisoDoBrinco = (
  brinco: string,
  r: ResultadoBrinco,
  quem = 'Animal'
): string | null =>
  r.tipo === 'achado'
    ? null
    : r.tipo === 'nenhum'
      ? `${quem} com brinco ${brinco} não encontrado.`
      : `Há ${r.quantos} animais com o brinco ${brinco}. Abra a ficha do animal certo ou corrija o brinco repetido.`;
