/**
 * Trato lançado pelo Campo: um lote por vez. As listas ficam no aparelho (o preparo do campo baixa as
 * mesmas) e a conta do trato é a da planilha da Nutrição.
 */
import { supabase } from './supabase';
import { chaveListaCampo } from './listaComCache';
import type { OfflineJob } from './offlineJobs';
import type { TratoPayload } from './offlineJobHandlers';
import {
  previstoDoDia,
  proximoNumeroTrato,
  type CochoDia,
  type CochoLote,
  type PrevistoDia,
} from '../utils/cocho';
import { unidadeConsumo } from '../utils/dietaComposicao';

export interface DietaDoCampo {
  id: string;
  nome: string;
  tipo?: string | null;
  ingredientes?:
    | {
        produto_id?: string | null;
        nome?: string;
        quantidade?: number | string;
        custo_medio?: number;
      }[]
    | null;
  consumo_esperado?: number | null;
  consumo_unidade?: string | null;
  percentual_ms?: number | null;
  data_vigencia?: string | null;
  vigencia_bloqueante?: boolean | null;
}

export interface PlanoDoLote {
  lote_id: string;
  data_inicio: string | null;
  plano_dietas: { dieta_id: string; do_dia: number; ate_dia: number | null }[] | null;
}

type Filtro = (query: any) => any;
type Resposta<T> = PromiseLike<{ data: T[] | null; error?: unknown }>;

export const LISTAS_DO_TRATO = {
  dietas: {
    chave: (t: string, fazenda: string | null) => chaveListaCampo('trato_dietas', t, fazenda),
    buscar: (t: string, filtro: Filtro): Resposta<DietaDoCampo> =>
      filtro(
        supabase
          .from('dietas')
          .select(
            'id, nome, tipo, ingredientes, consumo_esperado, consumo_unidade, percentual_ms, data_vigencia, vigencia_bloqueante'
          )
          .eq('tenant_id', t)
          .eq('status', 'active')
          .is('deleted_at', null)
      ),
  },
  lotes: {
    chave: (t: string, fazenda: string | null) => chaveListaCampo('trato_lotes', t, fazenda),
    buscar: (t: string, filtro: Filtro): Resposta<{ id: string; dieta_id: string | null }> =>
      filtro(
        supabase.from('lotes').select('id, dieta_id').eq('tenant_id', t).eq('status', 'ATIVO')
      ),
  },
  planos: {
    chave: (t: string, fazenda: string | null) => chaveListaCampo('trato_planos', t, fazenda),
    buscar: (t: string, filtro: Filtro): Resposta<PlanoDoLote> =>
      filtro(
        supabase
          .from('confinamento')
          .select('lote_id, data_inicio, plano_dietas')
          .eq('tenant_id', t)
          .neq('status', 'archived')
          .is('deleted_at', null)
          .not('lote_id', 'is', null)
      ),
  },
};

/** Dieta que o lote come hoje: a do plano do confinamento no dia ou, sem plano, a do último trato. */
export function dietaDeHoje(
  loteId: string,
  hoje: string,
  planos: PlanoDoLote[],
  vigente: string | null | undefined
): string | null {
  const p = planos.find((x) => x.lote_id === loteId && x.data_inicio && x.plano_dietas?.length);
  if (p) {
    const dia =
      Math.round(
        (Date.parse(`${hoje}T00:00:00Z`) - Date.parse(`${p.data_inicio!.slice(0, 10)}T00:00:00Z`)) /
          86_400_000
      ) + 1;
    const doDia = p.plano_dietas!.find(
      (f) => dia >= Number(f.do_dia) && (f.ate_dia == null || dia <= Number(f.ate_dia))
    );
    if (doDia) {
      return String(doDia.dieta_id);
    }
  }
  return vigente ? String(vigente) : null;
}

/** Quadro do dia com os tratos que ainda estão neste aparelho: sem isto, o 2º trato sem sinal sairia como 1º. */
export function comTratosGuardados(quadro: CochoDia, jobs: OfflineJob[]): CochoDia {
  const guardados = jobs
    .filter((j) => j.kind === 'nutricao_trato' && j.state === 'pending')
    .flatMap((j) => (j.payload as TratoPayload).payloads as Partial<TratoMontado>[])
    .filter((p) => p.data_trato === quadro.data && p.lote_id && p.numero_trato != null);
  if (guardados.length === 0) {
    return quadro;
  }
  return {
    ...quadro,
    lotes: quadro.lotes.map((l) => {
      const novos = guardados
        .filter((p) => p.lote_id === l.lote_id && !l.hoje.numeros.includes(p.numero_trato!))
        .map((p) => p.numero_trato!);
      return novos.length === 0
        ? l
        : {
            ...l,
            hoje: {
              ...l.hoje,
              tratos: l.hoje.tratos + novos.length,
              numeros: [...l.hoje.numeros, ...novos],
            },
          };
    }),
  };
}

export const ehConsumoLivre = (dieta: DietaDoCampo | null) => unidadeConsumo(dieta) === 'G_CAB_DIA';

/** Número deste trato, quantos são no dia e quantos quilos se esperam nele. */
export function tratoDaVez(
  lote: CochoLote,
  dieta: DietaDoCampo | null,
  tratosPorDia?: number
): { numero: number; noDia: number; previstoKg: number | null } {
  const numero = proximoNumeroTrato(lote.hoje.numeros);
  const noDia = Math.min(
    6,
    Math.max(numero, tratosPorDia ?? (Number(lote.base?.tratos_no_dia) || 1))
  );
  const previsto: PrevistoDia | null = previstoDoDia(
    { num_animais: lote.cabecas, peso_medio: lote.peso_medio ?? 0 },
    dieta,
    lote
  );
  return {
    numero,
    noDia,
    previstoKg: previsto
      ? Math.round((previsto.kg / (ehConsumoLivre(dieta) ? 1 : noDia)) * 10) / 10
      : null,
  };
}

const somaDaMistura = (dieta: DietaDoCampo) =>
  (dieta.ingredientes ?? []).reduce((s, c) => s + (Number(c.quantidade) || 0), 0);

/** Quilos de cada insumo da dieta, na proporção da mistura. */
export function insumosDoTrato(dieta: DietaDoCampo, kg: number) {
  const total = somaDaMistura(dieta);
  return (dieta.ingredientes ?? []).map((c) => ({
    produto_id: c.produto_id ?? null,
    nome: c.nome ?? 'Ingrediente',
    quantidade: total > 0 ? ((Number(c.quantidade) || 0) / total) * kg : 0,
    custo_medio: c.custo_medio || 0,
  }));
}

export interface TratoMontado {
  lote_id: string;
  animal_id: null;
  dieta_id: string;
  data_trato: string;
  deposito_id: string;
  observacoes: string;
  numero_trato: number | null;
  tratos_no_dia: number | null;
  horario: string;
  previsto_kg: number | null;
  insumos: {
    produto_id: string | null;
    quantidade: number;
    deposito_id: string;
    custo_medio: number;
  }[];
}

export function montarTrato(p: {
  lote: CochoLote;
  dieta: DietaDoCampo;
  depositoId: string;
  kg: number;
  data: string;
  horario: string;
  observacao: string;
  tratosPorDia?: number;
}): TratoMontado {
  const { numero, noDia, previstoKg } = tratoDaVez(p.lote, p.dieta, p.tratosPorDia);
  // sal mineral é de consumo livre: não tem número de trato
  const livre = ehConsumoLivre(p.dieta);
  return {
    lote_id: p.lote.lote_id,
    animal_id: null,
    dieta_id: p.dieta.id,
    data_trato: p.data,
    deposito_id: p.depositoId,
    observacoes: p.observacao.trim() || 'Lançado no Campo',
    numero_trato: livre ? null : numero,
    tratos_no_dia: livre ? null : noDia,
    horario: p.horario,
    previsto_kg: previstoKg && previstoKg > 0 ? previstoKg : null,
    insumos: insumosDoTrato(p.dieta, p.kg).map(({ nome: _nome, ...i }) => ({
      ...i,
      deposito_id: p.depositoId,
    })),
  };
}

/** O que impede o lançamento, em palavras; null quando pode seguir. */
export function erroDoTrato(p: {
  lote: CochoLote;
  dieta: DietaDoCampo | null;
  depositoId: string;
  kg: number;
  data: string;
}): string | null {
  const { lote, dieta } = p;
  if (!dieta) {
    return 'Escolha a dieta.';
  }
  if (dieta.vigencia_bloqueante && dieta.data_vigencia && p.data < dieta.data_vigencia) {
    return `A dieta "${dieta.nome}" só pode ser usada a partir de ${dieta.data_vigencia.slice(0, 10).split('-').reverse().join('/')}.`;
  }
  if (somaDaMistura(dieta) <= 0) {
    return `A dieta "${dieta.nome}" não tem ingredientes: não há o que baixar do estoque.`;
  }
  if ((dieta.ingredientes ?? []).some((c) => !c.produto_id)) {
    return `A dieta "${dieta.nome}" tem ingrediente sem produto do estoque. Corrija a dieta em Nutrição.`;
  }
  if (!p.depositoId) {
    return 'Escolha o depósito.';
  }
  if (!(p.kg > 0)) {
    return 'Digite quantos quilos foram para o cocho.';
  }
  if (!ehConsumoLivre(dieta) && lote.hoje.numeros.includes(proximoNumeroTrato(lote.hoje.numeros))) {
    return 'Este lote já tem os 6 tratos do dia.';
  }
  return null;
}

/** Insumos que não cabem no saldo do depósito. Unidade sem conversão para kg fica para o servidor conferir. */
export function insumosEmFalta(
  dieta: DietaDoCampo,
  kg: number,
  saldos: Record<string, number>,
  /** produto → quilos em cada unidade do estoque; null ou ausente = não dá para converter */
  fatores: Record<string, number | null>
): { nome: string; saldoKg: number; precisaKg: number }[] {
  return insumosDoTrato(dieta, kg).flatMap((i) => {
    const saldo = i.produto_id ? saldos[i.produto_id] : undefined;
    const fator = i.produto_id ? fatores[i.produto_id] : null;
    if (saldo === undefined || fator == null || saldo * fator >= i.quantidade - 1e-6) {
      return [];
    }
    return [{ nome: i.nome, saldoKg: saldo * fator, precisaKg: i.quantidade }];
  });
}
