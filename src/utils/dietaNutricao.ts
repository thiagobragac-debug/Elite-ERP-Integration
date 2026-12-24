import { concordar } from '../lib/concordar';
// BOV-B-17 / BOV-B-18: avisos nutricionais da dieta, adaptação e depósito padrão do insumo.
// Nada aqui bloqueia o usuário: os limites são referências iniciais, editáveis por empresa, e as
// exigências por categoria NÃO vêm preenchidas (quem cadastra é a fazenda, com o seu nutricionista).

export interface LimitesDieta {
  /** Ureia na matéria seca total da dieta (%). null = não avisar. */
  ureiaMaxPctMs: number | null;
  /** FDN mínima (% MS). */
  fdnMinPctMs: number | null;
  /** Volumoso mínimo (% MS). */
  volumosoMinPctMs: number | null;
  /** Dias do início do confinamento em que se lembra da adaptação. */
  diasAdaptacao: number | null;
}

export const LIMITES_PADRAO: LimitesDieta = {
  ureiaMaxPctMs: 1,
  fdnMinPctMs: 20,
  volumosoMinPctMs: 10,
  diasAdaptacao: 14,
};

export interface ExigenciaNutricional {
  categoria: string;
  peso_min: number | null;
  peso_max: number | null;
  gmd_alvo: number | null;
  pb_min: number | null;
  ndt_min: number | null;
}

interface PassoAdaptacao {
  dieta_id: string;
  dias: number;
}

/** Dados extras guardados em `dietas.nutricao`. */
export interface NutricaoDieta {
  categoria?: string;
  peso_kg?: number | null;
  gmd_alvo?: number | null;
  fdn_pct_ms?: number | null;
  volumoso_pct_ms?: number | null;
  ureia_pct_ms?: number | null;
  adaptacao?: PassoAdaptacao[];
}

const numero = (v: unknown): number | null => {
  if (v === null || v === undefined || v === '') {
    return null;
  }
  const n = Number(String(v).replace(',', '.'));
  return Number.isFinite(n) ? n : null;
};

/** Limites efetivos: o padrão, sobrescrito pelo que a empresa salvou (null salvo = desligado). */
export function resolverLimites(salvo: unknown): LimitesDieta {
  const s = (salvo && typeof salvo === 'object' ? salvo : {}) as Record<string, unknown>;
  const out = { ...LIMITES_PADRAO };
  (Object.keys(out) as (keyof LimitesDieta)[]).forEach((k) => {
    if (k in s) {
      out[k] = numero(s[k]);
    }
  });
  return out;
}

/** Remove o que está vazio; null quando não sobra nada (dieta sem dados extras). */
export function limparNutricao(n: Record<string, unknown>): NutricaoDieta | null {
  const out: NutricaoDieta = {};
  const categoria = String(n.categoria ?? '').trim();
  if (categoria) {
    out.categoria = categoria;
  }
  (['peso_kg', 'gmd_alvo', 'fdn_pct_ms', 'volumoso_pct_ms', 'ureia_pct_ms'] as const).forEach(
    (k) => {
      const v = numero(n[k]);
      if (v !== null) {
        out[k] = v;
      }
    }
  );
  const passos = (Array.isArray(n.adaptacao) ? (n.adaptacao as PassoAdaptacao[]) : [])
    .map((p) => ({ dieta_id: String(p.dieta_id ?? ''), dias: Math.floor(Number(p.dias)) }))
    .filter((p) => p.dieta_id && p.dias > 0);
  if (passos.length > 0) {
    out.adaptacao = passos;
  }
  return Object.keys(out).length > 0 ? out : null;
}

/**
 * Exigência cadastrada que vale para a categoria, o peso e o GMD alvo da dieta: a de menor GMD que
 * ainda cobre o alvo; sem nenhuma que cubra, a de maior GMD.
 */
export function exigenciaAplicavel(
  lista: ExigenciaNutricional[],
  alvo: { categoria?: string; peso_kg?: number | null; gmd_alvo?: number | null }
): ExigenciaNutricional | null {
  const cat = String(alvo.categoria ?? '')
    .trim()
    .toLowerCase();
  if (!cat) {
    return null;
  }
  const peso = numero(alvo.peso_kg);
  const candidatas = lista.filter(
    (e) =>
      e.categoria.trim().toLowerCase() === cat &&
      (peso === null ||
        ((e.peso_min === null || peso >= e.peso_min) &&
          (e.peso_max === null || peso <= e.peso_max)))
  );
  const porGmd = [...candidatas].sort((a, b) => (a.gmd_alvo ?? 0) - (b.gmd_alvo ?? 0));
  const gmd = numero(alvo.gmd_alvo);
  if (gmd === null) {
    return porGmd[0] ?? null;
  }
  return porGmd.find((e) => (e.gmd_alvo ?? 0) >= gmd) ?? porGmd[porGmd.length - 1] ?? null;
}

interface IngredienteAvaliado {
  nome?: string | null;
  principio_ativo?: string | null;
  carencia_dias?: number | null;
  /** Inclusão na matéria seca da dieta (%), quando todos os insumos têm MS. */
  inclusaoMsPct?: number | null;
}

const EH_UREIA = /\bur[eé]ia\b/i;
const EH_IONOFORO = /monensin|lasaloc|salinomicin|narasin|laidlomicin|ion[oó]foro/i;

/** % de ureia na MS somando os insumos com "ureia" no nome; null se não dá para calcular. */
function ureiaPelosIngredientes(ingredientes: IngredienteAvaliado[]): number | null {
  const ureias = ingredientes.filter((i) => EH_UREIA.test(i.nome ?? ''));
  if (ureias.length === 0 || ureias.some((i) => i.inclusaoMsPct == null)) {
    return null;
  }
  return ureias.reduce((s, i) => s + Number(i.inclusaoMsPct), 0);
}

const pct = (v: number) => `${v.toLocaleString('pt-BR', { maximumFractionDigits: 2 })}%`;

export function avisosDaDieta(entrada: {
  pb?: number | string | null;
  ndt?: number | string | null;
  nutricao?: NutricaoDieta | null;
  ingredientes?: IngredienteAvaliado[];
  limites: LimitesDieta;
  exigencias: ExigenciaNutricional[];
}): string[] {
  const { limites, exigencias, ingredientes = [] } = entrada;
  const n = entrada.nutricao ?? {};
  const avisos: string[] = [];
  const pb = numero(entrada.pb);
  const ndt = numero(entrada.ndt);

  const ex = exigenciaAplicavel(exigencias, n);
  if (ex) {
    const para = `para ${ex.categoria}${ex.gmd_alvo ? ` com GMD de ${ex.gmd_alvo.toLocaleString('pt-BR')} kg/dia` : ''}`;
    if (ndt !== null && ex.ndt_min !== null && ndt < ex.ndt_min) {
      avisos.push(
        `NDT de ${pct(ndt)} abaixo da exigência cadastrada ${para} (${pct(ex.ndt_min)}).`
      );
    }
    if (pb !== null && ex.pb_min !== null && pb < ex.pb_min) {
      avisos.push(`PB de ${pct(pb)} abaixo da exigência cadastrada ${para} (${pct(ex.pb_min)}).`);
    }
  }

  const fdn = numero(n.fdn_pct_ms);
  if (fdn !== null && limites.fdnMinPctMs !== null && fdn < limites.fdnMinPctMs) {
    avisos.push(
      `FDN de ${pct(fdn)} abaixo da referência de ${pct(limites.fdnMinPctMs)}: risco de acidose.`
    );
  }
  const vol = numero(n.volumoso_pct_ms);
  if (vol !== null && limites.volumosoMinPctMs !== null && vol < limites.volumosoMinPctMs) {
    avisos.push(
      `Volumoso de ${pct(vol)} da matéria seca abaixo da referência de ${pct(limites.volumosoMinPctMs)}.`
    );
  }
  const ureia = numero(n.ureia_pct_ms) ?? ureiaPelosIngredientes(ingredientes);
  if (ureia !== null && limites.ureiaMaxPctMs !== null && ureia > limites.ureiaMaxPctMs) {
    avisos.push(
      `Ureia em ${pct(ureia)} da matéria seca, acima da referência de ${pct(limites.ureiaMaxPctMs)}.`
    );
  }
  if (ingredientes.some((i) => EH_IONOFORO.test(`${i.nome ?? ''} ${i.principio_ativo ?? ''}`))) {
    avisos.push(
      'Contém ionóforo: pode ser letal para equinos. Não fornecer a cavalos e evitar acesso ao cocho.'
    );
  }
  ingredientes
    .filter((i) => Number(i.carencia_dias) > 0)
    .forEach((i) =>
      avisos.push(
        concordar(`"${i.nome}" tem carência de ${i.carencia_dias} dia(s) no cadastro do insumo.`)
      )
    );
  return avisos;
}

/** Dia do ciclo (1 = data de início). null antes do início ou com data inválida. */
export function diaDoCiclo(inicio: string | null | undefined, hoje: string): number | null {
  const a = Date.parse(`${String(inicio ?? '').slice(0, 10)}T00:00:00Z`);
  const b = Date.parse(`${hoje.slice(0, 10)}T00:00:00Z`);
  if (Number.isNaN(a) || Number.isNaN(b) || b < a) {
    return null;
  }
  return Math.round((b - a) / 86_400_000) + 1;
}

/** Cronograma de adaptação: passos em sequência e, por último, a própria dieta (sem fim). */
export function cronogramaAdaptacao(
  passos: PassoAdaptacao[],
  dietaFinalId: string
): { dieta_id: string; do_dia: number; ate_dia: number | null }[] {
  let dia = 1;
  const out: { dieta_id: string; do_dia: number; ate_dia: number | null }[] = passos.map((p) => {
    const linha = { dieta_id: p.dieta_id, do_dia: dia, ate_dia: dia + p.dias - 1 };
    dia += p.dias;
    return linha;
  });
  out.push({ dieta_id: dietaFinalId, do_dia: dia, ate_dia: null });
  return out;
}

/** Último depósito usado por produto (`movimentos` já vem do mais novo para o mais antigo). */
export function ultimoDepositoPorProduto(
  movimentos: { produto_id: string | null; deposito_id: string | null }[],
  depositosAtivos: string[]
): Record<string, string> {
  const ativos = new Set(depositosAtivos);
  const out: Record<string, string> = {};
  movimentos.forEach((m) => {
    if (m.produto_id && m.deposito_id && ativos.has(m.deposito_id) && !out[m.produto_id]) {
      out[m.produto_id] = m.deposito_id;
    }
  });
  return out;
}
