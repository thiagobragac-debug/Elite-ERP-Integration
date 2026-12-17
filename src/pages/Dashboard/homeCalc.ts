/**
 * Cálculos puros da Home (Centro de Comando). Sem acesso a banco, para poder testar.
 *
 * Regras zootécnicas (as mesmas do servidor em `calculate_herd_gmd` / `get_dashboard_gmd`):
 *  - GMD = Σ ganho ÷ Σ dias-animal entre pesagens consecutivas do MESMO animal;
 *  - intervalo com |GMD| > 5 kg/dia é erro de digitação e fica de fora;
 *  - arroba = peso vivo × rendimento de carcaça ÷ 15 kg (nunca peso vivo ÷ 15).
 */
import { pesoVivoParaArrobas, RENDIMENTO_CARCACA_PADRAO } from '../../constants/livestock';

export interface PesagemHome {
  animal_id: string;
  peso: number | string;
  data_pesagem: string;
  created_at?: string | null;
  animais?: { lote_id?: string | null } | null;
}

export interface PontoSerie {
  /** dd/mm do último dia da semana */
  label: string;
  /** null = nenhuma pesagem válida na semana */
  gmd: number | null;
  peso: number | null;
  arroba: number | null;
  animais: number;
}

export interface ProjecaoLote {
  loteId: string | null;
  animais: number;
  pesoMedio: number;
  gmd: number | null;
  /** 0 = já atingiu o peso-alvo; null = sem GMD positivo para projetar */
  dias: number | null;
}

const MS_DIA = 86_400_000;
const GMD_MAX_VALIDO = 5;

/** yyyy-mm-dd → número de dias (UTC), sem efeito de fuso/horário de verão. */
export const diaNum = (iso: string): number => {
  const [y, m, d] = String(iso).slice(0, 10).split('-').map(Number);
  return Math.round(Date.UTC(y, (m || 1) - 1, d || 1) / MS_DIA);
};

export const isoDeDiaNum = (n: number): string => new Date(n * MS_DIA).toISOString().slice(0, 10);

const ddmm = (iso: string) => `${iso.slice(8, 10)}/${iso.slice(5, 7)}`;

interface Par {
  animal: string;
  lote: string | null;
  dia: number;
  ganho: number;
  dias: number;
}

const ordenar = (rows: PesagemHome[]) =>
  [...rows].sort((a, b) => {
    if (a.animal_id !== b.animal_id) {
      return a.animal_id < b.animal_id ? -1 : 1;
    }
    const da = diaNum(a.data_pesagem) - diaNum(b.data_pesagem);
    if (da !== 0) {
      return da;
    }
    return String(a.created_at ?? '').localeCompare(String(b.created_at ?? ''));
  });

/** Pares de pesagens consecutivas do mesmo animal, já sem intervalo zerado ou absurdo. */
export const paresDeGanho = (rows: PesagemHome[]): Par[] => {
  const pares: Par[] = [];
  const ord = ordenar(rows);
  for (let i = 1; i < ord.length; i++) {
    const a = ord[i - 1];
    const b = ord[i];
    if (a.animal_id !== b.animal_id) {
      continue;
    }
    const dias = diaNum(b.data_pesagem) - diaNum(a.data_pesagem);
    if (dias <= 0) {
      continue;
    }
    const ganho = Number(b.peso) - Number(a.peso);
    if (!Number.isFinite(ganho) || Math.abs(ganho / dias) > GMD_MAX_VALIDO) {
      continue;
    }
    pares.push({
      animal: b.animal_id,
      lote: b.animais?.lote_id ?? null,
      dia: diaNum(b.data_pesagem),
      ganho,
      dias,
    });
  }
  return pares;
};

/** Série semanal (a última semana termina em `hoje`): GMD ponderado, peso médio e @ de carcaça. */
export const serieSemanal = (
  rows: PesagemHome[],
  hoje: string,
  semanas = 12,
  rendimentoPct: number = RENDIMENTO_CARCACA_PADRAO
): PontoSerie[] => {
  const pares = paresDeGanho(rows);
  const h = diaNum(hoje);
  return Array.from({ length: semanas }, (_, i) => {
    const fim = h - 7 * (semanas - 1 - i);
    const ini = fim - 6;
    const doPeriodo = pares.filter((p) => p.dia >= ini && p.dia <= fim);
    const somaDias = doPeriodo.reduce((s, p) => s + p.dias, 0);
    const gmd =
      somaDias > 0
        ? doPeriodo.reduce((s, p) => s + p.ganho, 0) / somaDias
        : (null as number | null);
    const pesos = rows
      .filter((r) => {
        const d = diaNum(r.data_pesagem);
        return d >= ini && d <= fim && Number(r.peso) > 0;
      })
      .map((r) => Number(r.peso));
    const peso = pesos.length ? pesos.reduce((s, v) => s + v, 0) / pesos.length : null;
    return {
      label: ddmm(isoDeDiaNum(fim)),
      gmd: gmd === null ? null : Math.round(gmd * 1000) / 1000,
      peso: peso === null ? null : Math.round(peso * 10) / 10,
      arroba: peso === null ? null : pesoVivoParaArrobas(peso, 'carcaca', rendimentoPct),
      animais: new Set(doPeriodo.map((p) => p.animal)).size,
    };
  });
};

/**
 * Projeção de abate POR LOTE: peso médio atual (última pesagem de cada animal, até 90 dias atrás),
 * GMD do lote nos últimos 30 dias e dias até o peso-alvo. Ordena do mais próximo do alvo.
 */
export const projecaoPorLote = (
  rows: PesagemHome[],
  hoje: string,
  pesoAlvo: number
): ProjecaoLote[] => {
  const h = diaNum(hoje);
  const ord = ordenar(rows);
  const ultimaPorAnimal = new Map<string, PesagemHome>();
  for (const r of ord) {
    ultimaPorAnimal.set(r.animal_id, r);
  }
  const pares = paresDeGanho(rows).filter((p) => p.dia > h - 30 && p.dia <= h);

  const lotes = new Map<string, { pesos: number[]; ganho: number; dias: number }>();
  for (const r of ultimaPorAnimal.values()) {
    if (diaNum(r.data_pesagem) < h - 90 || Number(r.peso) <= 0) {
      continue;
    }
    const chave = r.animais?.lote_id ?? '';
    const l = lotes.get(chave) ?? { pesos: [], ganho: 0, dias: 0 };
    l.pesos.push(Number(r.peso));
    lotes.set(chave, l);
  }
  for (const p of pares) {
    const l = lotes.get(p.lote ?? '');
    if (l) {
      l.ganho += p.ganho;
      l.dias += p.dias;
    }
  }

  const lista: ProjecaoLote[] = [];
  for (const [chave, l] of lotes) {
    const pesoMedio = l.pesos.reduce((s, v) => s + v, 0) / l.pesos.length;
    const gmd = l.dias > 0 ? l.ganho / l.dias : null;
    let dias: number | null;
    if (pesoMedio >= pesoAlvo) {
      dias = 0;
    } else if (gmd !== null && gmd >= 0.1) {
      dias = Math.ceil((pesoAlvo - pesoMedio) / gmd);
    } else {
      dias = null;
    }
    lista.push({
      loteId: chave || null,
      animais: l.pesos.length,
      pesoMedio: Math.round(pesoMedio * 10) / 10,
      gmd: gmd === null ? null : Math.round(gmd * 1000) / 1000,
      dias,
    });
  }
  return lista.sort((a, b) => (a.dias ?? Infinity) - (b.dias ?? Infinity));
};

/** Saldo retroativo: saldo de hoje menos o que entrou/saiu depois de cada data (extrato). */
export const sparkSaldo = (
  saldoAtual: number,
  movimentos: { data: string; tipo: string; valor: number | string }[],
  hoje: string,
  pontos = 15,
  passoDias = 2
): { value: number; label: string }[] => {
  const h = diaNum(hoje);
  return Array.from({ length: pontos }, (_, i) => {
    const alvo = h - (pontos - 1 - i) * passoDias;
    const depois = movimentos
      .filter((m) => diaNum(m.data) > alvo)
      .reduce((s, m) => s + (m.tipo === 'CREDITO' ? Number(m.valor) : -Number(m.valor)), 0);
    const saldo = Math.round((saldoAtual - depois) * 100) / 100;
    return { value: saldo, label: `${ddmm(isoDeDiaNum(alvo))}: ${fmtMoeda(saldo)}` };
  });
};

export const fmtMoeda = (n: number): string => {
  const abs = Math.abs(n);
  if (abs >= 1_000_000) {
    return `${n < 0 ? '-' : ''}R$ ${(abs / 1_000_000).toLocaleString('pt-BR', { maximumFractionDigits: 2 })} mi`;
  }
  return n.toLocaleString('pt-BR', {
    style: 'currency',
    currency: 'BRL',
    maximumFractionDigits: 0,
  });
};

export const fmtNum = (n: number, casas = 0): string =>
  n.toLocaleString('pt-BR', { minimumFractionDigits: casas, maximumFractionDigits: casas });

/** Taxa de mortalidade de 12 meses sobre o rebanho médio (início + fim) ÷ 2. */
export const taxaMortalidade = (
  mortes12m: number,
  rebanhoInicio: number,
  rebanhoFim: number
): number | null => {
  // Operação com menos de 12 meses (sem rebanho no início): usa o rebanho atual como base.
  const medio = rebanhoInicio > 0 ? (rebanhoInicio + rebanhoFim) / 2 : rebanhoFim;
  return medio > 0 ? (mortes12m / medio) * 100 : null;
};

/**
 * Meta de GMD do rebanho = média das metas cadastradas nos lotes, pesada pelas cabeças vivas de cada um.
 * Sem lote com meta e animal, não há meta (a tela pede para definir, em vez de supor um número).
 */
export const metaGmdDosLotes = (
  lotes: { gmd_alvo: unknown; cabecas: unknown }[]
): number | null => {
  let soma = 0;
  let cabecas = 0;
  for (const l of lotes) {
    const meta = Number(l.gmd_alvo);
    const n = Number(l.cabecas);
    if (meta > 0 && n > 0) {
      soma += meta * n;
      cabecas += n;
    }
  }
  return cabecas > 0 ? soma / cabecas : null;
};
