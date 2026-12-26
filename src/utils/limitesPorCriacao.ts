import { MODULO_HARAS } from './haras';

/**
 * Limite do plano por criação, no painel do administrador. O gado continua em saas_plans.animals_limit; as outras
 * ficam em saas_plan_limites_criacao, e quem não tem linha lá não está incluída no plano.
 * Mesma lista da tabela criacoes_limite: mudou aqui, mude lá em migration nova (a trava está no teste).
 */
export const CRIACOES_DO_LIMITE = [
  { id: 'bovinos', nome: 'Bovinos' },
  { id: 'bufalos', nome: 'Búfalos' },
  { id: 'tropa', nome: 'Tropa' },
  { id: 'ovinos_caprinos', nome: 'Ovinos e caprinos' },
  { id: 'haras', nome: 'Haras' },
] as const;

export const CRIACOES_ALEM_DO_GADO = CRIACOES_DO_LIMITE.filter((c) => c.id !== 'bovinos');

export const nomeDaCriacao = (id?: string | null): string =>
  CRIACOES_DO_LIMITE.find((c) => c.id === (id || 'bovinos'))?.nome ?? String(id);

export type Situacao = 'fora' | 'limite' | 'livre';
export interface CampoDoLimite {
  situacao: Situacao;
  limite: string;
}
export type LimitesDoPlano = Record<string, CampoDoLimite>;

export interface LinhaDeLimite {
  criacao: string;
  limite: number | null;
  sem_limite: boolean;
}

export const lerLimitesDoPlano = (linhas?: LinhaDeLimite[] | null): LimitesDoPlano =>
  Object.fromEntries(
    CRIACOES_ALEM_DO_GADO.map(({ id }) => {
      const l = linhas?.find((x) => x.criacao === id);
      return [
        id,
        {
          situacao: !l ? 'fora' : l.sem_limite ? 'livre' : 'limite',
          limite: l?.limite ? String(l.limite) : '',
        },
      ];
    })
  );

/** Linhas a gravar, ou a criação que ficou sem número. */
export function gravarLimitesDoPlano(
  campos: LimitesDoPlano
): { linhas: LinhaDeLimite[]; foraDoPlano: string[] } | { falta: string } {
  const linhas: LinhaDeLimite[] = [];
  const foraDoPlano: string[] = [];
  for (const { id, nome } of CRIACOES_ALEM_DO_GADO) {
    const c = campos[id];
    if (!c || c.situacao === 'fora') {
      foraDoPlano.push(id);
    } else if (c.situacao === 'livre') {
      linhas.push({ criacao: id, limite: null, sem_limite: true });
    } else {
      const limite = Math.trunc(Number(c.limite));
      if (!(limite > 0)) {
        return { falta: nome };
      }
      linhas.push({ criacao: id, limite, sem_limite: false });
    }
  }
  return { linhas, foraDoPlano };
}

const n = (v: number) => v.toLocaleString('pt-BR');

/** Um texto por criação: "Búfalos: 500", "Tropa: sem limite". Vazio quando o plano só inclui gado. */
export const textoDosLimites = (linhas?: LinhaDeLimite[] | null): string[] =>
  CRIACOES_ALEM_DO_GADO.flatMap(({ id, nome }) => {
    const l = linhas?.find((x) => x.criacao === id);
    return l ? [`${nome}: ${l.sem_limite ? 'sem limite' : n(Number(l.limite))}`] : [];
  });

/** Uso do cliente. Só com gado: "507 animais"; com mais criações, uma por uma. */
export function textoDoUso(total: number, criacoes?: Record<string, number> | null): string {
  const usadas = CRIACOES_DO_LIMITE.filter(({ id }) => Number(criacoes?.[id]) > 0);
  if (usadas.length === 0 || (usadas.length === 1 && usadas[0].id === 'bovinos')) {
    return `${n(total)} ${total === 1 ? 'animal' : 'animais'}`;
  }
  return usadas.map(({ id, nome }) => `${nome}: ${n(Number(criacoes?.[id]))}`).join(' · ');
}

/** Chaves que o formulário do adicional controla. As outras ficam como estavam. */
const DO_FORMULARIO = [
  'users',
  'animals',
  'storage_gb',
  'module_id',
  'combo_modules',
  'original_price',
  'eligible_plans',
  'criacao',
];

export interface FormDoAdicional {
  type: string;
  addition_value: string;
  combo_modules: string[];
  original_price: string;
  eligible_plans: string[];
  criacao: string;
  /** Cavalos de criação incluídos no módulo Haras. */
  animais_do_haras?: string;
}

/** Metadados do adicional. Editar não apaga o que a tela não mostra; pacote de gado segue sem marca, como sempre. */
export function metadadosDoAdicional(
  f: FormDoAdicional,
  anterior?: Record<string, unknown> | null
): Record<string, unknown> {
  const m: Record<string, unknown> = Object.fromEntries(
    Object.entries(anterior ?? {}).filter(([k]) => !DO_FORMULARIO.includes(k))
  );
  if (['users', 'animals', 'storage_gb'].includes(f.type) && f.addition_value) {
    m[f.type] = parseInt(f.addition_value, 10);
  } else if (f.type === 'module' && f.addition_value) {
    m.module_id = f.addition_value;
    if (f.addition_value === MODULO_HARAS && Number(f.animais_do_haras) > 0) {
      m.animals = parseInt(String(f.animais_do_haras), 10);
      m.criacao = 'haras';
    }
  } else if (f.type === 'combo' && f.combo_modules.length > 0) {
    m.combo_modules = f.combo_modules;
  }
  if (f.type === 'animals' && f.criacao && f.criacao !== 'bovinos') {
    m.criacao = f.criacao;
  }
  if (parseFloat(f.original_price) > 0) {
    m.original_price = parseFloat(f.original_price);
  }
  if (f.eligible_plans.length > 0) {
    m.eligible_plans = f.eligible_plans;
  }
  return m;
}
