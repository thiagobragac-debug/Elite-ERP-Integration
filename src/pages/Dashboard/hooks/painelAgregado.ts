import { supabase } from '../../../lib/supabase';
import type { GrupoRebanho } from '../../../utils/valorRebanho';
import type { FatosLote, PontoSerie } from '../homeCalc';
import { filtroDeEspecie } from '../../../constants/especies';

export interface PainelAgregado {
  rebanho: GrupoRebanho[];
  serie: PontoSerie[];
  lotes: FatosLote[];
  ecc: { avaliados: number; baixo: number };
}

const num = (v: unknown) => (v === null || v === undefined ? null : Number(v));
const arred = (v: unknown, casas: number) =>
  v === null || v === undefined ? null : Math.round(Number(v) * 10 ** casas) / 10 ** casas;

/** Resposta de get_painel_executivo nos mesmos tipos do cálculo local (`serieSemanal`, `fatosDosLotes`, `agruparRebanho`). */
export function traduzirPainel(r: any): PainelAgregado {
  return {
    rebanho: (r.rebanho || []).map((g: any) => ({
      especieId: g.especie_id ?? null,
      categoria: g.categoria,
      corte: !!g.corte,
      cabecas: Number(g.cabecas),
      comPeso: Number(g.com_peso),
      pesoTotal: Number(g.peso_total),
    })),
    serie: (r.serie || []).map((s: any) => ({
      label: `${String(s.fim).slice(8, 10)}/${String(s.fim).slice(5, 7)}`,
      gmd: arred(s.gmd, 3),
      peso: arred(s.peso, 1),
      arroba: null,
      animais: Number(s.animais),
    })),
    lotes: (r.lotes || []).map((l: any) => ({
      loteId: l.lote_id,
      nome: l.nome,
      finalidade: l.finalidade,
      pesoAlvo: num(l.peso_alvo),
      confinado: !!l.confinado,
      pesados: Number(l.pesados),
      somaPeso: Number(l.soma_peso),
      femeas: Number(l.femeas),
      cria: Number(l.cria),
      ganho: Number(l.ganho),
      diasAnimal: Number(l.dias_animal),
    })),
    ecc: { avaliados: Number(r.ecc?.avaliados || 0), baixo: Number(r.ecc?.baixo || 0) },
  };
}

/** Função que não existe neste banco (a migration ainda não foi aplicada). */
const NAO_EXISTE = new Set(['PGRST202', '42883']);

/** PNL-05: números do rebanho já somados no servidor. null = a função ainda não existe; outro erro é lançado. */
export async function lerPainelAgregado(
  tenantId: string,
  fazendas: string[] | null,
  especieId?: string | null
): Promise<PainelAgregado | null> {
  const { data, error } = await supabase.rpc(
    'get_painel_executivo' as any,
    {
      p_tenant_id: tenantId,
      p_fazendas: fazendas,
      ...filtroDeEspecie(especieId),
    } as any
  );
  if (error) {
    if (NAO_EXISTE.has(error.code)) {
      return null;
    }
    throw new Error(error.message);
  }
  return data ? traduzirPainel(data) : null;
}
